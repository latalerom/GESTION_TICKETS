/* ============================================================
   PROYECTO: GESTIÓN DE TICKETS (TicketFlow)
   MOTOR: MySQL 8.4.13 (InnoDB, utf8mb4 / utf8mb4_unicode_ci)
   BASE DE DATOS: soporte_db
   INTEGRANTES:
     - LUIS ALBERTO TALERO MARTÍNEZ
     - MELIZA CRUZ MONTIEL
     - DIEGO ALEXANDER SARRIA COLLAZOS
     - SAMUEL ANDRES LOPEZ ANAYA
     - ELTHON ADOLFO SALAS RAMOS
   DESCRIPCIÓN:
     Script maestro consolidado para entrega académica de Bases de Datos II.
     Consolida el esquema real del repositorio (datyabase.sql, backend/models.py
     y migraciones 001–005) en las 17 secciones exigidas.
     NOTA SOBRE MIGRACIONES (001–005):
       En ejecución normal con Docker/Flask, MigrationService ejecuta en orden:
         001_optimizar_indices         -> sql/01_optimizar_indices.sql
         002_procedimientos_almacenados -> sql/02_procedimientos_almacenados.sql
         003_triggers_inmutabilidad    -> sql/03_triggers.sql
         004_vistas_consulta           -> sql/06_vistas.sql
         005_recuperacion_contrasena   -> sql/07_recuperacion_contrasena.sql
       Este script maestro integra el estado final de todas ellas sin
       duplicar restricciones ni provocar conflictos en una base limpia.
   ============================================================ */


/* ============================================================
   01. CREACIÓN DE LA BASE DE DATOS
   ============================================================ */

CREATE DATABASE IF NOT EXISTS soporte_db
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE soporte_db;

SET NAMES utf8mb4;


/* ============================================================
   02. CREACIÓN DE ESTRUCTURAS
   Se crean las 6 tablas reales del esquema soporte_db:
     1) usuario
     2) ticket
     3) ticket_historial
     4) invitacion_usuario
     5) password_reset_token (migración 005)
     6) schema_migrations (control técnico de migraciones 001–005)
   Las claves únicas, foráneas y restricciones CHECK se añaden en la
   sección 03, y los índices secundarios definitivos en la sección 13.
   ============================================================ */

CREATE TABLE IF NOT EXISTS usuario (
  id INT NOT NULL AUTO_INCREMENT,
  nombre VARCHAR(100) NULL,
  email VARCHAR(254) NOT NULL,
  password VARCHAR(255) NOT NULL,
  rol ENUM('admin', 'cliente') NOT NULL DEFAULT 'cliente',
  activo BOOLEAN NOT NULL DEFAULT TRUE,
  telefono VARCHAR(30) NULL,
  cargo VARCHAR(100) NULL,
  bio TEXT NULL,
  foto_perfil LONGTEXT NULL,
  creado_en DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  actualizado_en DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS ticket (
  id INT NOT NULL AUTO_INCREMENT,
  titulo VARCHAR(200) NOT NULL,
  descripcion TEXT NOT NULL,
  tipo_ticket VARCHAR(100) NOT NULL DEFAULT 'General',
  observacion TEXT NULL,
  reportado_por VARCHAR(100) NULL,
  area VARCHAR(100) NOT NULL DEFAULT 'Sin area',
  departamento VARCHAR(100) NOT NULL DEFAULT 'Sin departamento',
  prioridad ENUM('baja', 'media', 'alta', 'critica') NOT NULL DEFAULT 'media',
  usuario_id INT NOT NULL,
  asignado_a_id INT NULL,
  estado ENUM('pendiente', 'proceso', 'resuelto') NOT NULL DEFAULT 'pendiente',
  solucion_cierre TEXT NULL,
  cerrado_por_id INT NULL,
  creado_en DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  actualizado_en DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  cerrado_en DATETIME NULL,
  PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS ticket_historial (
  id INT NOT NULL AUTO_INCREMENT,
  ticket_id INT NULL,
  usuario_id INT NULL,
  accion ENUM('creado', 'actualizado', 'eliminado') NOT NULL,
  campo VARCHAR(100) NULL,
  valor_anterior TEXT NULL,
  valor_nuevo TEXT NULL,
  detalle JSON NULL,
  creado_en DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS invitacion_usuario (
  id INT NOT NULL AUTO_INCREMENT,
  email VARCHAR(254) NOT NULL,
  rol ENUM('admin', 'cliente') NOT NULL DEFAULT 'cliente',
  token VARCHAR(128) NOT NULL,
  usada BOOLEAN NOT NULL DEFAULT FALSE,
  invitado_por_id INT NULL,
  creada_en DATETIME NOT NULL,
  expira_en DATETIME NOT NULL,
  usada_en DATETIME NULL,
  creada_ip VARCHAR(45) NULL,
  PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS password_reset_token (
  id INT NOT NULL AUTO_INCREMENT,
  usuario_id INT NOT NULL,
  token_hash CHAR(64) NOT NULL,
  usado BOOLEAN NOT NULL DEFAULT FALSE,
  creada_en DATETIME NOT NULL,
  expira_en DATETIME NOT NULL,
  usada_en DATETIME NULL,
  solicitada_ip VARCHAR(45) NULL,
  PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS schema_migrations (
  version VARCHAR(100) NOT NULL,
  filename VARCHAR(255) NOT NULL,
  checksum CHAR(64) NOT NULL,
  status ENUM('running', 'applied', 'failed') NOT NULL DEFAULT 'applied',
  error_message TEXT NULL,
  applied_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (version)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;


/* ============================================================
   03. INTEGRIDAD DE LOS DATOS
   Claves únicas (UK), claves foráneas (FK) y restricciones CHECK.
   ============================================================ */

-- Tabla usuario: unicidad de correo y validación de campos
ALTER TABLE usuario
  ADD CONSTRAINT uq_usuario_email UNIQUE (email),
  ADD CONSTRAINT chk_usuario_email_not_empty CHECK (TRIM(email) <> ''),
  ADD CONSTRAINT chk_usuario_nombre_not_empty CHECK (nombre IS NULL OR TRIM(nombre) <> ''),
  ADD CONSTRAINT chk_usuario_telefono_not_empty CHECK (telefono IS NULL OR TRIM(telefono) <> ''),
  ADD CONSTRAINT chk_usuario_cargo_not_empty CHECK (cargo IS NULL OR TRIM(cargo) <> ''),
  ADD CONSTRAINT chk_usuario_rol CHECK (rol IN ('admin', 'cliente'));

-- Tabla ticket: integridad referencial y reglas de cierre obligatorio
ALTER TABLE ticket
  ADD CONSTRAINT fk_ticket_usuario
    FOREIGN KEY (usuario_id) REFERENCES usuario (id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  ADD CONSTRAINT fk_ticket_asignado_a
    FOREIGN KEY (asignado_a_id) REFERENCES usuario (id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  ADD CONSTRAINT fk_ticket_cerrado_por
    FOREIGN KEY (cerrado_por_id) REFERENCES usuario (id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  ADD CONSTRAINT chk_ticket_titulo_not_empty CHECK (TRIM(titulo) <> ''),
  ADD CONSTRAINT chk_ticket_descripcion_not_empty CHECK (TRIM(descripcion) <> ''),
  ADD CONSTRAINT chk_ticket_tipo_not_empty CHECK (TRIM(tipo_ticket) <> ''),
  ADD CONSTRAINT chk_ticket_area_not_empty CHECK (TRIM(area) <> ''),
  ADD CONSTRAINT chk_ticket_departamento_not_empty CHECK (TRIM(departamento) <> ''),
  ADD CONSTRAINT chk_ticket_estado CHECK (estado IN ('pendiente', 'proceso', 'resuelto')),
  ADD CONSTRAINT chk_ticket_prioridad CHECK (prioridad IN ('baja', 'media', 'alta', 'critica')),
  ADD CONSTRAINT chk_ticket_resuelto_con_cierre CHECK (
    estado <> 'resuelto'
    OR (
      cerrado_en IS NOT NULL
      AND solucion_cierre IS NOT NULL
      AND TRIM(solucion_cierre) <> ''
    )
  );

-- Tabla ticket_historial: SET NULL para conservar la traza tras eliminaciones
ALTER TABLE ticket_historial
  ADD CONSTRAINT fk_ticket_historial_ticket
    FOREIGN KEY (ticket_id) REFERENCES ticket (id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  ADD CONSTRAINT fk_ticket_historial_usuario
    FOREIGN KEY (usuario_id) REFERENCES usuario (id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  ADD CONSTRAINT chk_ticket_historial_accion CHECK (accion IN ('creado', 'actualizado', 'eliminado')),
  ADD CONSTRAINT chk_ticket_historial_campo_not_empty CHECK (campo IS NULL OR TRIM(campo) <> '');

-- Tabla invitacion_usuario: token único, vigencia y uso
ALTER TABLE invitacion_usuario
  ADD CONSTRAINT uq_invitacion_usuario_token UNIQUE (token),
  ADD CONSTRAINT fk_invitacion_usuario_invitado_por
    FOREIGN KEY (invitado_por_id) REFERENCES usuario (id)
    ON UPDATE CASCADE ON DELETE SET NULL,
  ADD CONSTRAINT chk_invitacion_usuario_email_not_empty CHECK (TRIM(email) <> ''),
  ADD CONSTRAINT chk_invitacion_usuario_rol CHECK (rol IN ('admin', 'cliente')),
  ADD CONSTRAINT chk_invitacion_usuario_expira_despues_creada CHECK (expira_en > creada_en),
  ADD CONSTRAINT chk_invitacion_usuario_usada_con_fecha CHECK (usada = FALSE OR usada_en IS NOT NULL);

-- Tabla password_reset_token (migración 005): hash SHA-256 único, CASCADE y vigencia
ALTER TABLE password_reset_token
  ADD CONSTRAINT uq_password_reset_token_hash UNIQUE (token_hash),
  ADD CONSTRAINT fk_password_reset_token_usuario
    FOREIGN KEY (usuario_id) REFERENCES usuario (id)
    ON UPDATE CASCADE ON DELETE CASCADE,
  ADD CONSTRAINT chk_password_reset_token_expira_despues_creada CHECK (expira_en > creada_en),
  ADD CONSTRAINT chk_password_reset_token_usado_con_fecha CHECK (usado = FALSE OR usada_en IS NOT NULL);


/* ============================================================
   04. INSERCIÓN DE DATOS
   Datos de prueba controlados y sintéticos (sin contraseñas ni
   tokens reales de producción).
   ============================================================ */

INSERT INTO usuario (id, nombre, email, password, rol, activo, telefono, cargo)
VALUES
  (1, 'Admin Demo', 'admin.demo@ticketflow.local', 'HASH_DEMO_NO_PRODUCTIVO_ADMIN', 'admin', TRUE, '3000000001', 'Coordinador TI'),
  (2, 'Soporte Nivel 2', 'soporte2.demo@ticketflow.local', 'HASH_DEMO_NO_PRODUCTIVO_ADMIN2', 'admin', TRUE, '3000000002', 'Especialista Soporte'),
  (3, 'Cliente Demo', 'cliente.demo@ticketflow.local', 'HASH_DEMO_NO_PRODUCTIVO_CLIENTE', 'cliente', TRUE, '3000000003', 'Analista Contable');

INSERT INTO ticket (
  id, titulo, descripcion, tipo_ticket, observacion, reportado_por,
  area, departamento, prioridad, usuario_id, asignado_a_id, estado,
  solucion_cierre, cerrado_por_id, creado_en, actualizado_en, cerrado_en
) VALUES
  (
    1, 'Fallo de acceso a módulo contable',
    'El usuario no logra autenticarse en el portal interno de conciliación.',
    'Acceso a sistemas', 'Validar permisos de red interna.', 'Cliente Demo',
    'Contabilidad', 'Oficina', 'alta', 3, 1, 'proceso',
    NULL, NULL, '2026-12-10 09:00:00', '2026-12-10 10:15:00', NULL
  ),
  (
    2, 'Revisión de horas extras quincena',
    'Diferencia en reporte de horas extras del periodo actual.',
    'Novedad de nomina', NULL, 'Cliente Demo',
    'Nomina', 'Oficina', 'critica', 3, NULL, 'pendiente',
    NULL, NULL, '2026-12-11 11:30:00', '2026-12-11 11:30:00', NULL
  ),
  (
    3, 'Lector de código de barras intermitente',
    'El lector USB de la estación 3 se desconecta al escanear.',
    'Equipo o herramienta de trabajo', 'Revisar puerto o reemplazar cable.', 'Cliente Demo',
    'Bodega', 'Bodega', 'media', 3, 2, 'pendiente',
    NULL, NULL, '2026-12-12 08:45:00', '2026-12-12 09:00:00', NULL
  ),
  (
    4, 'Certificado laboral con funciones',
    'Solicitud de certificado laboral para trámite bancario.',
    'Solicitud de documento', NULL, 'Cliente Demo',
    'Talento humano', 'Oficina', 'baja', 3, 1, 'resuelto',
    'Certificado emitido y enviado al correo corporativo.', 1,
    '2026-12-09 14:00:00', '2026-12-09 16:20:00', '2026-12-09 16:20:00'
  );

INSERT INTO ticket_historial (ticket_id, usuario_id, accion, campo, valor_anterior, valor_nuevo, detalle, creado_en)
VALUES
  (1, 3, 'creado', NULL, NULL, NULL, JSON_OBJECT('titulo', 'Fallo de acceso a módulo contable', 'estado', 'pendiente'), '2026-12-10 09:00:00'),
  (1, 1, 'actualizado', 'asignado_a_id', NULL, '1', JSON_OBJECT('responsable', 'Admin Demo'), '2026-12-10 10:15:00'),
  (4, 3, 'creado', NULL, NULL, NULL, JSON_OBJECT('titulo', 'Certificado laboral con funciones', 'estado', 'pendiente'), '2026-12-09 14:00:00'),
  (4, 1, 'actualizado', 'estado', 'proceso', 'resuelto', JSON_OBJECT('solucion_cierre', 'Certificado emitido y enviado al correo corporativo.'), '2026-12-09 16:20:00');

INSERT INTO invitacion_usuario (email, rol, token, usada, invitado_por_id, creada_en, expira_en, usada_en, creada_ip)
VALUES
  ('nuevo.cliente@ticketflow.local', 'cliente', 'token_invitacion_demo_vigente_001', FALSE, 1, '2026-12-14 08:00:00', '2026-12-15 08:00:00', NULL, '127.0.0.1'),
  ('cliente.demo@ticketflow.local', 'cliente', 'token_invitacion_demo_usado_002', TRUE, 1, '2026-12-08 08:00:00', '2026-12-09 08:00:00', '2026-12-08 09:10:00', '127.0.0.1');

INSERT INTO password_reset_token (usuario_id, token_hash, usado, creada_en, expira_en, usada_en, solicitada_ip)
VALUES
  (3, SHA2('token_demo_no_productivo_001', 256), FALSE, '2026-12-14 10:00:00', '2026-12-14 10:30:00', NULL, '127.0.0.1');

INSERT INTO schema_migrations (version, filename, checksum, status, error_message)
VALUES
  ('001_optimizar_indices', '01_optimizar_indices.sql', SHA2('01_optimizar_indices.sql', 256), 'applied', NULL),
  ('002_procedimientos_almacenados', '02_procedimientos_almacenados.sql', SHA2('02_procedimientos_almacenados.sql', 256), 'applied', NULL),
  ('003_triggers_inmutabilidad', '03_triggers.sql', SHA2('03_triggers.sql', 256), 'applied', NULL),
  ('004_vistas_consulta', '06_vistas.sql', SHA2('06_vistas.sql', 256), 'applied', NULL),
  ('005_recuperacion_contrasena', '07_recuperacion_contrasena.sql', SHA2('07_recuperacion_contrasena.sql', 256), 'applied', NULL);


/* ============================================================
   05. OPERACIONES CRUD
   Se ejecutan sobre un registro temporal dedicado (@crud_ticket_id)
   para no alterar ni comprometer los datos base de otras secciones.
   ============================================================ */

-- CREATE (INSERT): crear ticket temporal para prueba CRUD
INSERT INTO ticket (
  titulo, descripcion, tipo_ticket, area, departamento,
  prioridad, usuario_id, estado
) VALUES (
  'Ticket temporal prueba CRUD',
  'Registro controlado para demostrar INSERT, SELECT, UPDATE y DELETE.',
  'Solicitud administrativa', 'Contabilidad', 'Oficina',
  'media', 3, 'pendiente'
);
SET @crud_ticket_id = LAST_INSERT_ID();

-- READ (SELECT): verificar el ticket temporal recién creado
SELECT id, titulo, area, prioridad, estado, asignado_a_id
FROM ticket
WHERE id = @crud_ticket_id;

-- UPDATE: asignar responsable y pasar a proceso
UPDATE ticket
SET asignado_a_id = 1, estado = 'proceso', prioridad = 'alta'
WHERE id = @crud_ticket_id AND estado <> 'resuelto';

-- DELETE: eliminar únicamente el ticket temporal creado en esta sección
DELETE FROM ticket
WHERE id = @crud_ticket_id AND estado <> 'resuelto';


/* ============================================================
   06. CONSULTAS BÁSICAS
   Filtros, condiciones y ordenamientos sobre tablas reales.
   ============================================================ */

-- 6.1 Tickets abiertos (pendiente o en proceso) ordenados por id descendente
SELECT id, titulo, area, prioridad, estado, creado_en
FROM ticket
WHERE estado IN ('pendiente', 'proceso')
ORDER BY id DESC;

-- 6.2 Usuarios administradores activos
SELECT id, nombre, email, cargo
FROM usuario
WHERE rol = 'admin' AND activo = TRUE
ORDER BY nombre ASC;

-- 6.3 Invitaciones pendientes de uso
SELECT id, email, rol, creada_en, expira_en
FROM invitacion_usuario
WHERE usada = FALSE
ORDER BY expira_en ASC;


/* ============================================================
   07. CONSULTAS AVANZADAS
   JOINs, subconsultas, agrupaciones y funciones de agregación.
   ============================================================ */

-- 7.1 Listado enriquecido de tickets con creador y responsable (LEFT JOIN)
SELECT
  t.id,
  t.titulo,
  t.estado,
  t.prioridad,
  u_creador.nombre AS creador,
  COALESCE(u_resp.nombre, 'Sin asignar') AS responsable
FROM ticket t
INNER JOIN usuario u_creador ON u_creador.id = t.usuario_id
LEFT JOIN usuario u_resp ON u_resp.id = t.asignado_a_id
ORDER BY t.id DESC;

-- 7.2 Agregación por área y estado con conteo y fechas extremas
SELECT
  area,
  estado,
  COUNT(*) AS total_tickets,
  MIN(creado_en) AS primer_registro,
  MAX(actualizado_en) AS ultima_actualizacion
FROM ticket
GROUP BY area, estado
ORDER BY total_tickets DESC, area ASC;

-- 7.3 Tiempo de atención (horas) en tickets resueltos
SELECT
  id,
  titulo,
  TIMESTAMPDIFF(HOUR, creado_en, cerrado_en) AS horas_hasta_cierre
FROM ticket
WHERE estado = 'resuelto' AND cerrado_en IS NOT NULL;

-- 7.4 Subconsulta: administradores y cantidad de tickets asignados
SELECT
  u.id,
  u.nombre,
  (
    SELECT COUNT(*)
    FROM ticket t
    WHERE t.asignado_a_id = u.id
  ) AS tickets_asignados
FROM usuario u
WHERE u.rol = 'admin' AND u.activo = TRUE;


/* ============================================================
   08. VISTAS
   Migración 004 (sql/06_vistas.sql). Usan SQL SECURITY INVOKER y
   no exponen usuario.password, usuario.email ni usuario.foto_perfil.
   ============================================================ */

CREATE OR REPLACE
  SQL SECURITY INVOKER
VIEW vw_resumen_tickets AS
SELECT
  t.estado AS estado,
  t.prioridad AS prioridad,
  t.area AS area,
  COUNT(*) AS total,
  MIN(t.creado_en) AS primera_creacion,
  MAX(t.actualizado_en) AS ultima_actualizacion
FROM ticket t
GROUP BY t.estado, t.prioridad, t.area;

CREATE OR REPLACE
  SQL SECURITY INVOKER
VIEW vw_historial_tickets AS
SELECT
  h.id AS id,
  h.ticket_id AS ticket_id,
  t.titulo AS ticket_titulo,
  t.estado AS ticket_estado,
  h.usuario_id AS usuario_id,
  u.nombre AS usuario_nombre,
  h.accion AS accion,
  h.campo AS campo,
  h.valor_anterior AS valor_anterior,
  h.valor_nuevo AS valor_nuevo,
  h.detalle AS detalle,
  h.creado_en AS creado_en
FROM ticket_historial h
LEFT JOIN ticket t ON t.id = h.ticket_id
LEFT JOIN usuario u ON u.id = h.usuario_id;

-- Consultas de verificación sobre las vistas
SELECT * FROM vw_resumen_tickets ORDER BY total DESC, area;
SELECT ticket_id, ticket_titulo, usuario_nombre, accion, campo, creado_en
FROM vw_historial_tickets
WHERE ticket_id = 1
ORDER BY id DESC;


/* ============================================================
   09. PROCEDIMIENTOS ALMACENADOS
   Migración 002 (sql/02_procedimientos_almacenados.sql).
   - sp_cerrar_ticket: integrado en TicketService.update().
   - sp_obtener_historial_ticket: integrado en TicketService.list_history_for_user().
   - sp_resumen_tickets: instalado en MySQL, NO integrado actualmente en el backend.
   ============================================================ */

SELECT '09. PROCEDIMIENTOS ALMACENADOS' AS seccion;

DELIMITER $$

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

    SET @sp_res_p1 = NULL;
    SET @sp_res_p2 = NULL;
    SET @sp_res_p3 = NULL;
    SET @sp_res_p4 = NULL;
    SET @sp_res_p5 = NULL;

    IF p_estado IS NOT NULL AND TRIM(p_estado) <> '' THEN
        IF p_estado NOT IN ('pendiente', 'proceso', 'resuelto') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Estado invalido';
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
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Prioridad invalida';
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
        'SELECT t.estado AS estado, t.prioridad AS prioridad, COUNT(*) AS total ',
        'FROM ticket t', v_where, ' GROUP BY t.estado, t.prioridad ORDER BY t.estado, t.prioridad'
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

    SET @sp_res_sql = NULL;
    SET @sp_res_p1 = NULL;
    SET @sp_res_p2 = NULL;
    SET @sp_res_p3 = NULL;
    SET @sp_res_p4 = NULL;
    SET @sp_res_p5 = NULL;
END$$

DROP PROCEDURE IF EXISTS sp_obtener_historial_ticket$$
CREATE PROCEDURE sp_obtener_historial_ticket(IN p_ticket_id INT)
BEGIN
    IF p_ticket_id IS NULL OR p_ticket_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'ID de ticket invalido';
    END IF;

    SELECT
        th.id, th.ticket_id, th.usuario_id,
        u.nombre AS usuario_nombre, u.rol AS usuario_rol,
        th.accion, th.campo, th.valor_anterior, th.valor_nuevo,
        th.detalle, th.creado_en
    FROM ticket_historial th
    LEFT JOIN usuario u ON u.id = th.usuario_id
    WHERE th.ticket_id = p_ticket_id
    ORDER BY th.id DESC;
END$$

DROP PROCEDURE IF EXISTS sp_cerrar_ticket$$
CREATE PROCEDURE sp_cerrar_ticket(
    IN  p_ticket_id       INT,
    IN  p_cerrado_por_id  INT,
    IN  p_solucion_cierre TEXT,
    OUT p_cerrado_en      DATETIME
)
BEGIN
    DECLARE v_estado      VARCHAR(20) DEFAULT NULL;
    DECLARE v_admin_ok    INT         DEFAULT 0;
    DECLARE v_sol_limpia  TEXT;
    DECLARE v_ahora       DATETIME;

    IF p_ticket_id IS NULL OR p_ticket_id <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket invalido';
    END IF;

    SET v_sol_limpia = TRIM(COALESCE(p_solucion_cierre, ''));
    IF v_sol_limpia = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La solucion de cierre es obligatoria';
    END IF;

    IF CHAR_LENGTH(v_sol_limpia) > 2000 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La solucion de cierre no puede superar 2000 caracteres';
    END IF;

    SELECT COUNT(*) INTO v_admin_ok
      FROM usuario
     WHERE id = p_cerrado_por_id AND rol = 'admin' AND activo = TRUE;

    IF v_admin_ok = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo un administrador activo puede cerrar tickets';
    END IF;

    SELECT estado INTO v_estado
      FROM ticket
     WHERE id = p_ticket_id
     FOR UPDATE;

    IF v_estado IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket no encontrado';
    END IF;

    IF v_estado = 'resuelto' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El ticket ya esta resuelto y no puede modificarse';
    END IF;

    SET v_ahora = UTC_TIMESTAMP();

    UPDATE ticket
       SET estado = 'resuelto',
           solucion_cierre = v_sol_limpia,
           cerrado_por_id = p_cerrado_por_id,
           cerrado_en = v_ahora,
           actualizado_en = v_ahora
     WHERE id = p_ticket_id;

    SET p_cerrado_en = v_ahora;
END$$

DELIMITER ;

-- Ejemplos de ejecución de procedimientos almacenados
CALL sp_resumen_tickets(NULL, NULL, NULL, NULL, NULL);
CALL sp_obtener_historial_ticket(1);


/* ============================================================
   10. TRIGGERS
   Migración 003 (sql/03_triggers.sql): inmutabilidad de tickets resueltos
   con comparación null-safe (<=>) y compatibilidad con backfill.
   ============================================================ */

SELECT '10. TRIGGERS' AS seccion;

DELIMITER $$

DROP TRIGGER IF EXISTS trg_ticket_before_update_inmutable$$
CREATE TRIGGER trg_ticket_before_update_inmutable
BEFORE UPDATE ON ticket
FOR EACH ROW
BEGIN
    DECLARE v_bloquea_negocio BOOLEAN DEFAULT FALSE;
    DECLARE v_bloquea_cierre  BOOLEAN DEFAULT FALSE;

    IF OLD.estado = 'resuelto' THEN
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

        IF NOT (NEW.cerrado_en <=> OLD.cerrado_en) AND OLD.cerrado_en IS NOT NULL THEN
            SET v_bloquea_cierre = TRUE;
        END IF;

        IF NOT (NEW.cerrado_por_id <=> OLD.cerrado_por_id) AND OLD.cerrado_por_id IS NOT NULL THEN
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

-- Demostración segura (no-op sobre ticket resuelto id=4: permitido por backfill)
UPDATE ticket
   SET cerrado_en = COALESCE(cerrado_en, actualizado_en, creado_en),
       cerrado_por_id = COALESCE(cerrado_por_id, asignado_a_id, usuario_id),
       solucion_cierre = COALESCE(NULLIF(TRIM(solucion_cierre), ''), 'Cierre migrado')
 WHERE id = 4 AND estado = 'resuelto';

-- Pruebas negativas (comentadas para no abortar la ejecución lineal del script):
-- UPDATE ticket SET prioridad = 'alta' WHERE id = 4; -- Dispara SQLSTATE '45000'
-- DELETE FROM ticket WHERE id = 4;                    -- Dispara SQLSTATE '45000'


/* ============================================================
   11. TRANSACCIONES
   Demostración de ROLLBACK y COMMIT controlados.
   ============================================================ */

-- 11.1 Prueba con ROLLBACK: sp_cerrar_ticket no confirma por sí solo
START TRANSACTION;
CALL sp_cerrar_ticket(2, 1, 'Cierre de prueba transaccional revertido.', @cerrado_en_demo);
SELECT id, estado, cerrado_en, solucion_cierre FROM ticket WHERE id = 2;
ROLLBACK;
SELECT id, estado, cerrado_en FROM ticket WHERE id = 2;

-- 11.2 Prueba con COMMIT sobre un registro temporal que luego se limpia
START TRANSACTION;
INSERT INTO ticket (titulo, descripcion, tipo_ticket, area, departamento, prioridad, usuario_id, estado)
VALUES ('Ticket prueba COMMIT', 'Demostración de confirmación transaccional.', 'General', 'Contabilidad', 'Oficina', 'baja', 3, 'pendiente');
SET @tx_ticket_id = LAST_INSERT_ID();
COMMIT;
DELETE FROM ticket WHERE id = @tx_ticket_id;


/* ============================================================
   12. CONCURRENCIA
   Bloqueos pesimistas (FOR UPDATE) y bloqueo lógico GET_LOCK.
   Evidencia real en pruebas automatizadas:
     - Cierre concurrente de ticket (test_ticket_flow_integration.py): [200, 403]
     - Confirmación concurrente de password reset (test_pending_features_integration.py): [200, 400]
   ============================================================ */

-- 12.1 Bloqueo de sesión para serializar migraciones y respaldos
SELECT GET_LOCK('ticketflow_schema_migrations', 10) AS lock_adquirido;
SELECT RELEASE_LOCK('ticketflow_schema_migrations') AS lock_liberado;

-- 12.2 Bloqueo pesimista a nivel de fila (InnoDB)
START TRANSACTION;
SELECT id, estado, asignado_a_id
FROM ticket
WHERE id = 1
FOR UPDATE;
COMMIT;


/* ============================================================
   13. ÍNDICES
   Reducción documentada en migración 001 (sql/01_optimizar_indices.sql):
     De 19 a 10 índices secundarios no únicos en las 4 tablas iniciales
     (2 eliminados por prefijo izquierdo + 7 no utilizados), reversible
     con sql/01b_revertir_indices.sql, más 2 índices de password_reset_token
     (migración 005).
   ============================================================ */

-- 10 índices secundarios no únicos definitivos (tablas iniciales)
CREATE INDEX ix_usuario_rol ON usuario (rol);
CREATE INDEX ix_ticket_usuario_id ON ticket (usuario_id);
CREATE INDEX ix_ticket_asignado_a_id ON ticket (asignado_a_id);
CREATE INDEX ix_ticket_cerrado_por_id ON ticket (cerrado_por_id);
CREATE INDEX ix_ticket_creado_en ON ticket (creado_en);
CREATE INDEX ix_ticket_estado_prioridad_creado ON ticket (estado, prioridad, creado_en);
CREATE INDEX ix_ticket_historial_ticket_id ON ticket_historial (ticket_id);
CREATE INDEX ix_ticket_historial_usuario_id ON ticket_historial (usuario_id);
CREATE INDEX ix_invitacion_usuario_invitado_por_id ON invitacion_usuario (invitado_por_id);
CREATE INDEX ix_invitacion_usuario_email_usada_expira ON invitacion_usuario (email, usada, expira_en);

-- 2 índices adicionales de recuperación de contraseña (migración 005)
CREATE INDEX ix_password_reset_token_usuario_id ON password_reset_token (usuario_id);
CREATE INDEX ix_password_reset_token_expira_en ON password_reset_token (expira_en);

-- Verificación de índices activos en el esquema
SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, SEQ_IN_INDEX, COLUMN_NAME, INDEX_TYPE
FROM information_schema.STATISTICS
WHERE TABLE_SCHEMA = DATABASE()
ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX;


/* ============================================================
   14. OPTIMIZACIÓN DE CONSULTAS
   Planes de ejecución con EXPLAIN y EXPLAIN ANALYZE sobre
   consultas representativas de la aplicación.
   ============================================================ */

EXPLAIN ANALYZE
SELECT estado, prioridad, COUNT(*) AS total
FROM ticket
WHERE estado = 'pendiente'
  AND prioridad = 'critica'
  AND creado_en BETWEEN '2026-01-01 00:00:00' AND '2026-12-31 23:59:59'
GROUP BY estado, prioridad;

EXPLAIN ANALYZE
SELECT *
FROM ticket_historial
WHERE ticket_id = 1
ORDER BY id DESC;


/* ============================================================
   15. PRUEBAS DE RENDIMIENTO
   Metodología real: sql/05_datos_prueba_bench.sql (2.000 tickets y
   300 invitaciones sintéticas en soporte_db_bench) + sql/04_verificacion_y_pruebas.sql.
   Limitación: en el volumen sintético evaluado, varias consultas
   conservaron sus planes y algunas fueron ligeramente más lentas;
   NO se afirma una mejora universal de rendimiento.
   ============================================================ */

SELECT OBJECT_NAME AS tabla, INDEX_NAME AS indice,
       COUNT_FETCH, COUNT_INSERT, COUNT_UPDATE, COUNT_DELETE
FROM performance_schema.table_io_waits_summary_by_index_usage
WHERE OBJECT_SCHEMA = DATABASE()
ORDER BY OBJECT_NAME, INDEX_NAME;


/* ============================================================
   16. SEGURIDAD
   Mecanismos implementados:
     - Roles de aplicación: 'admin' y 'cliente' (ENUM + validación en servidor).
     - Contraseñas con Werkzeug (scrypt/pbkdf2); fallback heredado documentado.
     - Recuperación: password_reset_token guarda solo SHA-256 (CHAR(64)),
       expira en 30 min, uso único y rate limit 3/15 min en memoria.
     - Vistas con SQL SECURITY INVOKER (sin exponer password, email ni foto_perfil).
   LIMITACIÓN VIGENTE:
     En docker-compose.yml el backend se conecta actualmente como DB_USER=root.
     NO existe aún un usuario de aplicación con mínimos privilegios en Docker;
     esta configuración no debe presentarse como mínimos privilegios implementados.
   ============================================================ */

SELECT id, rol, activo, LEFT(password, 16) AS prefijo_hash
FROM usuario;


/* ============================================================
   17. RESPALDO Y RECUPERACIÓN
   Requiere herramientas externas al motor SQL (docker, mysqldump,
   PowerShell o Bash) y permisos administrativos en el contenedor.
   Scripts reales verificados (10/10 escenarios aprobados en MySQL 8.4.13):
     - Respaldo PowerShell:
         .\scripts\backup_db.ps1 -Container mysql_db -Database soporte_db -User root
     - Respaldo Bash:
         ./scripts/backup_db.sh --container mysql_db --database soporte_db --user root
     - Restauración aislada PowerShell (sobre soporte_db_restore_test):
         .\scripts\restore_db.ps1 -BackupFile .\backups\soporte_db_YYYYMMDD_HHMMSS.sql -Container mysql_db -TargetDatabase soporte_db_restore_test -SourceDatabase soporte_db -User root -ConfirmRecreate
     - Restauración aislada Bash:
         ./scripts/restore_db.sh --backup-file ./backups/soporte_db_YYYYMMDD_HHMMSS.sql --container mysql_db --target-db soporte_db_restore_test --source-db soporte_db --user root --yes
     - Validación determinista posterior:
         scripts/verify_restore.sql (conteos, CHECKSUM TABLE, BIT_XOR SHA2,
         índices, FKs, CHECKs, 3 SPs, 2 triggers, 2 vistas y schema_migrations).
   ============================================================ */
