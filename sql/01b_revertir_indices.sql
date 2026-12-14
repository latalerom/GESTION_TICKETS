-- =============================================================================
-- 01b_revertir_indices.sql
-- Script de reversión para 01_optimizar_indices.sql — TicketFlow / soporte_db
-- Restaura de forma idempotente los 9 índices eliminados.
-- Motor objetivo: MySQL 8.0 (compatibilidad 8.0.39)
-- =============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS sp_create_index_if_missing$$
CREATE PROCEDURE sp_create_index_if_missing(
    IN p_table_name VARCHAR(64),
    IN p_index_name VARCHAR(64),
    IN p_columns_sql VARCHAR(255)
)
BEGIN
    DECLARE v_exists INT DEFAULT 0;

    SELECT COUNT(*)
      INTO v_exists
      FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND TABLE_NAME = p_table_name
       AND INDEX_NAME = p_index_name;

    IF v_exists = 0 THEN
        SET @sql_stmt = CONCAT(
            'CREATE INDEX `', p_index_name, '` ON `', p_table_name, '` (', p_columns_sql, ')'
        );
        PREPARE stmt FROM @sql_stmt;
        EXECUTE stmt;
        DEALLOCATE PREPARE stmt;
    END IF;
END$$

DELIMITER ;

-- A) Restaurar índices que estaban cubiertos por prefijo izquierdo
CALL sp_create_index_if_missing('ticket', 'ix_ticket_estado', '`estado`');
CALL sp_create_index_if_missing('invitacion_usuario', 'ix_invitacion_usuario_email', '`email`');

-- B) Restaurar índices que no estaban utilizados en consultas actuales
CALL sp_create_index_if_missing('usuario', 'ix_usuario_activo', '`activo`');
CALL sp_create_index_if_missing('ticket', 'ix_ticket_usuario_estado', '`usuario_id`, `estado`');
CALL sp_create_index_if_missing('ticket', 'ix_ticket_asignado_estado', '`asignado_a_id`, `estado`');
CALL sp_create_index_if_missing('ticket', 'ix_ticket_prioridad', '`prioridad`');
CALL sp_create_index_if_missing('ticket_historial', 'ix_ticket_historial_accion', '`accion`');
CALL sp_create_index_if_missing('ticket_historial', 'ix_ticket_historial_creado_en', '`creado_en`');
CALL sp_create_index_if_missing('invitacion_usuario', 'ix_invitacion_usuario_expira_en', '`expira_en`');

DROP PROCEDURE IF EXISTS sp_create_index_if_missing;
