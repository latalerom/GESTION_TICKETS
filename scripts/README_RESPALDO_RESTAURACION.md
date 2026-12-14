# Respaldo y Restauración Aislada — Gestión de Tickets / TicketFlow

Este directorio contiene las herramientas operativas de respaldo lógico consistente y restauración aislada para **MySQL 8.4.13**.

## Archivos incluidos

- `scripts/backup_db.ps1` / `scripts/backup_db.sh`: generan un respaldo `.sql` y su suma de verificación `.sha256` en `./backups/` (excluido de Git vía `.gitignore`).
- `scripts/restore_db.ps1` / `scripts/restore_db.sh`: verifican el `.sha256`, rechazan cualquier intento de sobrescribir `soporte_db`, recrean la base aislada (`soporte_db_restore_test` por defecto) previa confirmación explícita, importan el respaldo y ejecutan `verify_restore.sql`.
- `scripts/verify_restore.sql`: compara conteos de filas, `CHECKSUM TABLE`, digests deterministas por fila (`BIT_XOR` de `SHA2` de 128 bits, `NULL`-safe y con soporte binario/`JSON`), índices, restricciones (`PK`, `UK`, `FK`, `CHECK`), definiciones de los 3 procedimientos, 2 triggers y 2 vistas, registros/checksums de `schema_migrations` (`001`–`004`) y cláusulas `DEFINER`.

## Uso rápido

### 1. Respaldo consistente

PowerShell (Windows):

```powershell
.\scripts\backup_db.ps1 -Container mysql_db -Database soporte_db -User root
```

Bash (Linux / Git Bash):

```bash
./scripts/backup_db.sh --container mysql_db --database soporte_db --user root
```

> Si no se define la variable de entorno `DB_BACKUP_PASSWORD`, ambos scripts solicitan la contraseña de forma oculta. Nunca pasan la contraseña como argumento en línea de comandos; generan un archivo temporal `--defaults-extra-file` con permisos `0600` (`umask 077`) dentro del contenedor y lo eliminan en el bloque `finally` / `trap EXIT`.

### 2. Restauración aislada y validación

PowerShell:

```powershell
.\scripts\restore_db.ps1 `
  -BackupFile .\backups\soporte_db_YYYYMMDD_HHMMSS.sql `
  -Container mysql_db `
  -TargetDatabase soporte_db_restore_test `
  -SourceDatabase soporte_db `
  -User root `
  -ConfirmRecreate
```

Bash:

```bash
./scripts/restore_db.sh \
  --backup-file ./backups/soporte_db_YYYYMMDD_HHMMSS.sql \
  --container mysql_db \
  --target-db soporte_db_restore_test \
  --source-db soporte_db \
  --user root \
  --yes
```

Si se omite `-ConfirmRecreate` / `--yes`, el script exige escribir literalmente `RECREAR` antes de ejecutar `DROP DATABASE` / `CREATE DATABASE` sobre la base de pruebas.

## Mecanismo de consistencia y limitaciones

1. **Snapshot InnoDB + bloqueo de migraciones (`GET_LOCK`)**:
   - `mysqldump --single-transaction` proporciona una instantánea MVCC consistente para tablas InnoDB, pero **no protege contra operaciones DDL concurrentes** (`ALTER TABLE`, `DROP TABLE`, etc.) ejecutadas durante el volcado.
   - Para evitar carreras con `MigrationService`, ambos scripts de respaldo mantienen abierta una sesión persistente de `mysql` que adquiere `SELECT GET_LOCK('ticketflow_schema_migrations', 30)` antes de iniciar `mysqldump` y ejecuta `RELEASE_LOCK('ticketflow_schema_migrations')` al finalizar o ante error/interrupción.
   - Si otro proceso (como una migración en curso) retiene el bloqueo, el respaldo aborta sin generar archivos parciales.
2. **Escritura atómica**:
   - El volcado se escribe en un archivo `.tmp`. Solo si `mysqldump` termina con código `0`, el archivo tiene tamaño mayor a cero y contiene la marca `-- Dump completed`, se renombra a `.sql` y se genera `.sha256`.
3. **Ausencia de `CREATE DATABASE` y `USE`**:
   - Se utiliza `--no-create-db`, lo que evita incluir `CREATE DATABASE` o `USE soporte_db` en el dump y permite restaurar de forma segura en `soporte_db_restore_test`.

## Consideraciones sobre `DEFINER` en MySQL 8.4.13

- `mysqldump --routines --triggers` exporta las cláusulas `DEFINER` originales (habitualmente `'root'@'%'` o `'root'@'localhost'`) en procedimientos almacenados y triggers, así como en vistas.
- Aunque las vistas `vw_resumen_tickets` y `vw_historial_tickets` usan `SQL SECURITY INVOKER`, en MySQL 8.4.13 la creación o restauración de objetos con un `DEFINER` distinto del usuario que ejecuta la importación requiere privilegios elevados (`SET_USER_ID` o `ALLOW_NONEXISTENT_DEFINER` / `SYSTEM_USER` según el caso).
- Al restaurar con `root` (usuario administrador de mantenimiento), los `DEFINER` se conservan sin error. Si en un entorno futuro se restaura con un usuario sin `SET_USER_ID`, será necesario que dicho usuario tenga el privilegio correspondiente o ajustar los `DEFINER` al usuario restaurador.

## Recuperación ante desastres (procedimiento controlado)

1. Verificar la integridad del archivo con su `.sha256`.
2. Validar primero la restauración en `soporte_db_restore_test` mediante `restore_db.ps1` / `restore_db.sh` y revisar la salida de `verify_restore.sql`.
3. Confirmar que `soporte_db_restore_test` contiene las 5 tablas (`usuario`, `ticket`, `ticket_historial`, `invitacion_usuario`, `schema_migrations`), los 3 procedimientos, 2 triggers y 2 vistas.
4. Si fuera necesario promover una restauración a producción en una ventana de mantenimiento, detener primero los servicios consumidores (`backend`), tomar un respaldo previo del estado actual y realizar la operación manualmente bajo supervisión del administrador de BD.
