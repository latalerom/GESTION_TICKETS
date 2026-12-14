-- =============================================================================
-- 01_optimizar_indices.sql
-- Migración reversible de optimización de índices — TicketFlow / soporte_db
-- Rama: mejora-bd-optimizacion-triggers-procedimientos
-- Motor objetivo: MySQL 8.0 (probado estáticamente para compatibilidad 8.0.39)
-- =============================================================================
-- IMPORTANTE:
--   1. Realice un respaldo previo completo antes de ejecutar en datos reales.
--   2. No modifique ni elimine el archivo original de referencia datyabase.sql.
--   3. Esta migración es IDEMPOTENTE: verifica existencia en
--      information_schema.STATISTICS antes de eliminar cada índice.
--   4. Para revertir, ejecute 01b_revertir_indices.sql.
--   5. Antes de aplicar definitivamente sobre producción, valide con
--      04_verificacion_y_pruebas.sql y 05_datos_prueba_bench.sql.
--
-- CLASIFICACIÓN DE LOS 9 ÍNDICES ELIMINADOS:
--   A) Cubiertos por prefijo izquierdo de otro índice (2):
--      - ticket.ix_ticket_estado              (cubierto por ix_ticket_estado_prioridad_creado)
--      - invitacion_usuario.ix_invitacion_usuario_email
--                                             (cubierto por ix_invitacion_usuario_email_usada_expira)
--   B) No utilizados en las consultas actuales del backend (7):
--      - usuario.ix_usuario_activo
--      - ticket.ix_ticket_usuario_estado      (solapado parcialmente con ix_ticket_usuario_id)
--      - ticket.ix_ticket_asignado_estado     (solapado parcialmente con ix_ticket_asignado_a_id)
--      - ticket.ix_ticket_prioridad
--      - ticket_historial.ix_ticket_historial_accion
--      - ticket_historial.ix_ticket_historial_creado_en
--      - invitacion_usuario.ix_invitacion_usuario_expira_en
--
-- ÍNDICES CONSERVADOS (10 secundarios no-únicos + PK + UK):
--   usuario:            ix_usuario_rol (más PK id, UK uq_usuario_email)
--   ticket:             ix_ticket_usuario_id (FK), ix_ticket_asignado_a_id (FK),
--                       ix_ticket_cerrado_por_id (FK), ix_ticket_creado_en,
--                       ix_ticket_estado_prioridad_creado (más PK id)
--   ticket_historial:   ix_ticket_historial_ticket_id (FK),
--                       ix_ticket_historial_usuario_id (FK) (más PK id)
--   invitacion_usuario: ix_invitacion_usuario_invitado_por_id (FK),
--                       ix_invitacion_usuario_email_usada_expira
--                       (más PK id, UK uq_invitacion_usuario_token)
-- =============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS sp_drop_index_if_exists$$
CREATE PROCEDURE sp_drop_index_if_exists(
    IN p_table_name VARCHAR(64),
    IN p_index_name VARCHAR(64)
)
BEGIN
    DECLARE v_exists INT DEFAULT 0;

    SELECT COUNT(*)
      INTO v_exists
      FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND TABLE_NAME = p_table_name
       AND INDEX_NAME = p_index_name;

    IF v_exists > 0 THEN
        SET @sql_stmt = CONCAT(
            'DROP INDEX `', p_index_name, '` ON `', p_table_name, '`'
        );
        PREPARE stmt FROM @sql_stmt;
        EXECUTE stmt;
        DEALLOCATE PREPARE stmt;
    END IF;
END$$

DELIMITER ;

-- A) Índices cubiertos por prefijo izquierdo de otro índice compuesto
CALL sp_drop_index_if_exists('ticket', 'ix_ticket_estado');
CALL sp_drop_index_if_exists('invitacion_usuario', 'ix_invitacion_usuario_email');

-- B) Índices no utilizados en las consultas actuales del backend
CALL sp_drop_index_if_exists('usuario', 'ix_usuario_activo');
CALL sp_drop_index_if_exists('ticket', 'ix_ticket_usuario_estado');
CALL sp_drop_index_if_exists('ticket', 'ix_ticket_asignado_estado');
CALL sp_drop_index_if_exists('ticket', 'ix_ticket_prioridad');
CALL sp_drop_index_if_exists('ticket_historial', 'ix_ticket_historial_accion');
CALL sp_drop_index_if_exists('ticket_historial', 'ix_ticket_historial_creado_en');
CALL sp_drop_index_if_exists('invitacion_usuario', 'ix_invitacion_usuario_expira_en');

-- Limpieza del helper temporal de migración
DROP PROCEDURE IF EXISTS sp_drop_index_if_exists;
