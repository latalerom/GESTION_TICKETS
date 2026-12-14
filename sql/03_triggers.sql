-- =============================================================================
-- 03_triggers.sql
-- Triggers de inmutabilidad para tickets resueltos — TicketFlow / soporte_db
-- Rama: mejora-bd-optimizacion-triggers-procedimientos
-- Motor objetivo: MySQL 8.0 (compatibilidad 8.0.39)
-- =============================================================================
-- DECISIÓN DE ARQUITECTURA:
--   - La auditoría en ticket_historial permanece en el backend (TicketService)
--     para evitar registros duplicados y conservar contexto de sesión y JSON.
--   - Estos triggers protegen la inmutabilidad de los tickets resueltos incluso
--     ante sentencias SQL directas ejecutadas fuera de la aplicación Flask.
--   - Todas las comparaciones de columnas usan el operador null-safe (<=>).
--   - COMPATIBILIDAD CON BACKFILL: se permiten actualizaciones no-op y el
--     llenado inicial de metadatos de cierre que estén vacíos (NULL o solo
--     espacios en solucion_cierre), evitando bloquear SchemaService.backfill_legacy_data().
--   - NO se permite sobrescribir metadatos de cierre ya poblados ni modificar
--     ningún campo de negocio de un ticket resuelto.
-- =============================================================================

DELIMITER $$

DROP TRIGGER IF EXISTS trg_ticket_before_update_inmutable$$
CREATE TRIGGER trg_ticket_before_update_inmutable
BEFORE UPDATE ON ticket
FOR EACH ROW
BEGIN
    DECLARE v_bloquea_negocio BOOLEAN DEFAULT FALSE;
    DECLARE v_bloquea_cierre  BOOLEAN DEFAULT FALSE;

    IF OLD.estado = 'resuelto' THEN
        -- 1. Ningún campo de negocio ni de estado puede cambiar (comparación null-safe <=>)
        IF NOT (NEW.titulo         <=> OLD.titulo)
        OR NOT (NEW.descripcion    <=> OLD.descripcion)
        OR NOT (NEW.tipo_ticket    <=> OLD.tipo_ticket)
        OR NOT (NEW.observacion    <=> OLD.observacion)
        OR NOT (NEW.reportado_por  <=> OLD.reportado_por)
        OR NOT (NEW.area           <=> OLD.area)
        OR NOT (NEW.departamento   <=> OLD.departamento)
        OR NOT (NEW.prioridad      <=> OLD.prioridad)
        OR NOT (NEW.estado         <=> OLD.estado)
        OR NOT (NEW.usuario_id     <=> OLD.usuario_id)
        OR NOT (NEW.asignado_a_id  <=> OLD.asignado_a_id) THEN
            SET v_bloquea_negocio = TRUE;
        END IF;

        -- 2. Metadatos de cierre: solo se permite llenar si estaban vacíos
        IF NOT (NEW.cerrado_en <=> OLD.cerrado_en)
           AND OLD.cerrado_en IS NOT NULL THEN
            SET v_bloquea_cierre = TRUE;
        END IF;

        IF NOT (NEW.cerrado_por_id <=> OLD.cerrado_por_id)
           AND OLD.cerrado_por_id IS NOT NULL THEN
            SET v_bloquea_cierre = TRUE;
        END IF;

        IF NOT (NEW.solucion_cierre <=> OLD.solucion_cierre)
           AND OLD.solucion_cierre IS NOT NULL
           AND TRIM(OLD.solucion_cierre) <> '' THEN
            SET v_bloquea_cierre = TRUE;
        END IF;

        IF v_bloquea_negocio OR v_bloquea_cierre THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'El ticket ya esta resuelto y no puede modificarse';
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_ticket_before_delete_inmutable$$
CREATE TRIGGER trg_ticket_before_delete_inmutable
BEFORE DELETE ON ticket
FOR EACH ROW
BEGIN
    IF OLD.estado = 'resuelto' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'El ticket ya esta resuelto y no puede eliminarse';
    END IF;
END$$

DELIMITER ;
