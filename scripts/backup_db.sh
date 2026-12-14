#!/usr/bin/env bash
set -euo pipefail

export MSYS_NO_PATHCONV=1

CONTAINER="mysql_db"
DATABASE="soporte_db"
DB_USER="root"
DB_PASS="${DB_BACKUP_PASSWORD:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUTPUT_DIR="$REPO_ROOT/backups"
LOCK_TIMEOUT=30
LOCK_NAME="ticketflow_schema_migrations"

usage() {
    cat <<EOF
Uso: $0 [opciones]
  --container <nombre>     Contenedor Docker MySQL (default: mysql_db)
  --database <nombre>      Base de datos origen (default: soporte_db)
  --user <usuario>         Usuario MySQL (default: root)
  --output-dir <ruta>      Directorio de salida (default: ./backups)
  --lock-timeout <seg>     Tiempo de espera para GET_LOCK (default: 30)
  -h, --help               Muestra esta ayuda
La contrasena se lee de DB_BACKUP_PASSWORD o se solicita de forma oculta.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --container) CONTAINER="$2"; shift 2 ;;
        --database) DATABASE="$2"; shift 2 ;;
        --user) DB_USER="$2"; shift 2 ;;
        --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
        --lock-timeout) LOCK_TIMEOUT="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[ERROR] Opcion desconocida: $1" >&2; usage; exit 1 ;;
    esac
done

if [[ ! "$DATABASE" =~ ^[A-Za-z0-9_]+$ ]]; then
    echo "[ERROR] Nombre de base de datos invalido: '$DATABASE'" >&2
    exit 1
fi

if [[ -z "$DB_PASS" ]]; then
    read -r -s -p "Contrasena MySQL para usuario '$DB_USER': " DB_PASS
    echo ""
fi

mkdir -p "$OUTPUT_DIR"
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BASE_NAME="${DATABASE}_${TIMESTAMP}.sql"
FINAL_SQL="$OUTPUT_DIR/$BASE_NAME"
TMP_SQL="${FINAL_SQL}.tmp"
SHA_FILE="${FINAL_SQL}.sha256"

HOST_TMP_DIR="$(mktemp -d)"
chmod 700 "$HOST_TMP_DIR"
CONTAINER_CNF=""
LOCK_PID=""
LOCK_READ_FD=""
LOCK_WRITE_FD=""

cleanup() {
    local rc=$?
    set +e
    if [[ -n "$TMP_SQL" && -f "$TMP_SQL" ]]; then
        rm -f "$TMP_SQL"
    fi
    if [[ -n "$LOCK_WRITE_FD" ]]; then
        printf "SELECT RELEASE_LOCK('%s');\nQUIT;\n" "$LOCK_NAME" >&"$LOCK_WRITE_FD" 2>/dev/null || true
        eval "exec ${LOCK_WRITE_FD}>&-" 2>/dev/null || true
    fi
    if [[ -n "$LOCK_READ_FD" ]]; then
        eval "exec ${LOCK_READ_FD}<&-" 2>/dev/null || true
    fi
    if [[ -n "$LOCK_PID" ]]; then
        for _ in 1 2 3 4 5; do
            kill -0 "$LOCK_PID" 2>/dev/null || break
            sleep 0.2
        done
        kill "$LOCK_PID" 2>/dev/null || true
        wait "$LOCK_PID" 2>/dev/null || true
    fi
    if [[ -n "$CONTAINER_CNF" ]]; then
        docker exec "$CONTAINER" rm -f "$CONTAINER_CNF" >/dev/null 2>&1 || true
    fi
    if [[ -n "$HOST_TMP_DIR" && -d "$HOST_TMP_DIR" ]]; then
        rm -rf "$HOST_TMP_DIR"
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

ERR_LOG="$HOST_TMP_DIR/lock.err"

coproc LOCK_PROC {
    docker exec -i "$CONTAINER" mysql --defaults-extra-file="$CONTAINER_CNF" --batch --raw --unbuffered -N 2>"$ERR_LOG"
}
LOCK_PID="$LOCK_PROC_PID"
LOCK_READ_FD="${LOCK_PROC[0]}"
LOCK_WRITE_FD="${LOCK_PROC[1]}"

printf "SELECT GET_LOCK('%s', %d);\n" "$LOCK_NAME" "$LOCK_TIMEOUT" >&"$LOCK_WRITE_FD"

LOCK_RESULT=""
if ! IFS= read -r -t "$((LOCK_TIMEOUT + 10))" LOCK_RESULT <&"$LOCK_READ_FD"; then
    echo "[ERROR] Tiempo de espera agotado al adquirir GET_LOCK('$LOCK_NAME')." >&2
    cat "$ERR_LOG" >&2 || true
    exit 1
fi

LOCK_RESULT="${LOCK_RESULT//$'\r'/}"
if [[ "$LOCK_RESULT" != "1" ]]; then
    echo "[ERROR] No se pudo adquirir el bloqueo '$LOCK_NAME' (resultado='$LOCK_RESULT')." >&2
    cat "$ERR_LOG" >&2 || true
    exit 1
fi

echo "[OK] Bloqueo '$LOCK_NAME' adquirido. Ejecutando mysqldump..."

if ! docker exec "$CONTAINER" mysqldump \
    --defaults-extra-file="$CONTAINER_CNF" \
    --single-transaction \
    --quick \
    --routines \
    --triggers \
    --events \
    --hex-blob \
    --set-gtid-purged=OFF \
    --no-create-db \
    --default-character-set=utf8mb4 \
    "$DATABASE" > "$TMP_SQL"; then
    echo "[ERROR] mysqldump fallo durante el respaldo." >&2
    exit 1
fi

if [[ ! -s "$TMP_SQL" ]]; then
    echo "[ERROR] El archivo de respaldo generado esta vacio." >&2
    exit 1
fi

if ! tail -n 5 "$TMP_SQL" | grep -q -- "-- Dump completed"; then
    echo "[ERROR] El archivo de respaldo parece incompleto (falta '-- Dump completed')." >&2
    exit 1
fi

mv -f "$TMP_SQL" "$FINAL_SQL"

if command -v sha256sum >/dev/null 2>&1; then
    HASH_HEX="$(sha256sum "$FINAL_SQL" | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
    HASH_HEX="$(shasum -a 256 "$FINAL_SQL" | awk '{print $1}')"
else
    echo "[ERROR] No se encontro sha256sum ni shasum para generar el archivo .sha256." >&2
    exit 1
fi

printf '%s  %s\n' "$HASH_HEX" "$BASE_NAME" > "$SHA_FILE"
FILE_SIZE="$(wc -c < "$FINAL_SQL" | tr -d ' ')"

echo "[OK] Respaldo generado: $FINAL_SQL (${FILE_SIZE} bytes)"
echo "[OK] SHA-256 generado:  $SHA_FILE (${HASH_HEX})"
