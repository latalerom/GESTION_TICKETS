-- =============================================================================
-- 06_vistas.sql
-- Vistas SQL de solo lectura — TicketFlow / soporte_db
-- Rama: mejora-bd-optimizacion-triggers-procedimientos
-- Motor objetivo: MySQL 8.4.13
-- =============================================================================
-- POLÍTICA DE REVERSIÓN (INMUTABILIDAD DE MIGRACIONES):
--   - Una vez aplicada la migración 004_vistas_consulta, NO debe editarse ni
--     eliminarse su registro de schema_migrations.
--   - Si en el futuro se requiere retirar estas vistas, debe crearse una nueva
--     migración versionada hacia adelante (por ejemplo, 005_revertir_vistas).
--   - Para fallos parciales durante la ejecución inicial de 004, siga el
--     mecanismo de recuperación manual de sql/README_RECUPERACION_MIGRACIONES.md.
--
-- SEGURIDAD:
--   - Ambas vistas usan SQL SECURITY INVOKER para respetar los privilegios del
--     usuario que ejecuta la consulta.
--   - No exponen usuario.password, usuario.email ni usuario.foto_perfil.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. vw_resumen_tickets
--    Agrupación de solo lectura por estado, prioridad y área, con marcas
--    temporales derivadas de ticket.creado_en y ticket.actualizado_en.
--    No duplica los filtros dinámicos de sp_resumen_tickets.
-- -----------------------------------------------------------------------------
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
GROUP BY
    t.estado,
    t.prioridad,
    t.area;

-- -----------------------------------------------------------------------------
-- 2. vw_historial_tickets
--    Historial auditable enriquecido con título/estado del ticket y nombre del
--    usuario que ejecutó la acción. Usa LEFT JOIN para conservar registros
--    donde ticket_id o usuario_id sean NULL (ON DELETE SET NULL).
-- -----------------------------------------------------------------------------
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
