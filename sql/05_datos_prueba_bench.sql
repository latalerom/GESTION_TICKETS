-- =============================================================================
-- 05_datos_prueba_bench.sql
-- Generador de datos sintéticos para benchmark aislado (soporte_db_bench)
-- Motor objetivo: MySQL 8.0.39
-- =============================================================================
-- ADVERTENCIA:
--   NO ejecutar en bases de datos reales ni de producción.
--   Úselo únicamente dentro del contenedor temporal aislado soporte_db_bench.
--   No contiene contraseñas reales: usa un marcador de hash sintético no válido
--   para login real.
-- =============================================================================

DELIMITER $$

DROP PROCEDURE IF EXISTS sp_generar_datos_bench$$
CREATE PROCEDURE sp_generar_datos_bench(
    IN p_num_tickets INT,
    IN p_num_invitaciones INT
)
BEGIN
    DECLARE i INT DEFAULT 1;
    DECLARE v_cliente_id INT;
    DECLARE v_admin_id INT;
    DECLARE v_estado VARCHAR(20);
    DECLARE v_prioridad VARCHAR(20);
    DECLARE v_creado DATETIME;
    DECLARE v_ticket_id INT;

    -- Asegurar al menos un admin y un cliente sintéticos
    INSERT IGNORE INTO usuario (nombre, email, password, rol, activo)
    VALUES
      ('Admin Bench', 'admin.bench@example.test', 'HASH_NO_VALIDO_SOLO_BENCH', 'admin', true),
      ('Cliente Bench', 'cliente.bench@example.test', 'HASH_NO_VALIDO_SOLO_BENCH', 'cliente', true);

    SELECT id INTO v_admin_id FROM usuario WHERE email = 'admin.bench@example.test' LIMIT 1;
    SELECT id INTO v_cliente_id FROM usuario WHERE email = 'cliente.bench@example.test' LIMIT 1;

    -- Insertar tickets sintéticos
    WHILE i <= p_num_tickets DO
        SET v_estado = ELT(1 + (i MOD 3), 'pendiente', 'proceso', 'resuelto');
        SET v_prioridad = ELT(1 + (i MOD 4), 'baja', 'media', 'alta', 'critica');
        SET v_creado = DATE_SUB(UTC_TIMESTAMP(), INTERVAL (i MOD 365) DAY);

        INSERT INTO ticket (
            titulo, descripcion, tipo_ticket, area, departamento,
            prioridad, usuario_id, asignado_a_id, estado,
            solucion_cierre, cerrado_por_id, creado_en, actualizado_en, cerrado_en
        ) VALUES (
            CONCAT('Ticket sintético #', i),
            CONCAT('Descripcion generada para benchmark #', i),
            'Acceso a sistemas',
            ELT(1 + (i MOD 4), 'Nomina', 'Contabilidad', 'Talento humano', 'Bodega'),
            'Oficina',
            v_prioridad,
            v_cliente_id,
            IF(i MOD 2 = 0, v_admin_id, NULL),
            v_estado,
            IF(v_estado = 'resuelto', 'Solucion sintetica de cierre', NULL),
            IF(v_estado = 'resuelto', v_admin_id, NULL),
            v_creado,
            v_creado,
            IF(v_estado = 'resuelto', DATE_ADD(v_creado, INTERVAL 2 HOUR), NULL)
        );

        SET v_ticket_id = LAST_INSERT_ID();

        INSERT INTO ticket_historial (ticket_id, usuario_id, accion, campo, valor_anterior, valor_nuevo, creado_en)
        VALUES
          (v_ticket_id, v_cliente_id, 'creado', NULL, NULL, NULL, v_creado),
          (v_ticket_id, v_admin_id, 'actualizado', 'prioridad', 'media', v_prioridad, DATE_ADD(v_creado, INTERVAL 30 MINUTE));

        SET i = i + 1;
    END WHILE;

    -- Insertar invitaciones sintéticas
    SET i = 1;
    WHILE i <= p_num_invitaciones DO
        SET v_creado = DATE_SUB(UTC_TIMESTAMP(), INTERVAL (i MOD 60) DAY);
        INSERT INTO invitacion_usuario (email, rol, token, usada, invitado_por_id, creada_en, expira_en, usada_en)
        VALUES (
            CONCAT('invitado', LPAD(i, 4, '0'), '@example.test'),
            IF(i MOD 5 = 0, 'admin', 'cliente'),
            CONCAT('bench_token_', LPAD(i, 6, '0')),
            (i MOD 2 = 0),
            v_admin_id,
            v_creado,
            DATE_ADD(v_creado, INTERVAL 24 HOUR),
            IF(i MOD 2 = 0, DATE_ADD(v_creado, INTERVAL 1 HOUR), NULL)
        );
        SET i = i + 1;
    END WHILE;

    ANALYZE TABLE usuario, ticket, ticket_historial, invitacion_usuario;
END$$

DELIMITER ;

-- Ejemplo de uso en soporte_db_bench:
-- CALL sp_generar_datos_bench(10000, 1000);
-- DROP PROCEDURE IF EXISTS sp_generar_datos_bench;
