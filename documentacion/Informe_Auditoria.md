# Informe de Auditoría de Bases de Datos II

## Sistema Gestión de Tickets TicketFlow

- **Asignatura:** Bases de Datos II
- **Repositorio:** `https://github.com/latalerom/GESTION_TICKETS`
- **Rama auditada:** `mejora-bd-optimizacion-triggers-procedimientos`
- **Commit auditado:** `7288017359b0f3e8952296b1d3f34f2bea9fb713` (`feat: add ticket assignment history and password recovery`)
- **Referencia de main:** `fe55c28e43bf2e5db7c688aa9ec9cd75647d1810`
- **Fecha de actualización:** 2026-12-14
- **Integrantes:** LUIS ALBERTO TALERO MARTÍNEZ; MELIZA CRUZ MONTIEL; DIEGO ALEXANDER SARRIA COLLAZOS; SAMUEL ANDRES LOPEZ ANAYA; ELTHON ADOLFO SALAS RAMOS.

## 1. Alcance y evidencias

Este informe documenta el estado comprobado en la rama y commit indicados. Distingue funcionalidades implementadas, pruebas ejecutadas y limitaciones existentes; no reemplaza requisitos académicos que no hayan sido comunicados por escrito. Se revisaron `backend/`, `frontend/`, `sql/`, `tests/`, `scripts/`, `docker-compose.yml`, `datyabase.sql` y los diagramas del repositorio.

La evidencia de modelo entidad-relación está en `documentacion/Diagramas/02_entidad_relacion.mmd` y su imagen asociada. El modelo incluye `usuario`, `ticket`, `ticket_historial`, `invitacion_usuario`, `schema_migrations` y `password_reset_token`.

![Diagrama entidad relación de TicketFlow](Diagramas/img/02_entidad_relacion.png)

*Figura 1. Modelo entidad-relación mantenido en el repositorio. `schema_migrations` es una tabla técnica de control; `password_reset_token` se relaciona con `usuario` mediante `usuario_id`.*

## 2. Creación de base de datos y estructuras

La base de datos operativa se denomina `soporte_db`. El script `datyabase.sql` describe la estructura base; la aplicación completa el esquema y aplica migraciones versionadas mediante `MigrationService`.

| Versión | Archivo | Propósito |
| --- | --- | --- |
| 001 | `01_optimizar_indices.sql` | Ajuste de índices para consultas frecuentes. |
| 002 | `02_procedimientos_almacenados.sql` | Procedimientos de cierre, historial y resumen. |
| 003 | `03_triggers.sql` | Inmutabilidad de tickets resueltos. |
| 004 | `06_vistas.sql` | Vistas de consulta. |
| 005 | `07_recuperacion_contrasena.sql` | Tabla y restricciones para recuperación de contraseña. |

`schema_migrations` conserva versión, archivo, checksum SHA-256, estado (`running`, `applied` o `failed`), error y fechas. Las migraciones se serializan con `GET_LOCK('ticketflow_schema_migrations')`; un checksum distinto, o una migración en estado `running` o `failed`, detiene el arranque para revisión operativa.

### Integridad referencial y restricciones

`ticket.usuario_id` vincula el caso con quien lo creó; `asignado_a_id` y `cerrado_por_id` conservan responsables. `ticket_historial` registra ticket y usuario, permitiendo nulos cuando la conservación de la traza lo exige. `invitacion_usuario` conserva al usuario invitador. Los campos categóricos usan `ENUM` para rol, estado, prioridad y acción.

La migración 005 crea `password_reset_token` con llave primaria, relación a `usuario(id)` con `ON UPDATE CASCADE ON DELETE CASCADE`, hash SHA-256 único, índices por usuario y vencimiento, e `CHECK` que exige vencimiento posterior a creación y fecha de uso cuando `usado` es verdadero. Nunca se guarda el token de recuperación en texto plano. Existen además restricciones para textos obligatorios y datos de cierre cuando un ticket pasa a `resuelto`.

### Diccionario de datos resumido

| Tabla | Campos y tipos principales | Claves, relaciones y reglas relevantes |
| --- | --- | --- |
| `usuario` | `id INT`, `nombre VARCHAR(100)`, `email VARCHAR(254)`, `password VARCHAR(255)`, `rol ENUM`, `activo BOOLEAN`, datos de perfil y marcas `DATETIME`. | PK `id`; UK `email`; `rol` admite `admin` o `cliente`; checks evitan correo y textos opcionales vacíos. Es el origen de las relaciones de creación, asignación, cierre, historial, invitaciones y tokens. |
| `ticket` | `id INT`, `titulo VARCHAR(200)`, `descripcion TEXT`, `tipo_ticket VARCHAR(100)`, `area VARCHAR(100)`, `departamento VARCHAR(100)`, `prioridad ENUM`, `estado ENUM` y metadatos de cierre. | PK `id`; FK `usuario_id` con `RESTRICT`; FKs opcionales `asignado_a_id` y `cerrado_por_id` con `SET NULL`; checks para textos, estado, prioridad y cierre obligatorio al resolver. |
| `ticket_historial` | `id INT`, `ticket_id INT`, `usuario_id INT`, `accion ENUM`, `campo VARCHAR(100)`, valores anteriores/nuevos `TEXT`, `detalle JSON`, `creado_en DATETIME`. | PK `id`; FKs opcionales a ticket y usuario con `SET NULL`, para conservar la traza después de una eliminación; `accion` es `creado`, `actualizado` o `eliminado`. |
| `invitacion_usuario` | `id INT`, `email VARCHAR(254)`, `rol ENUM`, `token VARCHAR(128)`, `usada BOOLEAN`, fechas e IP `VARCHAR(45)`. | PK `id`; UK `token`; FK opcional `invitado_por_id` con `SET NULL`; checks para correo, rol, orden de fechas y fecha obligatoria cuando se marca usada. |
| `password_reset_token` | `id INT`, `usuario_id INT`, `token_hash CHAR(64)`, `usado BOOLEAN`, fechas e IP solicitante. | PK `id`; UK `token_hash`; FK obligatoria a usuario con `CASCADE`; índices de `usuario_id` y `expira_en`; no almacena el secreto en claro. |
| `schema_migrations` | `version VARCHAR(100)`, `filename VARCHAR(255)`, `checksum CHAR(64)`, `status ENUM`, `error_message TEXT`, fechas. | PK `version`; evidencia de migraciones reproducibles, checksum y estado de aplicación. |

## 3. Datos de prueba y operaciones CRUD

`sql/05_datos_prueba_bench.sql` genera datos sintéticos para el benchmark: 2.000 tickets y 300 invitaciones. Los usuarios demostrativos se controlan con variables de entorno y sus contraseñas no se reproducen en este informe.

La API implementa crear, consultar, actualizar y eliminar tickets. Los administradores consultan todos los tickets y gestionan estado, prioridad y responsable; los clientes operan únicamente sus propios tickets que no estén resueltos. Cada creación, actualización, cambio de estado, prioridad, asignación, desasignación o eliminación registra evidencia en `ticket_historial`, consultable con `GET /api/tickets/<id>/history`.

### Ejemplos SQL de CRUD

Los siguientes ejemplos reflejan columnas y restricciones existentes. Se destinan a una base de práctica, no a datos productivos ni a contraseñas reales.

```sql
-- Crear: el usuario reportante debe existir.
INSERT INTO ticket (
  titulo, descripcion, tipo_ticket, area, departamento,
  prioridad, usuario_id, estado
) VALUES (
  'Sin acceso a VPN', 'El cliente no puede establecer conexión.',
  'Acceso a sistemas', 'Tecnología', 'Oficina',
  'alta', 2, 'pendiente'
);

-- Consultar: tickets pendientes de un usuario, del más reciente al más antiguo.
SELECT id, titulo, prioridad, estado, creado_en
FROM ticket
WHERE usuario_id = 2 AND estado = 'pendiente'
ORDER BY id DESC;

-- Actualizar: asignar un responsable existente y activo.
UPDATE ticket
SET asignado_a_id = 1, estado = 'proceso'
WHERE id = 1 AND estado <> 'resuelto';

-- Eliminar: la política de aplicación y el trigger impiden borrar un resuelto.
DELETE FROM ticket
WHERE id = 1 AND estado <> 'resuelto';
```

La aplicación registra el historial desde `TicketService`; por ello los ejemplos SQL directos se usan únicamente para ilustrar las operaciones y no sustituyen la capa de negocio ni su autorización.

## 4. Consultas básicas, avanzadas y vistas

Las consultas básicas se cubren con la API de tickets, usuarios e invitaciones. Las consultas avanzadas incluyen historial trazable, resumen de tickets y filtros por responsable, prioridad y estado.

La migración 004 instala `vw_resumen_tickets` y `vw_historial_tickets` con `SQL SECURITY INVOKER`; facilitan consulta sin exponer contraseñas, correos ni fotografías de perfil. `sp_resumen_tickets` ofrece agregados desde SQL.

### Ejemplos de consultas básicas y avanzadas

```sql
-- Básica: distribución de tickets por estado.
SELECT estado, COUNT(*) AS total
FROM ticket
GROUP BY estado;

-- Avanzada: historial enriquecido que conserva filas aun si la FK quedó en NULL.
SELECT ticket_id, ticket_titulo, usuario_nombre, accion, campo, creado_en
FROM vw_historial_tickets
WHERE ticket_id = 1
ORDER BY id DESC;

-- Avanzada: agregación por área, estado y prioridad desde la vista.
SELECT area, estado, prioridad, total, primera_creacion, ultima_actualizacion
FROM vw_resumen_tickets
ORDER BY total DESC, area;

-- Avanzada: tickets resueltos y tiempo de atención calculado.
SELECT id, titulo, TIMESTAMPDIFF(HOUR, creado_en, cerrado_en) AS horas_hasta_cierre
FROM ticket
WHERE estado = 'resuelto' AND cerrado_en IS NOT NULL;
```

## 5. Procedimientos almacenados, triggers y transacciones

`sql/02_procedimientos_almacenados.sql` define `sp_cerrar_ticket`, `sp_obtener_historial_ticket` y `sp_resumen_tickets`. Los dos primeros están integrados en `TicketService`; el tercero queda instalado para consulta SQL. El cierre usa transacciones y bloqueos `FOR UPDATE` para preservar consistencia ante accesos concurrentes; las pruebas cubrieron rollback ante errores de reglas e infraestructura.

`sql/03_triggers.sql` define `trg_ticket_before_update_inmutable` y `trg_ticket_before_delete_inmutable`. Ambos protegen tickets resueltos y realizan comparaciones seguras ante `NULL`, como barrera adicional frente a modificaciones directas en la base de datos.

### Parámetros y funcionamiento de procedimientos almacenados

| Procedimiento | Parámetros | Funcionamiento comprobado |
| --- | --- | --- |
| `sp_resumen_tickets` | `p_fecha_inicio DATETIME`, `p_fecha_fin DATETIME`, `p_usuario_id INT`, `p_estado VARCHAR(20)`, `p_prioridad VARCHAR(20)`. | Todos los filtros son opcionales (`NULL` no filtra). Valida estado y prioridad, construye solo predicados activos con parámetros preparados y devuelve `estado`, `prioridad` y conteo. |
| `sp_obtener_historial_ticket` | `p_ticket_id INT`. | Rechaza `NULL`, cero o negativos con `SQLSTATE '45000'`. Consulta el historial en orden descendente por `id` y usa `LEFT JOIN` con `usuario` para no perder registros sin usuario. |
| `sp_cerrar_ticket` | Entrada: `p_ticket_id INT`, `p_cerrado_por_id INT`, `p_solucion_cierre TEXT`; salida: `p_cerrado_en DATETIME`. | Valida solución no vacía y de máximo 2.000 caracteres, existencia/actividad/rol admin del cerrador, bloquea el ticket con `FOR UPDATE`, impide doble cierre y actualiza los campos de cierre con `UTC_TIMESTAMP()`. |

Uso documentado del cierre en una transacción controlada por quien llama:

```sql
START TRANSACTION;
CALL sp_cerrar_ticket(1, 1, 'Se reemplazó el cable de red.', @cerrado_en);
SELECT @cerrado_en AS cerrado_en;
ROLLBACK; -- ejemplo de verificación: el procedimiento no confirma por sí mismo
```

`sp_cerrar_ticket` no inserta directamente en `ticket_historial` y no ejecuta `START TRANSACTION`, `COMMIT` ni `ROLLBACK`; el backend conserva la misma transacción para combinar cierre e historial sin registros duplicados.

### Matriz de triggers

| Trigger | Evento y condición | Efecto |
| --- | --- | --- |
| `trg_ticket_before_update_inmutable` | `BEFORE UPDATE` de `ticket` cuando `OLD.estado = 'resuelto'`. | Rechaza con `SQLSTATE '45000'` cambios a campos de negocio o a metadatos de cierre ya poblados. Permite no-op y completar metadatos de cierre que aún estén vacíos, para compatibilidad con backfill. Usa `<=>` para comparar correctamente valores `NULL`. |
| `trg_ticket_before_delete_inmutable` | `BEFORE DELETE` de `ticket` cuando `OLD.estado = 'resuelto'`. | Rechaza la eliminación con `SQLSTATE '45000'`. |

## 6. Índices, EXPLAIN y evaluación de optimización

Los índices se revisan y aplican desde `01_optimizar_indices.sql`; `01b_revertir_indices.sql` permite reversión controlada. `04_verificacion_y_pruebas.sql` y `05_datos_prueba_bench.sql` contienen las consultas de verificación, incluidas `EXPLAIN` y `EXPLAIN ANALYZE` para contrastar planes.

El benchmark redujo los índices secundarios no únicos de 19 a 10, manteniendo claves primarias y únicas necesarias. No se afirma una mejora universal: con el volumen sintético, varias consultas conservaron el plan y algunas fueron ligeramente más lentas. La justificación es reducir redundancia y sostener filtros, relaciones, historial, invitaciones y vencimientos; cualquier afirmación de latencia requiere una carga representativa de producción.

### Evidencia de planes de ejecución

`sql/04_verificacion_y_pruebas.sql` contiene las sentencias reproducibles de `EXPLAIN ANALYZE`, por ejemplo:

```sql
EXPLAIN ANALYZE
SELECT estado, prioridad, COUNT(*) AS total
FROM ticket
WHERE estado = 'pendiente' AND prioridad = 'alta'
  AND creado_en BETWEEN '2026-01-01 00:00:00' AND '2026-12-31 23:59:59'
GROUP BY estado, prioridad;

EXPLAIN ANALYZE
SELECT * FROM ticket_historial
WHERE ticket_id = 100
ORDER BY id DESC;
```

La misma suite solicita `information_schema.STATISTICS`, `SHOW INDEX` y `performance_schema.table_io_waits_summary_by_index_usage`. Constituye evidencia verificable del método y de las consultas ejecutables. No hay en el repositorio una captura o salida persistida de esos planes; por tanto, este informe no atribuye valores de coste, filas ni tiempos específicos a un índice.

## 7. Recuperación de contraseña y seguridad

La migración `005_recuperacion_contrasena` incorpora `sql/07_recuperacion_contrasena.sql` y la tabla `password_reset_token`.

| Método | Endpoint | Finalidad |
| --- | --- | --- |
| POST | `/api/password-reset/request` | Solicita recuperación con respuesta neutral. |
| GET | `/api/password-reset/<token>` | Comprueba que el enlace sigue siendo válido. |
| POST | `/api/password-reset/confirm` | Cambia la contraseña con confirmación obligatoria. |

El servicio emite tokens aleatorios, persiste solo SHA-256, fija vencimiento de 30 minutos, invalida solicitudes anteriores y marca el token como usado dentro de una transacción. Evita enumerar usuarios con respuestas equivalentes para correos existentes e inexistentes y aplica rate limiting por correo e IP.

La IP reenviada solo se considera cuando la conexión procede de una dirección configurada en `TRUSTED_PROXY_IPS`. Docker usa la red `ticketflow_net` con subnet `172.28.0.0/24`; Nginx tiene `172.28.0.10` y el backend queda publicado únicamente en `127.0.0.1:${BACKEND_PORT:-5001}:5000`.

## 8. Privilegios, respaldo y restauración

La aplicación se conecta actualmente a MySQL como `root`, según `docker-compose.yml`. Es una limitación conocida: falta un usuario de aplicación con privilegios mínimos.

Los scripts `backup_db.ps1` / `backup_db.sh` y `restore_db.ps1` / `restore_db.sh` manejan respaldo y restauración. Incluyen checksum `.sha256`, bloqueo de migraciones, rechazo de restaurar sobre `soporte_db` y restauración aislada en `soporte_db_restore_test`; `verify_restore.sql` realiza la validación determinista posterior.

### Transacciones, bloqueos y concurrencia

El cierre de un ticket aplica bloqueo pesimista `SELECT ... FOR UPDATE` dentro de la transacción que abre el backend. Esto mantiene bloqueada la fila hasta que el llamador confirma o revierte y evita que dos solicitudes cierren el mismo ticket de forma independiente. La prueba de concurrencia de cierre registrada en `tests/test_ticket_flow_integration.py` espera resultados `[200, 403]` y un único historial de cambio de estado.

El consumo de recuperación de contraseña se protege también con transacción: dos confirmaciones simultáneas producen `[200, 400]`, por lo que solo una marca el token como usado. La prueba existe en `tests/test_pending_features_integration.py`; este resultado no equivale a afirmar escalabilidad entre múltiples workers, pues el rate limiting continúa siendo memoria local del proceso.

### Privilegios actuales y limitaciones de seguridad

El modelo de aplicación diferencia los roles `admin` y `cliente`; las rutas y servicios aplican autorizaciones antes de ejecutar operaciones. Las vistas usan `SQL SECURITY INVOKER`, de modo que respetan los permisos del usuario de base de datos que consulta. Sin embargo, en Docker el backend usa `DB_USER=root` y la contraseña raíz: no existe aún un usuario de aplicación con privilegios mínimos. Esta limitación se conserva explícitamente y no debe presentarse como control implementado.

## 9. Pruebas ejecutadas

| Área | Resultado verificado | Evidencia |
| --- | --- | --- |
| Regresión de tickets | 18/18 aprobadas | `tests/test_ticket_flow_integration.py` contra MySQL 8.4.13 aislado. |
| Funcionalidades y seguridad nuevas | 10/10 aprobadas | `tests/test_pending_features_integration.py`. |
| Migraciones | 001–005 correctas e idempotentes | Instalación y actualización; checksums 001–004 preservados y 005 registrada. |
| Concurrencia de recuperación | `[200, 400]` | Dos confirmaciones simultáneas: solo una consumió el token. |
| SMTP | `SMTP_OK=True` | Prueba real registrada para el envío. |
| Respaldo y restauración | 10/10 aprobadas | Escenarios aislados en MySQL 8.4.13. |
| E2E de interfaz | Satisfactorias | Ejecución con Playwright registrada. |
| Calidad de cambios | `git diff --check` limpio antes del commit | Verificación del trabajo aprobado. |

## 10. Limitaciones existentes

- El rate limiting vive en memoria del proceso y no se comparte entre múltiples workers.
- Una persona que conoce un correo puede provocar temporalmente el enfriamiento de solicitudes para ese correo.
- El backend usa el usuario `root` de MySQL; falta separar credenciales y privilegios de aplicación.
- Los resultados de índices no prueban una ganancia general de rendimiento; dependen de carga y distribución de datos.

## 11. Conclusión

La rama auditada incorpora una base de datos con migraciones versionadas, controles de integridad, procedimientos, triggers, vistas, transacciones, respaldo, restauración y recuperación de contraseña trazable. La documentación conserva explícitamente los límites medidos y las limitaciones operativas para que las conclusiones puedan verificarse contra el código, SQL y pruebas disponibles.

## 12. Matriz de cumplimiento académico y evidencia

| Tema | Evidencia verificable | Implementación o prueba relacionada |
| --- | --- | --- |
| Modelo entidad-relación | `documentacion/Diagramas/02_entidad_relacion.mmd` e imagen insertada en la Figura 1. | Entidades, FKs y cardinalidades del modelo. |
| Creación y estructura de BD | `datyabase.sql`, `backend/models.py`, `backend/services/migration_service.py`. | DDL base, ORM y migraciones 001–005. |
| Integridad y restricciones | `datyabase.sql`, `sql/07_recuperacion_contrasena.sql`. | PK, UK, FK, `CHECK`, `ENUM`, cascadas y `SET NULL`. |
| Datos de prueba | `sql/05_datos_prueba_bench.sql`. | Generador parametrizado para entorno aislado. |
| CRUD e historial | `backend/services/ticket_service.py`, `tests/test_ticket_flow_integration.py`. | Operaciones de tickets e historial auditable. |
| Consultas y vistas | `sql/06_vistas.sql`, `sql/04_verificacion_y_pruebas.sql`. | Vistas de resumen/historial y consultas reproducibles. |
| Procedimientos | `sql/02_procedimientos_almacenados.sql`. | Resumen, historial y cierre controlado. |
| Triggers | `sql/03_triggers.sql`, `tests/test_ticket_flow_integration.py`. | Inmutabilidad de tickets resueltos. |
| Transacciones y concurrencia | `sql/02_procedimientos_almacenados.sql`, pruebas 09 de ambos archivos de prueba. | `FOR UPDATE`, rollback y resultados de concurrencia. |
| Índices y EXPLAIN | `sql/01_optimizar_indices.sql`, `sql/01b_revertir_indices.sql`, `sql/04_verificacion_y_pruebas.sql`. | Revisión de índices y `EXPLAIN ANALYZE` sin sobreafirmar rendimiento. |
| Seguridad y privilegios | `docker-compose.yml`, `backend/controllers/auth_controller.py`, `backend/services/password_reset_service.py`. | Roles, proxy confiable, tokens hash y limitación del usuario root. |
| Respaldo y restauración | `scripts/backup_db.*`, `scripts/restore_db.*`, `scripts/verify_restore.sql`. | Checksums, bloqueo, restauración aislada y 10/10 escenarios registrados. |
| Recuperación de contraseña | `sql/07_recuperacion_contrasena.sql`, `tests/test_pending_features_integration.py`. | Tabla de tokens, migración 005, seguridad y concurrencia. |
