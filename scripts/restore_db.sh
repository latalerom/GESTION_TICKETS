#!/usr/bin/env bash
set -euo pipefail

export MSYS_NO_PATHCONV=1

BACKUP_FILE=""
CONTAINER="mysql_db"
TARGET_DB="soporte_db_restore_test"
SOURCE_DB="soporte_db"
DB_USER="root"
DB_PASS="${DB_BACKUP_PASSWORD:-}"
CONFIRM_RECREATE=0
SKIP_VERIFY=0
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    cat <<EOF
Uso: $0 --backup-file <ruta.sql> [opciones]
  --backup-file <ruta>     Archivo .sql a restaurar (obligatorio)
  --container <nombre>     Contenedor Docker MySQL (default: mysql_db)
  --target-db <nombre>     Base destino aislada (default: soporte_db_restore_test)
  --source-db <nombre>     Base origen protegida para validacion (default: soporte_db)
  --user <usuario>         Usuario MySQL (default: root)
  --yes                    Confirma recrear la base destino sin prompt interactivo
  --skip-verify            Omite la ejecucion automatica de verify_restore.sql
  -h, --help               Muestra esta ayuda
La contrasena se lee de DB_BACKUP_PASSWORD o se solicita de forma oculta.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --backup-file) BACKUP_FILE="$2"; shift 2 ;;
        --container) CONTAINER="$2"; shift 2 ;;
        --target-db) TARGET_DB="$2"; shift 2 ;;
        --source-db) SOURCE_DB="$2"; shift 2 ;;
        --user) DB_USER="$2"; shift 2 ;;
        --yes) CONFIRM_RECREATE=1; shift ;;
        --skip-verify) SKIP_VERIFY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[ERROR] Opcion desconocida: $1" >&2; usage; exit 1 ;;
    esac
done

if [[ -z "$BACKUP_FILE" ]]; then
    echo "[ERROR] Debe especificar --backup-file <ruta.sql>." >&2
    usage
    exit 1
fi

if [[ ! "$TARGET_DB" =~ ^[A-Za-z0-9_]+$ ]]; then
    echo "[ERROR] Nombre de base destino invalido: '$TARGET_DB'" >&2
    exit 1
fi

if [[ ! "$SOURCE_DB" =~ ^[A-Za-z0-9_]+$ ]]; then
    echo "[ERROR] Nombre de base origen invalido: '$SOURCE_DB'" >&2
    exit 1
fi

TARGET_LOWER="$(printf '%s' "$TARGET_DB" | tr '[:upper:]' '[:lower:]')"
SOURCE_LOWER="$(printf '%s' "$SOURCE_DB" | tr '[:upper:]' '[:lower:]')"
case "$TARGET_LOWER" in
    soporte_db|"$SOURCE_LOWER"|mysql|information_schema|performance_schema|sys)
        echo "[ERROR] SEGURIDAD: Se rechaza restaurar sobre la base protegida/origen '$TARGET_DB'." >&2
        exit 1
        ;;
esac

if [[ ! -s "$BACKUP_FILE" ]]; then
    echo "[ERROR] No existe o esta vacio el archivo de respaldo: '$BACKUP_FILE'" >&2
    exit 1
fi

SHA_FILE="${BACKUP_FILE}.sha256"
if [[ ! -f "$SHA_FILE" ]]; then
    echo "[ERROR] Falta el archivo de verificacion SHA-256: '$SHA_FILE'" >&2
    exit 1
fi

EXPECTED_HASH="$(awk '{print tolower($1)}' "$SHA_FILE" | head -n 1)"
if [[ ! "$EXPECTED_HASH" =~ ^[0-9a-f]{64}$ ]]; then
    echo "[ERROR] Formato invalido en '$SHA_FILE'." >&2
    exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
    ACTUAL_HASH="$(sha256sum "$BACKUP_FILE" | awk '{print tolower($1)}')"
elif command -v shasum >/dev/null 2>&1; then
    ACTUAL_HASH="$(shasum -a 256 "$BACKUP_FILE" | awk '{print tolower($1)}')"
else
    echo "[ERROR] No se encontro sha256sum ni shasum." >&2
    exit 1
fi

if [[ "$ACTUAL_HASH" != "$EXPECTED_HASH" ]]; then
    echo "[ERROR] INTEGRIDAD FALLIDA: SHA-256 esperado=$EXPECTED_HASH actual=$ACTUAL_HASH" >&2
    exit 1
fi
echo "[OK] SHA-256 verificado: $ACTUAL_HASH"

if head -n 60 "$BACKUP_FILE" | grep -qiE '^\s*(CREATE\s+DATABASE|USE\s+`?soporte_db`?)\b'; then
    echo "[ERROR] SEGURIDAD: El dump contiene CREATE DATABASE o USE soporte_db." >&2
    exit 1
fi

if [[ "$CONFIRM_RECREATE" -ne 1 ]]; then
    read -r -p "Esta accion recreara la base aislada '$TARGET_DB' en '$CONTAINER'. Escriba 'RECREAR' para continuar: " REPLY_CONFIRM
    if [[ "$REPLY_CONFIRM" != "RECREAR" ]]; then
        echo "[ERROR] Restauracion cancelada por el usuario." >&2
        exit 1
    fi
fi

if [[ -z "$DB_PASS" ]]; then
    read -r -s -p "Contrasena MySQL para usuario '$DB_USER': " DB_PASS
    echo ""
fi

CONTAINER_CNF=""
cleanup() {
    local rc=$?
    set +e
    if [[ -n "$CONTAINER_CNF" ]]; then
        docker exec "$CONTAINER" rm -f "$CONTAINER_CNF" >/dev/null 2>&1 || true
    fi
    exit "$rc"
}
trap cleanup EXIT INT TERM

escape_cnf() {
    local val="$1"
    val="${val//\\/\\\\}"
    val="${val//\"/\\\"}"
    printf '%s' "$val"
}

ESC_USER="$(escape_cnf "$DB_USER")"
ESC_PASS="$(escape_cnf "$DB_PASS")"

CONTAINER_CNF="$(printf '[client]\nuser="%s"\npassword="%s"\n' "$ESC_USER" "$ESC_PASS" | \
    docker exec -i "$CONTAINER" sh -c 'umask 077; f=$(mktemp /tmp/.my_tf_XXXXXX.cnf); cat > "$f"; printf "%s" "$f"')"

if [[ -z "$CONTAINER_CNF" ]]; then
    echo "[ERROR] No se pudo crear archivo temporal de credenciales en '$CONTAINER'." >&2
    exit 1
fi

printf 'DROP DATABASE IF EXISTS `%s`;\nCREATE DATABASE `%s` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;\n' "$TARGET_DB" "$TARGET_DB" | \
    docker exec -i "$CONTAINER" mysql --defaults-extra-file="$CONTAINER_CNF"
echo "[OK] Base aislada '$TARGET_DB' recreada."

docker exec -i "$CONTAINER" mysql \
    --defaults-extra-file="$CONTAINER_CNF" \
    --default-character-set=utf8mb4 \
    "$TARGET_DB" < "$BACKUP_FILE"
echo "[OK] Respaldo restaurado exitosamente en '$TARGET_DB'."

if [[ "$SKIP_VERIFY" -ne 1 ]]; then
    VERIFY_SQL="$SCRIPT_DIR/verify_restore.sql"
    if [[ ! -f "$VERIFY_SQL" ]]; then
        echo "[ERROR] No se encontro '$VERIFY_SQL'." >&2
        exit 1
    fi
    {
        printf "SET @src_db = '%s';\nSET @dst_db = '%s';\n" "$SOURCE_DB" "$TARGET_DB"
        cat "$VERIFY_SQL"
    } | docker exec -i "$CONTAINER" mysql \
        --defaults-extra-file="$CONTAINER_CNF" \
        --default-character-set=utf8mb4 \
        --table \
        "$TARGET_DB"
    echo "[OK] Validacion de integridad entre '$SOURCE_DB' y '$TARGET_DB' completada sin discrepancias."
fi
