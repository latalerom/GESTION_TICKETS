# Informe de Auditoría Técnica — Sistema Gestión de Tickets / TicketFlow

- **Repositorio:** `https://github.com/latalerom/GESTION_TICKETS`
- **Rama verificada:** `main`
- **Commit verificado:** `fe55c28e43bf2e5db7c688aa9ec9cd75647d1810`
- **Fecha del commit:** `2026-10-28 02:16:38 -0500`
- **Mensaje del commit:** `change deploy for docker`
- **Fecha de auditoría:** `2026-12-12`
- **Estado del árbol de trabajo:** limpio al iniciar la auditoría (`git status --short` sin modificaciones).

> **Alcance y principio de fidelidad:** Este informe y los manuales asociados documentan únicamente el código, configuración y documentación presentes en el commit indicado. No se modificó ningún archivo fuente, de configuración ni dependencia del proyecto.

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
| Pruebas automatizadas | Fuera de alcance | No existen carpetas ni archivos de pruebas (`tests/`, `pytest`, `unittest`) | Ninguna prueba automatizada presente en el repositorio. |
| Respaldo y restauración de BD | Fuera de alcance | No existen scripts de backup/restore | Solo existe persistencia mediante volumen Docker `mysql_data`. |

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

---

## 4. Pruebas y verificaciones realmente ejecutadas

- **Verificación de Git:** `git branch -a`, `git log -n 5`, `git status --short` — confirmó rama `main`, commit `fe55c28e43bf2e5db7c688aa9ec9cd75647d1810`, árbol limpio.
- **Análisis sintáctico AST (Python):** todos los archivos `backend/**/*.py` (16 archivos) fueron parseados con `ast.parse()` con **0 errores de sintaxis**.
- **Inventario estático automatizado:** extracción y contraste de rutas `add_url_rule`, variables de entorno `os.environ.get` / `docker-compose.yml`, clases y métodos.
- **No ejecutado en esta sesión:** no se levantaron contenedores Docker (`docker ps` falló por falta de acceso al daemon Docker en el entorno de ejecución), no se ejecutaron llamadas HTTP en vivo, no se probaron flujos SMTP ni se tomaron capturas de pantalla reales de la interfaz. Por ello, los espacios de captura en el Manual de Usuario se dejan claramente identificados para inserción posterior.
