# Procedimiento de recuperación de migraciones (`schema_migrations`)

En MySQL 8 las sentencias DDL (`CREATE/DROP PROCEDURE`, `CREATE/DROP TRIGGER`, `DROP INDEX`, `CREATE INDEX`, `ALTER TABLE`) realizan **commits implícitos**. Por ello, `MigrationService` **bloquea el arranque** si detecta cualquier migración en estado `running` o `failed`, o si detecta una discrepancia de checksum SHA-256.

> **Nunca** marque automáticamente una migración como `applied` ni la re-ejecute a ciegas sin inspeccionar el estado real de la base de datos.

## 1. Diagnóstico inicial

```sql
SELECT version, filename, status, error_message, applied_at, updated_at
FROM schema_migrations
ORDER BY version;
```

## 2. Recuperación por tipo de caso

### Caso A: `001_optimizar_indices` en `running` o `failed`
1. Verificar qué índices existen actualmente:
   ```sql
   SELECT TABLE_NAME, INDEX_NAME
   FROM information_schema.STATISTICS
   WHERE TABLE_SCHEMA = DATABASE()
   ORDER BY TABLE_NAME, INDEX_NAME;
   ```
2. Si desea **completar** la migración: ejecute manualmente `sql/01_optimizar_indices.sql` (es idempotente) y confirme que solo queden los 10 índices secundarios aprobados + PK + UK.
3. Si desea **revertir** al estado previo: ejecute `sql/01b_revertir_indices.sql` y confirme la restauración de los 9 índices.
4. Una vez verificado el estado real y corregida la causa raíz, elimine el registro fallido únicamente si desea que `MigrationService` la re-ejecute en el próximo arranque (o actualice `status='applied'` **solo** si ya comprobó que todos los cambios quedaron aplicados).

### Caso B: `002_procedimientos_almacenados` en `running` o `failed`
1. Listar procedimientos creados:
   ```sql
   SHOW PROCEDURE STATUS WHERE Db = DATABASE();
   ```
2. Corregir la causa registrada en `error_message` (sentencia `#N` y fragmento SQL).
3. Eliminar el registro fallido en `schema_migrations`, reiniciar el backend o ejecutar manualmente `sql/02_procedimientos_almacenados.sql` (todos los procedimientos usan `DROP PROCEDURE IF EXISTS`).
4. Verificar los 3 procedimientos (`sp_resumen_tickets`, `sp_obtener_historial_ticket`, `sp_cerrar_ticket`) antes de habilitar el tráfico.

### Caso C: `003_triggers_inmutabilidad` en `running` o `failed`
1. Listar triggers creados:
   ```sql
   SHOW TRIGGERS FROM soporte_db;
   ```
2. Corregir la causa del error y verificar que no haya triggers parciales o inválidos.
3. Ejecutar manualmente `sql/03_triggers.sql` (usa `DROP TRIGGER IF EXISTS`) o eliminar el registro en `schema_migrations` para re-ejecutarlo en el siguiente arranque.

### Caso D: Discrepancia de checksum SHA-256
1. **No sobrescriba** el `checksum` almacenado para silenciar la alerta.
2. Compare el archivo actual en `sql/` contra el historial de Git para identificar qué cambió después de que la migración ya había sido aplicada.
3. Si el cambio es una nueva modificación de esquema, **cree una nueva migración versionada** (por ejemplo, `004_...`) en lugar de editar una migración histórica ya aplicada.
