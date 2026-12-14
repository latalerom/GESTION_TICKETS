[CmdletBinding()]
param(
    [string]$Container = "mysql_db",
    [string]$Database = "soporte_db",
    [string]$User = "root",
    [string]$Password = $env:DB_BACKUP_PASSWORD,
    [string]$OutputDir = "",
    [int]$LockTimeout = 30
)

$ErrorActionPreference = "Stop"

if ($Database -notmatch '^[A-Za-z0-9_]+$') {
    throw "Nombre de base de datos invalido: '$Database'."
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $OutputDir = Join-Path $repoRoot "backups"
}

New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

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

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$baseName = "${Database}_${timestamp}.sql"
$finalSqlPath = Join-Path $OutputDir $baseName
$tmpSqlPath = "$finalSqlPath.tmp"
$shaPath = "$finalSqlPath.sha256"

$containerCnf = $null
$lockProc = $null

function Invoke-DockerStdin {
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

try {
    $escapedPass = $Password -replace '\\', '\\' -replace '"', '\"'
    $escapedUser = $User -replace '\\', '\\' -replace '"', '\"'
    $cnfContent = "[client]`nuser=`"$escapedUser`"`npassword=`"$escapedPass`"`n"

    $mkRes = Invoke-DockerStdin -DockerArgs @(
        "exec", "-i", $Container, "sh", "-c",
        'umask 077; f=$(mktemp /tmp/.my_tf_XXXXXX.cnf); cat > "$f"; printf "%s" "$f"'
    ) -StdinText $cnfContent

    if ($mkRes.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($mkRes.StdOut)) {
        throw "No se pudo crear el archivo temporal de credenciales en '$Container': $($mkRes.StdErr)"
    }
    $containerCnf = $mkRes.StdOut.Trim()

    # Sesion persistente para mantener GET_LOCK durante todo el mysqldump
    $psiLock = New-Object System.Diagnostics.ProcessStartInfo
    $psiLock.FileName = "docker"
    $psiLock.Arguments = "exec -i $Container mysql --defaults-extra-file=$containerCnf --batch --raw --unbuffered -N"
    $psiLock.RedirectStandardInput = $true
    $psiLock.RedirectStandardOutput = $true
    $psiLock.RedirectStandardError = $true
    $psiLock.UseShellExecute = $false
    $psiLock.CreateNoWindow = $true

    $lockProc = New-Object System.Diagnostics.Process
    $lockProc.StartInfo = $psiLock
    [void]$lockProc.Start()

    $lockProc.StandardInput.WriteLine("SELECT GET_LOCK('ticketflow_schema_migrations', $LockTimeout);")
    $lockProc.StandardInput.Flush()

    $readTask = $lockProc.StandardOutput.ReadLineAsync()
    if (-not $readTask.Wait(($LockTimeout + 10) * 1000)) {
        throw "Tiempo de espera agotado al intentar adquirir GET_LOCK('ticketflow_schema_migrations')."
    }

    $lockValue = $readTask.Result
    if ($lockValue -ne "1") {
        $errOut = ""
        if ($lockProc.HasExited) {
            $errOut = $lockProc.StandardError.ReadToEnd()
        }
        throw "No se pudo adquirir el bloqueo 'ticketflow_schema_migrations' (resultado='$lockValue'). $errOut"
    }

    Write-Host "[OK] Bloqueo 'ticketflow_schema_migrations' adquirido. Ejecutando mysqldump..."

    $psiDump = New-Object System.Diagnostics.ProcessStartInfo
    $psiDump.FileName = "docker"
    $psiDump.Arguments = @(
        "exec", $Container, "mysqldump",
        "--defaults-extra-file=$containerCnf",
        "--single-transaction",
        "--quick",
        "--routines",
        "--triggers",
        "--events",
        "--hex-blob",
        "--set-gtid-purged=OFF",
        "--no-create-db",
        "--default-character-set=utf8mb4",
        $Database
    ) -join " "
    $psiDump.RedirectStandardOutput = $true
    $psiDump.RedirectStandardError = $true
    $psiDump.UseShellExecute = $false
    $psiDump.CreateNoWindow = $true

    $dumpProc = New-Object System.Diagnostics.Process
    $dumpProc.StartInfo = $psiDump
    [void]$dumpProc.Start()

    $fs = [System.IO.File]::Open($tmpSqlPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $dumpProc.StandardOutput.BaseStream.CopyTo($fs)
    }
    finally {
        $fs.Dispose()
    }

    $dumpErr = $dumpProc.StandardError.ReadToEnd()
    $dumpProc.WaitForExit()

    if ($dumpProc.ExitCode -ne 0) {
        throw "mysqldump fallo con codigo $($dumpProc.ExitCode): $dumpErr"
    }

    $tmpInfo = Get-Item -LiteralPath $tmpSqlPath
    if ($tmpInfo.Length -le 0) {
        throw "El archivo de respaldo generado esta vacio."
    }

    $tailLines = Get-Content -LiteralPath $tmpSqlPath -Tail 5 -Encoding UTF8 -ErrorAction SilentlyContinue
    $hasDumpCompleted = ($tailLines -join "`n") -match "-- Dump completed"
    if (-not $hasDumpCompleted) {
        throw "El archivo de respaldo parece incompleto (no contiene '-- Dump completed')."
    }

    Move-Item -LiteralPath $tmpSqlPath -Destination $finalSqlPath -Force

    $hashHex = (Get-FileHash -LiteralPath $finalSqlPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $shaLine = "$hashHex  $baseName"
    [System.IO.File]::WriteAllText($shaPath, "$shaLine`n", [System.Text.UTF8Encoding]::new($false))

    Write-Host "[OK] Respaldo generado: $finalSqlPath ($($tmpInfo.Length) bytes)"
    Write-Host "[OK] SHA-256 generado:  $shaPath ($hashHex)"
}
finally {
    if (Test-Path -LiteralPath $tmpSqlPath) {
        Remove-Item -LiteralPath $tmpSqlPath -Force -ErrorAction SilentlyContinue
    }

    if ($null -ne $lockProc) {
        try {
            if (-not $lockProc.HasExited) {
                $lockProc.StandardInput.WriteLine("SELECT RELEASE_LOCK('ticketflow_schema_migrations');")
                $lockProc.StandardInput.WriteLine("QUIT;")
                $lockProc.StandardInput.Flush()
                $lockProc.StandardInput.Close()
                if (-not $lockProc.WaitForExit(5000)) {
                    $lockProc.Kill()
                }
            }
        }
        catch {
            try { if (-not $lockProc.HasExited) { $lockProc.Kill() } } catch {}
        }
        finally {
            $lockProc.Dispose()
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($containerCnf)) {
        try {
            & docker exec $Container rm -f $containerCnf *> $null
        }
        catch {}
    }
}
