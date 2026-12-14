[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BackupFile,
    [string]$Container = "mysql_db",
    [string]$TargetDatabase = "soporte_db_restore_test",
    [string]$SourceDatabase = "soporte_db",
    [string]$User = "root",
    [string]$Password = $env:DB_BACKUP_PASSWORD,
    [switch]$ConfirmRecreate,
    [switch]$SkipVerify
)

$ErrorActionPreference = "Stop"

if ($TargetDatabase -notmatch '^[A-Za-z0-9_]+$') {
    throw "Nombre de base destino invalido: '$TargetDatabase'."
}
if ($SourceDatabase -notmatch '^[A-Za-z0-9_]+$') {
    throw "Nombre de base origen invalido: '$SourceDatabase'."
}

$forbiddenDbs = @("soporte_db", $SourceDatabase, "mysql", "information_schema", "performance_schema", "sys")
if ($forbiddenDbs -contains $TargetDatabase.ToLowerInvariant()) {
    throw "SEGURIDAD: Se rechaza restaurar sobre la base protegida/origen '$TargetDatabase'. Use una base aislada como 'soporte_db_restore_test'."
}

if (-not (Test-Path -LiteralPath $BackupFile)) {
    throw "No existe el archivo de respaldo: '$BackupFile'."
}

$resolvedBackup = (Resolve-Path -LiteralPath $BackupFile).Path
$backupInfo = Get-Item -LiteralPath $resolvedBackup
if ($backupInfo.Length -le 0) {
    throw "El archivo de respaldo esta vacio: '$resolvedBackup'."
}

$shaFile = "$resolvedBackup.sha256"
if (-not (Test-Path -LiteralPath $shaFile)) {
    throw "Falta el archivo de verificacion SHA-256: '$shaFile'."
}

$shaLine = (Get-Content -LiteralPath $shaFile -Raw -Encoding UTF8).Trim()
if ($shaLine -notmatch '^([0-9a-fA-F]{64})\s+') {
    throw "Formato invalido en archivo SHA-256: '$shaFile'."
}
$expectedHash = $Matches[1].ToLowerInvariant()
$actualHash = (Get-FileHash -LiteralPath $resolvedBackup -Algorithm SHA256).Hash.ToLowerInvariant()

if ($actualHash -ne $expectedHash) {
    throw "INTEGRIDAD FALLIDA: El SHA-256 no coincide. Esperado=$expectedHash Actual=$actualHash"
}
Write-Host "[OK] SHA-256 verificado: $actualHash"

$headerSample = (Get-Content -LiteralPath $resolvedBackup -TotalCount 60 -Encoding UTF8) -join "`n"
if ($headerSample -match '(?im)^\s*(CREATE\s+DATABASE|USE\s+`?soporte_db`?)\b') {
    throw "SEGURIDAD: El dump contiene CREATE DATABASE o USE soporte_db, lo cual podria afectar la base original."
}

if (-not $ConfirmRecreate) {
    $reply = Read-Host "Esta accion recreara la base aislada '$TargetDatabase' en '$Container'. Escriba 'RECREAR' para continuar"
    if ($reply -ne "RECREAR") {
        throw "Restauracion cancelada por el usuario."
    }
}

if ([string]::IsNullOrEmpty($Password)) {
    $secPass = Read-Host "Contrasena MySQL para usuario '$User'" -AsSecureString
    $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
    try {
        $Password = [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    }
    finally {
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Invoke-DockerFileStdin {
    param(
        [string[]]$DockerArgs,
        [string]$FilePath,
        [string]$PrefixSql = ""
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "docker"
    $psi.Arguments = ($DockerArgs | ForEach-Object {
        if ($_ -match '\s|"') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join " "
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()

    if (-not [string]::IsNullOrEmpty($PrefixSql)) {
        $prefixBytes = [System.Text.Encoding]::UTF8.GetBytes($PrefixSql)
        $proc.StandardInput.BaseStream.Write($prefixBytes, 0, $prefixBytes.Length)
    }
    $fs = [System.IO.File]::OpenRead($FilePath)
    try {
        $fs.CopyTo($proc.StandardInput.BaseStream)
    }
    finally {
        $fs.Dispose()
    }
    $proc.StandardInput.Close()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    return [PSCustomObject]@{
        ExitCode = $proc.ExitCode
        StdOut   = $stdout
        StdErr   = $stderr
    }
}

function Invoke-DockerTextStdin {
    param(
        [string[]]$DockerArgs,
        [string]$StdinText
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "docker"
    $psi.Arguments = ($DockerArgs | ForEach-Object {
        if ($_ -match '\s|"') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join " "
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($StdinText)
    $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $proc.StandardInput.Close()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    return [PSCustomObject]@{
        ExitCode = $proc.ExitCode
        StdOut   = $stdout
        StdErr   = $stderr
    }
}

$containerCnf = $null
try {
    $escapedPass = $Password -replace '\\', '\\' -replace '"', '\"'
    $escapedUser = $User -replace '\\', '\\' -replace '"', '\"'
    $cnfContent = "[client]`nuser=`"$escapedUser`"`npassword=`"$escapedPass`"`n"

    $mkRes = Invoke-DockerTextStdin -DockerArgs @(
        "exec", "-i", $Container, "sh", "-c",
        'umask 077; f=$(mktemp /tmp/.my_tf_XXXXXX.cnf); cat > "$f"; printf "%s" "$f"'
    ) -StdinText $cnfContent

    if ($mkRes.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($mkRes.StdOut)) {
        throw "No se pudo crear el archivo temporal de credenciales en '$Container': $($mkRes.StdErr)"
    }
    $containerCnf = $mkRes.StdOut.Trim()

    $recreateSql = "DROP DATABASE IF EXISTS ``$TargetDatabase``;`nCREATE DATABASE ``$TargetDatabase`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;`n"
    $recreateRes = Invoke-DockerTextStdin -DockerArgs @(
        "exec", "-i", $Container, "mysql", "--defaults-extra-file=$containerCnf"
    ) -StdinText $recreateSql

    if ($recreateRes.ExitCode -ne 0) {
        throw "Error al recrear la base aislada '$TargetDatabase': $($recreateRes.StdErr)"
    }
    Write-Host "[OK] Base aislada '$TargetDatabase' recreada."

    $importRes = Invoke-DockerFileStdin -DockerArgs @(
        "exec", "-i", $Container, "mysql",
        "--defaults-extra-file=$containerCnf",
        "--default-character-set=utf8mb4",
        $TargetDatabase
    ) -FilePath $resolvedBackup

    if ($importRes.ExitCode -ne 0) {
        throw "Error al importar respaldo en '$TargetDatabase': $($importRes.StdErr)"
    }
    Write-Host "[OK] Respaldo restaurado exitosamente en '$TargetDatabase'."

    if (-not $SkipVerify) {
        $verifySqlPath = Join-Path $PSScriptRoot "verify_restore.sql"
        if (-not (Test-Path -LiteralPath $verifySqlPath)) {
            throw "No se encontro el script de verificacion '$verifySqlPath'."
        }
        $prefix = "SET @src_db = '$SourceDatabase';`nSET @dst_db = '$TargetDatabase';`n"
        $verifyRes = Invoke-DockerFileStdin -DockerArgs @(
            "exec", "-i", $Container, "mysql",
            "--defaults-extra-file=$containerCnf",
            "--default-character-set=utf8mb4",
            "--table",
            $TargetDatabase
        ) -FilePath $verifySqlPath -PrefixSql $prefix

        if (-not [string]::IsNullOrWhiteSpace($verifyRes.StdOut)) {
            Write-Host $verifyRes.StdOut
        }
        if ($verifyRes.ExitCode -ne 0) {
            throw "La validacion post-restauracion fallo: $($verifyRes.StdErr)"
        }
        Write-Host "[OK] Validacion de integridad entre '$SourceDatabase' y '$TargetDatabase' completada sin discrepancias."
    }
}
finally {
    if (-not [string]::IsNullOrWhiteSpace($containerCnf)) {
        try {
            & docker exec $Container rm -f $containerCnf *> $null
        }
        catch {}
    }
}
