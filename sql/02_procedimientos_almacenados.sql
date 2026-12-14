-- =============================================================================
-- 02_procedimientos_almacenados.sql
-- Procedimientos almacenados — TicketFlow / soporte_db
-- Rama: mejora-bd-optimizacion-triggers-procedimientos
-- Motor objetivo: MySQL 8.0 (compatibilidad 8.0.39)
-- =============================================================================
-- REGLA DE TRANSACCIÓN CRÍTICA:
--   sp_cerrar_ticket NO ejecuta START TRANSACTION, COMMIT ni ROLLBACK.
--   La transacción debe ser iniciada y confirmada/revertida por el llamador
--   (por ejemplo, la sesión SQLAlchemy del backend) para garantizar atomicidad
--   entre el bloqueo FOR UPDATE, la actualización del ticket y la inserción
--   en ticket_historial.
-- =============================================================================

DELIMITER $$

-- -----------------------------------------------------------------------------
-- 1. sp_resumen_tickets
--    Devuelve conteos agregados de tickets agrupados por estado y prioridad,
--    permitiendo filtros opcionales (NULL = sin filtro).
--    Usa SQL preparado parametrizado para incluir únicamente los predicados
--    activos y favorecer el uso de índices en MySQL 8.
-- -----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_resumen_tickets$$
CREATE PROCEDURE sp_resumen_tickets(
    IN p_fecha_inicio DATETIME,
    IN p_fecha_fin    DATETIME,
    IN p_usuario_id   INT,
    IN p_estado       VARCHAR(20),
    IN p_prioridad    VARCHAR(20)
)
BEGIN
    DECLARE v_where TEXT DEFAULT ' WHERE 1 = 1';
    DECLARE v_argc  INT  DEFAULT 0;

    -- Reiniciar variables posicionales para evitar mezclar filtros entre ejecuciones consecutivas
    SET @sp_res_p1 = NULL;
    SET @sp_res_p2 = NULL;
    SET @sp_res_p3 = NULL;
    SET @sp_res_p4 = NULL;
    SET @sp_res_p5 = NULL;

    IF p_estado IS NOT NULL AND TRIM(p_estado) <> '' THEN
        IF p_estado NOT IN ('pendiente', 'proceso', 'resuelto') THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Estado invalido';
        END IF;
        SET v_argc = v_argc + 1;
        CASE v_argc
            WHEN 1 THEN SET @sp_res_p1 = p_estado;
            WHEN 2 THEN SET @sp_res_p2 = p_estado;
            WHEN 3 THEN SET @sp_res_p3 = p_estado;
            WHEN 4 THEN SET @sp_res_p4 = p_estado;
            WHEN 5 THEN SET @sp_res_p5 = p_estado;
        END CASE;
        SET v_where = CONCAT(v_where, ' AND t.estado = ?');
    END IF;

    IF p_prioridad IS NOT NULL AND TRIM(p_prioridad) <> '' THEN
        IF p_prioridad NOT IN ('baja', 'media', 'alta', 'critica') THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Prioridad invalida';
        END IF;
        SET v_argc = v_argc + 1;
        CASE v_argc
            WHEN 1 THEN SET @sp_res_p1 = p_prioridad;
            WHEN 2 THEN SET @sp_res_p2 = p_prioridad;
            WHEN 3 THEN SET @sp_res_p3 = p_prioridad;
            WHEN 4 THEN SET @sp_res_p4 = p_prioridad;
            WHEN 5 THEN SET @sp_res_p5 = p_prioridad;
        END CASE;
        SET v_where = CONCAT(v_where, ' AND t.prioridad = ?');
    END IF;

    IF p_fecha_inicio IS NOT NULL THEN
        SET v_argc = v_argc + 1;
        CASE v_argc
            WHEN 1 THEN SET @sp_res_p1 = p_fecha_inicio;
            WHEN 2 THEN SET @sp_res_p2 = p_fecha_inicio;
            WHEN 3 THEN SET @sp_res_p3 = p_fecha_inicio;
            WHEN 4 THEN SET @sp_res_p4 = p_fecha_inicio;
            WHEN 5 THEN SET @sp_res_p5 = p_fecha_inicio;
        END CASE;
        SET v_where = CONCAT(v_where, ' AND t.creado_en >= ?');
    END IF;

    IF p_fecha_fin IS NOT NULL THEN
        SET v_argc = v_argc + 1;
        CASE v_argc
            WHEN 1 THEN SET @sp_res_p1 = p_fecha_fin;
            WHEN 2 THEN SET @sp_res_p2 = p_fecha_fin;
            WHEN 3 THEN SET @sp_res_p3 = p_fecha_fin;
            WHEN 4 THEN SET @sp_res_p4 = p_fecha_fin;
            WHEN 5 THEN SET @sp_res_p5 = p_fecha_fin;
        END CASE;
        SET v_where = CONCAT(v_where, ' AND t.creado_en <= ?');
    END IF;

    IF p_usuario_id IS NOT NULL THEN
        SET v_argc = v_argc + 1;
        CASE v_argc
            WHEN 1 THEN SET @sp_res_p1 = p_usuario_id;
            WHEN 2 THEN SET @sp_res_p2 = p_usuario_id;
            WHEN 3 THEN SET @sp_res_p3 = p_usuario_id;
            WHEN 4 THEN SET @sp_res_p4 = p_usuario_id;
            WHEN 5 THEN SET @sp_res_p5 = p_usuario_id;
        END CASE;
        SET v_where = CONCAT(v_where, ' AND t.usuario_id = ?');
    END IF;

    SET @sp_res_sql = CONCAT(
        'SELECT t.estado, t.prioridad, COUNT(*) AS total ',
        'FROM ticket t',
        v_where,
        ' GROUP BY t.estado, t.prioridad ',
        'ORDER BY FIELD(t.estado, ''pendiente'', ''proceso'', ''resuelto''), ',
        'FIELD(t.prioridad, ''critica'', ''alta'', ''media'', ''baja'')'
    );

    PREPARE stmt_resumen FROM @sp_res_sql;
    CASE v_argc
        WHEN 0 THEN EXECUTE stmt_resumen;
        WHEN 1 THEN EXECUTE stmt_resumen USING @sp_res_p1;
        WHEN 2 THEN EXECUTE stmt_resumen USING @sp_res_p1, @sp_res_p2;
        WHEN 3 THEN EXECUTE stmt_resumen USING @sp_res_p1, @sp_res_p2, @sp_res_p3;
        WHEN 4 THEN EXECUTE stmt_resumen USING @sp_res_p1, @sp_res_p2, @sp_res_p3, @sp_res_p4;
        WHEN 5 THEN EXECUTE stmt_resumen USING @sp_res_p1, @sp_res_p2, @sp_res_p3, @sp_res_p4, @sp_res_p5;
    END CASE;
    DEALLOCATE PREPARE stmt_resumen;

    -- Limpiar variables de sesión después de ejecutar
    SET @sp_res_p1 = NULL;
    SET @sp_res_p2 = NULL;
    SET @sp_res_p3 = NULL;
    SET @sp_res_p4 = NULL;
    SET @sp_res_p5 = NULL;
    SET @sp_res_sql = NULL;
END$$

-- -----------------------------------------------------------------------------
-- 2. sp_obtener_historial_ticket
--    Devuelve el historial auditable de un ticket con la misma semántica y
--    columnas que TicketService.list_history_for_user() + TicketHistorial.to_dict().
--    La autorización (admin o propietario) permanece en el backend.
-- -----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_obtener_historial_ticket$$
CREATE PROCEDURE sp_obtener_historial_ticket(
    IN p_ticket_id INT
)
BEGIN
    IF p_ticket_id IS NULL OR p_ticket_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'ID de ticket invalido';
    END IF;

    SELECT
        h.id,
        h.ticket_id,
        h.usuario_id,
        u.nombre AS usuario,
        h.accion,
        h.campo,
        h.valor_anterior,
        h.valor_nuevo,
        h.detalle,
        h.creado_en
    FROM ticket_historial h
    LEFT JOIN usuario u ON u.id = h.usuario_id
    WHERE h.ticket_id = p_ticket_id
    ORDER BY h.id DESC;
END$$

-- -----------------------------------------------------------------------------
-- 3. sp_cerrar_ticket
--    Cierre controlado de un ticket respetando las reglas de negocio del backend.
--    IMPORTANTE:
--      - NO ejecuta START TRANSACTION, COMMIT ni ROLLBACK.
--      - El llamador debe mantener una transacción abierta para que el bloqueo
--        SELECT ... FOR UPDATE permanezca activo hasta confirmar ticket_historial.
--      - NO inserta en ticket_historial para evitar duplicados con TicketService.
-- -----------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_cerrar_ticket$$
CREATE PROCEDURE sp_cerrar_ticket(
    IN  p_ticket_id       INT,
    IN  p_cerrado_por_id  INT,
    IN  p_solucion_cierre TEXT,
    OUT p_cerrado_en      DATETIME
)
BEGIN
    DECLARE v_estado_actual  VARCHAR(20);
    DECLARE v_ticket_existe  INT DEFAULT 0;
    DECLARE v_usuario_rol    VARCHAR(20);
    DECLARE v_usuario_activo BOOLEAN;
    DECLARE v_usuario_existe INT DEFAULT 0;
    DECLARE v_solucion       TEXT;

    -- Validar solución antes de bloquear filas
    SET v_solucion = TRIM(p_solucion_cierre);
    IF v_solucion IS NULL OR v_solucion = '' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Debes escribir como termino el caso y que solucion se dio';
    END IF;

    IF CHAR_LENGTH(v_solucion) > 2000 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'solucion_cierre no puede superar 2000 caracteres';
    END IF;

    -- Validar usuario que cierra (activo y rol admin)
    SELECT COUNT(*), MAX(rol), MAX(activo)
      INTO v_usuario_existe, v_usuario_rol, v_usuario_activo
      FROM usuario
     WHERE id = p_cerrado_por_id;

    IF v_usuario_existe = 0 OR v_usuario_activo = FALSE THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Usuario invalido o inactivo';
    END IF;

    IF v_usuario_rol <> 'admin' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'No tienes permisos para cambiar el estado';
    END IF;

    -- Bloqueo pesimista: se mantiene activo durante toda la transacción del backend
    SELECT COUNT(*), MAX(estado)
      INTO v_ticket_existe, v_estado_actual
      FROM ticket
     WHERE id = p_ticket_id
     FOR UPDATE;

    IF v_ticket_existe = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Ticket no encontrado';
    END IF;

    IF v_estado_actual = 'resuelto' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'El ticket ya esta resuelto y no puede modificarse';
    END IF;

    -- Usar UTC_TIMESTAMP() para coincidir con datetime.utcnow() del backend
    SET p_cerrado_en = UTC_TIMESTAMP();

    UPDATE ticket
       SET estado          = 'resuelto',
           cerrado_en      = p_cerrado_en,
           cerrado_por_id  = p_cerrado_por_id,
           solucion_cierre = v_solucion
     WHERE id = p_ticket_id;
END$$

DELIMITER ;

-- =============================================================================
-- NOTA: En MySQL, EXECUTE ... USING dentro de un procedimiento almacenado
-- requiere verificar en el entorno MySQL 8.0.39 la compatibilidad del EXECUTE
-- preparado anidado en sp_resumen_tickets. Si su servidor restringe PREPARE
-- dentro de SP en modo estricto, use la variante con bifurcación de consultas
-- estáticas incluida en el documento de pruebas.
-- =============================================================================
