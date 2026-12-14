# Informe de Auditoría Técnica — Sistema Gestión de Tickets / TicketFlow

- **Repositorio:** `https://github.com/latalerom/GESTION_TICKETS`
- **Asignatura:** `Bases de Datos II`
- **Integrantes:**
  - `LUIS ALBERTO TALERO MARTÍNEZ`
  - `MELIZA CRUZ MONTIEL`
  - `DIEGO ALEXANDER SARRIA COLLAZOS`
  - `SAMUEL ANDRES LOPEZ ANAYA`
  - `ELTHON ADOLFO SALAS RAMOS`
- **Rama verificada:** `mejora-bd-optimizacion-triggers-procedimientos`
- **Commit base de origen (`main`):** `fe55c28e43bf2e5db7c688aa9ec9cd75647d1810` (`2026-10-28 02:16:38 -0500`, `change deploy for docker`)
- **Commit de trabajo verificado:** `569e721f7ae159da426d2019938691f46aaf82a8`
- **Fecha de actualización del informe:** `2026-12-14`

> **Alcance y principio de fidelidad:** Este informe documenta el estado real del código, esquema SQL, scripts de respaldo, pruebas automatizadas y diagramas presentes en la rama `mejora-bd-optimizacion-triggers-procedimientos` al commit indicado. No se inventan métricas ni funcionalidades no implementadas.

---

## 1. Archivos inspeccionados

### Raíz y configuración
- `README.md` (298 líneas)
- `.env.example` (25 líneas)
- `.gitignore` (3 líneas)
- `docker-compose.yml` (79 líneas)
- `makefile` (10 líneas)
- `datyabase.sql` (167 líneas)
- `backend-log.txt` (primeras 40 líneas de 685 — evidencia de error de conexión a MySQL durante un arranque previo del 29/09/2026)

*Nota:* El archivo `.env` existe localmente pero **no fue leído ni expuesto** para evitar filtrar posibles credenciales reales.

### Backend (`backend/`)
- `backend/Dockerfile`
- `backend/requirements.txt`
- `backend/app.py`
- `backend/config.py`
- `backend/models.py`
- `backend/controllers/auth_controller.py`
- `backend/controllers/ticket_controller.py`
- `backend/services/auth_service.py`
- `backend/services/database_seeder.py`
- `backend/services/invitation_service.py`
- `backend/services/mail_service.py`
- `backend/services/migration_service.py`
- `backend/services/schema_service.py`
- `backend/services/ticket_event_broker.py`
- `backend/services/ticket_service.py`
- `backend/swagger/swagger_config.py`

### Frontend (`frontend/`)
- `frontend/Dockerfile`
- `frontend/nginx.conf`
- `frontend/index.html`
- `frontend/login.html`
- `frontend/register.html`
- `frontend/dashboard.html`
- `frontend/cookies.html`, `frontend/privacidad.html`, `frontend/reembolso.html`, `frontend/terminos.html`
- `frontend/css/styles.css`
- `frontend/image/ATTRIBUTION.md`
- `frontend/js/api.js`, `auth.js`, `register.js`, `ui.js`, `dashboard.js`

### Base de datos, pruebas y operación (`sql/`, `tests/`, `scripts/`)
- `sql/01_optimizar_indices.sql`, `sql/01b_revertir_indices.sql`
- `sql/02_procedimientos_almacenados.sql`
- `sql/03_triggers.sql`
- `sql/04_verificacion_y_pruebas.sql`
- `sql/05_datos_prueba_bench.sql`
- `sql/06_vistas.sql`
- `sql/README_RECUPERACION_MIGRACIONES.md`
- `tests/test_ticket_flow_integration.py`
- `scripts/backup_db.ps1`, `scripts/backup_db.sh`
- `scripts/restore_db.ps1`, `scripts/restore_db.sh`
- `scripts/verify_restore.sql`, `scripts/README_RESPALDO_RESTAURACION.md`

---

## 2. Clasificación de funcionalidades

| Módulo / Funcionalidad | Estado | Evidencia en código | Observaciones |
| --- | --- | --- | --- |
| Inicio y cierre de sesión | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `POST /api/login`, `GET /api/session`, `POST /api/logout`, `AuthService.authenticate()`, `login.html`, `auth.js` | Sintaxis Python válida; no se ejecutó el stack Docker en esta sesión. |
| Registro por invitación (token 24 h) | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `POST /api/invitations`, `GET /api/invitations/<token>`, `POST /api/register`, `InvitationService`, `register.html`, `register.js` | Si falla SMTP, se crea igual la invitación y se retorna `registration_link`. |
| Gestión de perfil propio y foto base64 | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `PUT /api/profile`, `AuthService.update_profile()`, `dashboard.html`, `dashboard.js` | Límite de 900 KB en frontend y `1300000` caracteres en backend. Protege `rol`, `email` y `activo`. |
| Directorio de usuarios (solo admin) | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `GET /api/users`, `AuthService.list_users()`, `dashboard.js` | Sin documentación Swagger en el docstring del controlador. |
| Revocar / reactivar acceso de usuario | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `PATCH /api/users/<id>/access`, `AuthService.set_user_active()`, `dashboard.js` | Protege contra auto-revocación y contra desactivar al último admin activo. Sin Swagger. |
| Restablecimiento de contraseña por admin | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `POST /api/users/<id>/reset-password`, `AuthService.reset_password()`, `MailService.send_password_reset()` | Requiere SMTP operativo; si falla el envío realiza `rollback` y devuelve HTTP `503`. Sin Swagger. |
| Recuperación de contraseña por autoservicio | Fuera de alcance | No existen rutas ni UI de "¿Olvidaste tu contraseña?" | Solo el administrador puede restablecer contraseñas. |
| CRUD de tickets (`GET`, `POST`, `PUT`, `DELETE`) | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `ticket_controller.py`, `TicketService`, `dashboard.html`, `dashboard.js` | Cliente solo ve/edita/elimina sus propios tickets no resueltos. |
| Cierre trazable de tickets (`resuelto`) | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `TicketService.update()`, `CHECK chk_ticket_resuelto_con_cierre`, modal `textareaPrompt` en `dashboard.js` | Exige `solucion_cierre`, guarda `cerrado_en` y `cerrado_por_id`, bloquea cambios/eliminaciones posteriores. |
| Asignación de responsable (`asignado_a_id`) | Incompleta o pendiente (en UI) | Backend: `TicketService.update()` y `models.py`. Frontend: **sin selector en UI** | Existe en API/BD, pero no hay campo en `dashboard.html`/`dashboard.js` para asignar ni desasignar desde la interfaz. |
| Historial auditable (`ticket_historial`) | Incompleta o pendiente (en UI) | Backend: `TicketService.add_history()`, `GET /api/tickets/<id>/history`. Frontend: **sin vista/botón en UI** | Se registra y consulta por API, pero no hay pantalla/modal en el frontend para verlo. |
| Eventos en tiempo real (SSE) | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `GET /api/tickets/stream`, `TicketEventBroker`, `nginx.conf` (`proxy_buffering off`), `EventSource` | Broker en memoria (`Queue` + `Lock`); no apto para múltiples workers sin broker externo. |
| Reportes y exportación Excel / PDF | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `#view-reports` en `dashboard.html`, `exportReportsExcel()` (`.xls` HTML) y `exportReportsPdf()` (`window.print()`) | Exportación ejecutada en el navegador; Excel es tabla HTML con extensión `.xls` (no `.xlsx` nativo). |
| Notificaciones por correo SMTP | Implementada, pero sin evidencia suficiente de funcionamiento en ejecución | `MailService` (`send_invitation`, `send_password_reset`, `send_ticket_status_change`) | Depende de variables `MAIL_*`. Si `MAIL_SERVER` no está definido, retorna `False` sin lanzar excepción. |
| Documentación Swagger UI | Implementada, parcialmente incompleta | `backend/swagger/swagger_config.py`, `/docs/`, `/apispec.json` | Faltan docstrings en `/api/users`, `/api/users/<id>/access`, `/api/users/<id>/reset-password`, y `PUT /api/profile` está incompleto. |
| Páginas legales y tema claro/oscuro/sistema | Implementada | `cookies.html`, `privacidad.html`, `reembolso.html`, `terminos.html`, `ui.js` | Incluye aviso de cookies y selector de tema persistido en `localStorage`. |
| Pruebas automatizadas | Implementada y verificada | `tests/test_ticket_flow_integration.py` | **18/18** pruebas HTTP/transaccionales ejecutadas sobre `mysql:8.4.13` (cierre atómico, concurrencia, rollback, errores `1644`/infraestructura e historial). |
| Respaldo y restauración de BD | Implementada y verificada | `scripts/backup_db.*`, `scripts/restore_db.*`, `scripts/verify_restore.sql` | **10/10** escenarios aprobados en `mysql:8.4.13`: bloqueo `GET_LOCK('ticketflow_schema_migrations')`, `.sha256`, rechazo de `soporte_db` y validación determinista en `soporte_db_restore_test`. |
| Migraciones versionadas (`001`–`004`) | Implementada y verificada | `backend/services/migration_service.py`, `schema_migrations` | Ejecución serializada con `GET_LOCK`, control de checksums SHA-256 y estados `running`/`applied`/`failed`. |
| Optimización de índices | Implementada y verificada | `sql/01_optimizar_indices.sql`, `sql/01b_revertir_indices.sql` | Reducción de **19 a 10 índices secundarios no únicos** (manteniendo PK y UK). |
| Procedimientos almacenados (3) | Implementada (2 integrados, 1 instalado) | `sql/02_procedimientos_almacenados.sql`, `TicketService` | `sp_cerrar_ticket` y `sp_obtener_historial_ticket` integrados en `TicketService`; `sp_resumen_tickets` instalado en MySQL sin consumo actual desde el backend. |
| Triggers de inmutabilidad (2) | Implementada y verificada | `sql/03_triggers.sql` | `trg_ticket_before_update_inmutable` y `trg_ticket_before_delete_inmutable` con comparaciones `<=>` para `NULL` y respaldo de metadatos heredados. |
| Vistas SQL de consulta (2) | Implementada y verificada | `sql/06_vistas.sql` (migración `004_vistas_consulta`) | `vw_resumen_tickets` y `vw_historial_tickets` con `SQL SECURITY INVOKER` sin exponer contraseñas, correos ni fotos. |

---

## 3. Inconsistencias y observaciones técnicas detectadas

1. **Dependencias sin versión fijada (`backend/requirements.txt`):** declara `flask`, `flask_sqlalchemy`, `pymysql`, `cryptography` y `flasgger` sin números de versión, lo que compromete la reproducibilidad entre construcciones de la imagen Docker.
2. **Nombre del script SQL (`datyabase.sql`):** contiene un error tipográfico en el nombre del archivo.
3. **Diferencia `README.md` vs. `database_seeder.py` / `docker-compose.yml`:** el README afirma que al iniciar se crean automáticamente los usuarios iniciales con contraseña `1234`, pero el código en `DatabaseSeeder.seed()` solo los crea si `ENABLE_DEMO_USERS=true` (por defecto `false` en `.env.example` y `docker-compose.yml`). Además, `docker-compose.yml` define otros valores por defecto para `DEMO_ADMIN_PASSWORD` y `DEMO_CLIENTE_PASSWORD`.
4. **Variables no propagadas en `docker-compose.yml`:** `FLASK_DEBUG` y `SESSION_COOKIE_SECURE` están en `.env.example` y se leen en `backend/config.py`, pero no se declaran en la sección `environment` del servicio `backend` en `docker-compose.yml`.
5. **Swagger incompleto:** `GET /api/users`, `PATCH /api/users/<id>/access` y `POST /api/users/<id>/reset-password` no tienen docstrings Flasgger; `PUT /api/profile` no referencia `ProfileUpdateRequest` ni el código `400`.
6. **Permisos de eliminación de tickets por cliente:** el README dice que `cliente` solo puede "crear tickets y ver o editar solo sus propios tickets", omitiendo que el backend y el frontend (`TicketService.delete` y `ticketActions` en `dashboard.js`) permiten al cliente **eliminar** sus propios tickets mientras no estén en estado `resuelto`.
7. **Comparación de contraseñas en texto plano heredado (`AuthService.password_matches`):** si el hash almacenado no comienza con `scrypt:` ni `pbkdf2:`, el método compara en texto plano (`stored_password == plain_password`).
8. **Asignación de responsable (`asignado_a_id`):** el backend no restringe que el usuario asignado tenga rol `admin` (solo valida `activo=True`) y no permite desasignar enviando `null` porque la condición es `if asignado_a_id is not None:`.
9. **Código muerto en `TicketService.update()`:** la rama `elif previous_estado == "resuelto":` (líneas 230–232) es inalcanzable porque la línea 133 bloquea cualquier actualización cuando `ticket.estado == "resuelto"`.
10. **Fotos de perfil en eventos SSE:** `activity_payload()` y `AuthController.login/logout` incluyen `user.to_dict()`, que contiene `foto_perfil` (base64 hasta 1,3 MB). Esto puede inflar considerablemente el tráfico SSE.
11. **Comparación ORM (`models.py`) vs. `datyabase.sql`:**
    - `SchemaService` define defaults `area='Sin area'` y `departamento='Sin departamento'` al agregar columnas a tablas heredadas, mientras que ni `models.py` ni `datyabase.sql` definen esos defaults.
    - `datyabase.sql` incluye `ON UPDATE CASCADE ON DELETE RESTRICT` en `fk_ticket_usuario` y `ON DELETE SET NULL` en `fk_ticket_asignado_a`, `fk_ticket_cerrado_por` y `fk_invitacion_usuario_invitado_por`; `models.py` solo declara `ondelete="SET NULL"` en `TicketHistorial` y deja las demás FK con el comportamiento por defecto de SQLAlchemy (la alineación real ocurre en `SchemaService.sync_foreign_keys()`).
    - `datyabase.sql` declara `ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci` y `ON UPDATE CURRENT_TIMESTAMP` explícito; `models.py` delega estos aspectos al motor / SQLAlchemy (`onupdate=func.now()`).
    - `datyabase.sql` incluye `INSERT INTO usuario ...` con hashes `scrypt` para cuentas demo (no reproducidos en estos documentos por seguridad).
12. **Uso de `backend-log.txt` versionado:** el archivo de logs (`backend-log.txt`, 685 líneas) quedó incluido en el repositorio con errores históricos de conexión `ConnectionRefusedError` hacia MySQL.
13. **Credenciales/ejemplos sensibles:** `SwaggerConfig` y `.env.example` contienen contraseñas de ejemplo y `README.md` documenta credenciales demo; estos valores no se reproducen como credenciales reales en los manuales.
14. **Exportación de `departamento` fijo en frontend:** en `dashboard.js`, `resetForm()` y el submit fijan `departamento.value = "Oficina"` (campo oculto) y generan `titulo` automático si está vacío (`Caso de ${selectedArea}`).
15. **Funciones/referencias huérfanas en `dashboard.js`:** declara referencias DOM (`selectedTicketPath`, `departmentTree`, `ticketDetails`, `createCounter`) que no existen en `dashboard.html`, y una función `renderDepartmentTree()` vacía.
16. **Conexión del backend a MySQL mediante `root`:** en `docker-compose.yml`, el servicio `backend` sigue conectándose con `DB_USER=root` y `MYSQL_ROOT_PASSWORD`, sin separación de un usuario de aplicación con mínimos privilegios (pendiente para una fase posterior).

---

## 4. Pruebas y verificaciones realmente ejecutadas

- **Verificación de Git:** rama `mejora-bd-optimizacion-triggers-procedimientos`, commit `569e721f7ae159da426d2019938691f46aaf82a8`; rama `main` intacta en `fe55c28e43bf2e5db7c688aa9ec9cd75647d1810`.
- **Análisis sintáctico AST (Python):** todos los archivos `backend/**/*.py` fueron parseados con `ast.parse()` con **0 errores de sintaxis**.
- **Pruebas de integración backend + MySQL 8.4.13 (`tests/test_ticket_flow_integration.py`):** **18/18 pruebas aprobadas** contra `mysql:8.4.13` en contenedor Docker aislado (cierre atómico con `sp_cerrar_ticket`, concurrencia con `FOR UPDATE`, rollback ante errores `1644` e infraestructura, historial con `sp_obtener_historial_ticket`, `usuario_id = NULL` y respaldo ORM).
- **Pruebas de migraciones (`001`–`004`):** verificadas en `mysql:8.4.13` (instalación limpia, actualización persistente, reinicios idempotentes, bloqueo concurrente con `GET_LOCK`, detección de checksum alterado, recuperación tras fallo parcial y creación de vistas `vw_resumen_tickets` / `vw_historial_tickets`).
- **Benchmark sintético (`sql/05_datos_prueba_bench.sql`):** ejecutado con **2.000 tickets y 300 invitaciones**. Redujo los índices secundarios no únicos de **19 a 10**; varias consultas conservaron sus planes de ejecución y algunas presentaron tiempos ligeramente superiores en ese volumen sintético, por lo que no se afirman mejoras globales de latencia sin un volumen productivo mayor.
- **Pruebas de respaldo y restauración aislada (`scripts/`):** **10/10 escenarios aprobados** en `mysql:8.4.13` (`.ps1` en PowerShell y `.sh` en Git Bash): bloqueo `GET_LOCK`, verificación `.sha256`, rechazo de `soporte_db`, restauración en `soporte_db_restore_test`, validación determinista con `verify_restore.sql` e independencia entre bases.
- **No ejecutado en esta fase:** no se tomaron capturas de pantalla de la interfaz web en el Manual de Usuario.
