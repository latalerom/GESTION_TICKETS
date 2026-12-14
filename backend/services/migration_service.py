import hashlib
import logging
import re
from pathlib import Path

from models import db

logger = logging.getLogger(__name__)

SQL_DIR = Path(__file__).resolve().parent.parent.parent / "sql"

# Orden explícito y reproducible de migraciones versionadas.
# Los scripts 01b (reversión), 04 (verificación) y 05 (benchmark sintético)
# NO forman parte de la inicialización automática de la aplicación.
ORDERED_MIGRATIONS = (
    ("001_optimizar_indices", "01_optimizar_indices.sql"),
    ("002_procedimientos_almacenados", "02_procedimientos_almacenados.sql"),
    ("003_triggers_inmutabilidad", "03_triggers.sql"),
    ("004_vistas_consulta", "06_vistas.sql"),
    ("005_recuperacion_contrasena", "07_recuperacion_contrasena.sql"),
)

MIGRATION_LOCK_NAME = "ticketflow_schema_migrations"
MIGRATION_LOCK_TIMEOUT = 60
MAX_ERROR_LENGTH = 2000

DELIMITER_RE = re.compile(r"^\s*DELIMITER\s+(\S+)\s*$", re.IGNORECASE)


def strip_inline_sql_comment(line: str) -> str:
    """Elimina comentarios '-- ...' fuera de literales entre comillas simples o dobles."""
    in_single = False
    in_double = False
    i = 0
    length = len(line)

    while i < length:
        ch = line[i]
        if ch == "\\" and (in_single or in_double) and i + 1 < length:
            i += 2
            continue
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "-" and not in_single and not in_double and i + 1 < length and line[i + 1] == "-":
            if i == 0 or line[i - 1].isspace() or (i + 2 < length and line[i + 2].isspace()):
                return line[:i]
        i += 1

    return line


def split_sql_statements(sql_content: str) -> list[str]:
    """Divide un script SQL respetando directivas DELIMITER y comentarios '--'.

    Permite ejecutar scripts con procedimientos almacenados y triggers en MySQL
    a través de PyMySQL sin requerir el cliente CLI 'mysql'.
    """
    statements: list[str] = []
    delimiter = ";"
    buffer: list[str] = []

    for raw_line in sql_content.splitlines():
        match = DELIMITER_RE.match(raw_line)
        if match:
            pending = "\n".join(buffer).strip()
            if pending:
                statements.append(pending)
                buffer = []
            delimiter = match.group(1)
            continue

        cleaned = strip_inline_sql_comment(raw_line)
        if not cleaned.strip():
            continue

        buffer.append(cleaned)
        joined = "\n".join(buffer)
        if joined.rstrip().endswith(delimiter):
            statement = joined.rstrip()[: -len(delimiter)].strip()
            if statement:
                statements.append(statement)
            buffer = []

    trailing = "\n".join(buffer).strip()
    if trailing:
        if trailing.endswith(delimiter):
            trailing = trailing[: -len(delimiter)].strip()
        if trailing:
            statements.append(trailing)

    return statements


class MigrationService:
    """Ejecuta migraciones SQL versionadas con bloqueo distribuido y estados.

    Todas las operaciones (GET_LOCK, lectura/escritura de schema_migrations,
    ejecución DDL y RELEASE_LOCK) comparten la misma conexión física para
    garantizar la semántica de bloqueo de sesión de MySQL 8.

    Comportamiento fail-closed:
      - Si una migración ya aplicada tiene distinto checksum SHA-256 -> RuntimeError.
      - Si alguna migración está en estado 'running' o 'failed' -> RuntimeError
        hasta que un operador la inspeccione y recupere manualmente.
      - Ante excepción durante la ejecución de una migración se registra
        status='failed' con contexto de sentencia y se bloquea el arranque.
    """

    def __init__(
        self,
        sql_dir: Path = SQL_DIR,
        migrations=ORDERED_MIGRATIONS,
        lock_name: str = MIGRATION_LOCK_NAME,
        lock_timeout: int = MIGRATION_LOCK_TIMEOUT,
    ):
        self.sql_dir = Path(sql_dir)
        self.migrations = migrations
        self.lock_name = lock_name
        self.lock_timeout = lock_timeout

    def acquire_lock(self, cursor) -> None:
        cursor.execute("SELECT GET_LOCK(%s, %s)", (self.lock_name, self.lock_timeout))
        row = cursor.fetchone()
        if not row or row[0] != 1:
            raise RuntimeError(
                f"No se pudo adquirir el bloqueo de migraciones '{self.lock_name}' "
                f"en {self.lock_timeout}s."
            )

    def release_lock(self, cursor) -> bool:
        cursor.execute("SELECT RELEASE_LOCK(%s)", (self.lock_name,))
        row = cursor.fetchone()
        return bool(row and row[0] == 1)

    TRACKING_COLUMNS = (
        (
            "status",
            "ENUM('running', 'applied', 'failed') NOT NULL DEFAULT 'applied' AFTER checksum",
        ),
        ("error_message", "TEXT NULL AFTER status"),
        (
            "updated_at",
            "DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP AFTER applied_at",
        ),
    )

    def ensure_tracking_table(self, cursor) -> None:
        cursor.execute(
            """
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version VARCHAR(100) NOT NULL,
                filename VARCHAR(255) NOT NULL,
                checksum CHAR(64) NOT NULL,
                status ENUM('running', 'applied', 'failed') NOT NULL DEFAULT 'applied',
                error_message TEXT NULL,
                applied_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
                PRIMARY KEY (version)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
            """
        )

        # Actualizar tablas schema_migrations creadas con la primera versión
        # (sin status, error_message ni updated_at), conservando filas previas.
        cursor.execute(
            """
            SELECT COLUMN_NAME
              FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA = DATABASE()
               AND TABLE_NAME = 'schema_migrations'
            """
        )
        existing_cols = {row[0] for row in cursor.fetchall()}

        for col_name, col_def in self.TRACKING_COLUMNS:
            if col_name not in existing_cols:
                cursor.execute(
                    f"ALTER TABLE schema_migrations ADD COLUMN `{col_name}` {col_def}"
                )

    def get_migration_records(self, cursor) -> dict[str, dict]:
        cursor.execute(
            "SELECT version, checksum, status, error_message FROM schema_migrations"
        )
        return {
            row[0]: {
                "checksum": row[1],
                "status": row[2],
                "error_message": row[3],
            }
            for row in cursor.fetchall()
        }

    def mark_running(self, cursor, raw_conn, version: str, filename: str, checksum: str) -> None:
        cursor.execute(
            """
            INSERT INTO schema_migrations (version, filename, checksum, status, error_message)
            VALUES (%s, %s, %s, 'running', NULL)
            """,
            (version, filename, checksum),
        )
        raw_conn.commit()

    def mark_applied(self, cursor, raw_conn, version: str) -> None:
        cursor.execute(
            """
            UPDATE schema_migrations
               SET status = 'applied',
                   error_message = NULL,
                   applied_at = UTC_TIMESTAMP()
             WHERE version = %s
            """,
            (version,),
        )
        raw_conn.commit()

    def mark_failed(self, cursor, raw_conn, version: str, error_message: str) -> None:
        truncated = error_message[:MAX_ERROR_LENGTH]
        cursor.execute(
            """
            UPDATE schema_migrations
               SET status = 'failed',
                   error_message = %s
             WHERE version = %s
            """,
            (truncated, version),
        )
        raw_conn.commit()

    def run_serialized(self, callback):
        """Ejecuta una función bajo bloqueo distribuido GET_LOCK en MySQL."""
        if db.engine.dialect.name != "mysql":
            return callback(None)

        raw_conn = db.engine.raw_connection()
        lock_acquired = False
        release_succeeded = False

        try:
            with raw_conn.cursor() as cursor:
                self.acquire_lock(cursor)
                lock_acquired = True

            return callback(raw_conn)
        finally:
            if lock_acquired:
                try:
                    with raw_conn.cursor() as cursor:
                        release_succeeded = self.release_lock(cursor)
                    if not release_succeeded:
                        logger.error(
                            "RELEASE_LOCK('%s') no confirmo liberacion; "
                            "se invalidara la conexion antes de devolverla al pool.",
                            self.lock_name,
                        )
                except Exception:
                    logger.exception(
                        "Error al liberar bloqueo '%s'; se invalidara la conexion.",
                        self.lock_name,
                    )

            if lock_acquired and not release_succeeded:
                if hasattr(raw_conn, "invalidate"):
                    raw_conn.invalidate()
                else:
                    raw_conn.close()
            else:
                raw_conn.close()

    def apply_pending(self, raw_conn=None) -> list[str]:
        if db.engine.dialect.name != "mysql":
            logger.info(
                "Omitiendo migraciones SQL de MySQL en dialecto %s",
                db.engine.dialect.name,
            )
            return []

        if raw_conn is None:
            return self.run_serialized(lambda conn: self.apply_pending(raw_conn=conn))

        executed: list[str] = []
        with raw_conn.cursor() as cursor:
            self.ensure_tracking_table(cursor)
            raw_conn.commit()

            records = self.get_migration_records(cursor)

            # Fail-closed: no continuar si hay alguna migración en running/failed
            for version, rec in records.items():
                if rec["status"] in ("running", "failed"):
                    raise RuntimeError(
                        f"La migracion '{version}' se encuentra en estado '{rec['status']}'. "
                        f"Se bloquea el arranque hasta su inspeccion y recuperacion manual. "
                        f"Detalle: {rec['error_message'] or 'sin detalle registrado'}"
                    )

            for version, filename in self.migrations:
                path = self.sql_dir / filename
                if not path.is_file():
                    raise FileNotFoundError(
                        f"Archivo de migracion no encontrado: {path}"
                    )

                content = path.read_text(encoding="utf-8")
                checksum = hashlib.sha256(content.encode("utf-8")).hexdigest()

                if version in records:
                    stored_checksum = records[version]["checksum"]
                    if stored_checksum != checksum:
                        raise RuntimeError(
                            f"Discrepancia de checksum SHA-256 en la migracion ya aplicada "
                            f"'{version}' ({filename}). Esperado: {stored_checksum}, "
                            f"actual: {checksum}. Arranque bloqueado."
                        )
                    continue

                statements = split_sql_statements(content)
                logger.info(
                    "Aplicando migracion %s (%s, %d sentencias)...",
                    version,
                    filename,
                    len(statements),
                )
                self.mark_running(cursor, raw_conn, version, filename, checksum)

                for idx, stmt in enumerate(statements, start=1):
                    snippet = " ".join(stmt.split())[:160]
                    try:
                        cursor.execute(stmt)
                    except Exception as exc:
                        error_msg = (
                            f"Fallo en migracion '{version}' ({filename}), "
                            f"sentencia #{idx}/{len(statements)} "
                            f"[{snippet}]: {exc}"
                        )
                        logger.exception("%s", error_msg)
                        try:
                            # Nota: en MySQL los DDL ya ejecutados tienen commit implícito.
                            self.mark_failed(cursor, raw_conn, version, error_msg)
                        except Exception:
                            logger.exception(
                                "No se pudo actualizar estado 'failed' para '%s'",
                                version,
                            )
                        raise RuntimeError(error_msg) from exc

                self.mark_applied(cursor, raw_conn, version)
                executed.append(version)
                logger.info("Migracion %s aplicada correctamente.", version)

        return executed
