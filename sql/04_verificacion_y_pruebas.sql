-- =============================================================================
-- 04_verificacion_y_pruebas.sql
-- Suite de verificación SQL y pruebas funcionales — TicketFlow
-- Motor objetivo: MySQL 8.0.39 (entorno aislado soporte_db_bench)
-- =============================================================================
-- ADVERTENCIA:
--   Ejecute las pruebas destructivas o de error ÚNICAMENTE sobre la base
--   desechable soporte_db_bench, nunca sobre datos reales.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. VERIFICACIÓN DE ÍNDICES (ejecutar ANTES y DESPUÉS de 01_optimizar_indices.sql)
-- -----------------------------------------------------------------------------
SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, SEQ_IN_INDEX, COLUMN_NAME, CARDINALITY, INDEX_TYPE
FROM information_schema.STATISTICS
WHERE TABLE_SCHEMA = DATABASE()
ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX;

SHOW INDEX FROM usuario;
SHOW INDEX FROM ticket;
SHOW INDEX FROM ticket_historial;
SHOW INDEX FROM invitacion_usuario;

-- Estadísticas de uso real (performance_schema)
SELECT OBJECT_NAME AS tabla, INDEX_NAME AS indice,
       COUNT_FETCH, COUNT_INSERT, COUNT_UPDATE, COUNT_DELETE
FROM performance_schema.table_io_waits_summary_by_index_usage
WHERE OBJECT_SCHEMA = DATABASE()
ORDER BY OBJECT_NAME, INDEX_NAME;

-- -----------------------------------------------------------------------------
-- 2. PLANES DE EJECUCIÓN (comparar ANTES y DESPUÉS en soporte_db_bench)
-- -----------------------------------------------------------------------------
EXPLAIN ANALYZE SELECT * FROM ticket WHERE usuario_id = 2 ORDER BY id DESC;
EXPLAIN ANALYZE SELECT * FROM ticket ORDER BY id DESC;
EXPLAIN ANALYZE
SELECT estado, prioridad, COUNT(*) AS total
FROM ticket
WHERE estado = 'pendiente' AND prioridad = 'alta'
  AND creado_en BETWEEN '2026-01-01 00:00:00' AND '2026-12-31 23:59:59'
GROUP BY estado, prioridad;
EXPLAIN ANALYZE SELECT * FROM ticket_historial WHERE ticket_id = 100 ORDER BY id DESC;
EXPLAIN ANALYZE SELECT COUNT(*) FROM usuario WHERE rol = 'admin' AND activo = true;
EXPLAIN ANALYZE SELECT * FROM invitacion_usuario WHERE email = 'bench001@example.test';
EXPLAIN ANALYZE SELECT * FROM ticket WHERE estado = 'resuelto';

-- -----------------------------------------------------------------------------
-- 3. PRUEBAS DE PROCEDIMIENTOS ALMACENADOS
-- -----------------------------------------------------------------------------
-- 3.1 sp_resumen_tickets: sin filtros y con filtros parciales
CALL sp_resumen_tickets(NULL, NULL, NULL, NULL, NULL);
CALL sp_resumen_tickets('2026-01-01 00:00:00', '2026-12-31 23:59:59', NULL, 'pendiente', 'alta');
CALL sp_resumen_tickets(NULL, NULL, 2, NULL, NULL);
CALL sp_resumen_tickets(NULL, NULL, NULL, NULL, 'critica'); -- Verificar plan sin estado

-- 3.2 sp_obtener_historial_ticket: caso válido y sin registros
CALL sp_obtener_historial_ticket(1);
CALL sp_obtener_historial_ticket(999999); -- Debe devolver 0 filas sin error

-- 3.3 sp_cerrar_ticket: prueba atómica con ROLLBACK controlado (no persiste)
-- Reemplace @t_id y @admin_id por IDs existentes en soporte_db_bench
SET @t_id = (SELECT id FROM ticket WHERE estado <> 'resuelto' LIMIT 1);
SET @admin_id = (SELECT id FROM usuario WHERE rol = 'admin' AND activo = true LIMIT 1);

START TRANSACTION;
CALL sp_cerrar_ticket(@t_id, @admin_id, 'Solucion aplicada en prueba controlada', @cerrado_en);
SELECT id, estado, cerrado_en, cerrado_por_id, solucion_cierre FROM ticket WHERE id = @t_id;
ROLLBACK; -- Verifica que el SP NO hizo COMMIT por su cuenta

-- Verificar que tras ROLLBACK el ticket volvió a su estado anterior
SELECT id, estado, cerrado_en, cerrado_por_id FROM ticket WHERE id = @t_id;

-- -----------------------------------------------------------------------------
-- 4. PRUEBAS DE TRIGGERS (verificar uno por uno en soporte_db_bench)
-- -----------------------------------------------------------------------------
-- 4.1 No-op sobre ticket resuelto (debe PERMITIRSE — simula backfill idempotente)
UPDATE ticket
   SET cerrado_en = COALESCE(cerrado_en, actualizado_en, creado_en, CURRENT_TIMESTAMP),
       cerrado_por_id = COALESCE(cerrado_por_id, asignado_a_id, usuario_id),
       solucion_cierre = COALESCE(NULLIF(TRIM(solucion_cierre), ''), 'Cierre migrado sin detalle registrado')
 WHERE estado = 'resuelto';

-- 4.2 Modificación de campo de negocio en ticket resuelto (debe FALLAR con SQLSTATE 45000)
-- UPDATE ticket SET titulo = 'Cambio prohibido' WHERE estado = 'resuelto' LIMIT 1;

-- 4.3 Sobrescritura de solucion_cierre ya existente (debe FALLAR con SQLSTATE 45000)
-- UPDATE ticket SET solucion_cierre = 'Otra solucion' WHERE estado = 'resuelto' LIMIT 1;

-- 4.4 Reapertura de ticket resuelto (debe FALLAR con SQLSTATE 45000)
-- UPDATE ticket SET estado = 'pendiente' WHERE estado = 'resuelto' LIMIT 1;

-- 4.5 Eliminación de ticket resuelto (debe FALLAR con SQLSTATE 45000)
-- DELETE FROM ticket WHERE estado = 'resuelto' LIMIT 1;

-- 4.6 Prueba de cascada FK ON DELETE SET NULL sobre usuario asignado/cerrador
-- Crear usuario temporal, asignarlo a un ticket resuelto (antes de resolver),
-- luego eliminarlo y verificar que FK SET NULL no sea bloqueada por el trigger.
