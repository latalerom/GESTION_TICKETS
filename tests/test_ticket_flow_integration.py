import os
import sys
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

import pymysql
from sqlalchemy.exc import OperationalError

BACKEND_DIR = Path(__file__).resolve().parent.parent / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app import create_app  # noqa: E402
from models import Ticket, TicketHistorial, Usuario, db  # noqa: E402
from services.ticket_event_broker import ticket_event_broker  # noqa: E402
from werkzeug.security import generate_password_hash  # noqa: E402


class TicketFlowIntegrationTestCase(unittest.TestCase):
    """Pruebas HTTP de integracion contra MySQL 8.4.13 para el flujo de tickets."""

    @classmethod
    def setUpClass(cls):
        cls.app = create_app()
        cls.app.config["TESTING"] = True

    def setUp(self):
        with self.app.app_context():
            db.session.remove()
            db.session.execute(db.text("SET FOREIGN_KEY_CHECKS = 0"))
            db.session.execute(db.text("TRUNCATE TABLE ticket_historial"))
            db.session.execute(db.text("TRUNCATE TABLE ticket"))
            db.session.execute(db.text("TRUNCATE TABLE invitacion_usuario"))
            db.session.execute(db.text("TRUNCATE TABLE usuario"))
            db.session.execute(db.text("SET FOREIGN_KEY_CHECKS = 1"))
            db.session.commit()

            self.admin = Usuario(
                nombre="Admin Test",
                email="admin.test@example.test",
                password=generate_password_hash("AdminPass123"),
                rol="admin",
                activo=True,
            )
            self.cliente = Usuario(
                nombre="Cliente Test",
                email="cliente.test@example.test",
                password=generate_password_hash("ClientePass123"),
                rol="cliente",
                activo=True,
            )
            self.otro_cliente = Usuario(
                nombre="Otro Cliente",
                email="otro.test@example.test",
                password=generate_password_hash("OtroPass123"),
                rol="cliente",
                activo=True,
            )
            db.session.add_all([self.admin, self.cliente, self.otro_cliente])
            db.session.commit()

            self.admin_id = self.admin.id
            self.cliente_id = self.cliente.id
            self.otro_cliente_id = self.otro_cliente.id

    def tearDown(self):
        with self.app.app_context():
            db.session.remove()

    def login_client(self, email, password):
        client = self.app.test_client()
        resp = client.post("/api/login", json={"email": email, "password": password})
        self.assertEqual(resp.status_code, 200, resp.get_data(as_text=True))
        return client

    def create_sample_ticket(self, client, titulo="Falla de red"):
        resp = client.post(
            "/api/tickets",
            json={
                "titulo": titulo,
                "descripcion": "Sin conexion en oficina",
                "tipo_ticket": "Acceso a sistemas",
                "area": "Nomina",
                "departamento": "Oficina",
            },
        )
        self.assertEqual(resp.status_code, 201, resp.get_data(as_text=True))
        return resp.get_json()

    def test_01_close_ticket_by_admin_success(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client)

        resp = admin_client.put(
            f"/api/tickets/{ticket['id']}",
            json={"estado": "resuelto", "solucion_cierre": "Se reinicio el puerto de red"},
        )
        self.assertEqual(resp.status_code, 200, resp.get_data(as_text=True))
        data = resp.get_json()
        self.assertEqual(data["estado"], "resuelto")
        self.assertEqual(data["solucion_cierre"], "Se reinicio el puerto de red")
        self.assertEqual(data["cerrado_por_id"], self.admin_id)
        self.assertIsNotNone(data["cerrado_en"])

    def test_02_close_ticket_empty_solution_returns_400(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)

        resp = admin_client.put(
            f"/api/tickets/{ticket['id']}",
            json={"estado": "resuelto", "solucion_cierre": "   "},
        )
        self.assertEqual(resp.status_code, 400)
        self.assertIn("solucion", resp.get_json()["error"].lower())

        with self.app.app_context():
            t = Ticket.query.get(ticket["id"])
            self.assertEqual(t.estado, "pendiente")

    def test_03_close_ticket_by_non_admin_returns_403(self):
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client)

        resp = cli_client.put(
            f"/api/tickets/{ticket['id']}",
            json={"estado": "resuelto", "solucion_cierre": "Intento cliente"},
        )
        self.assertEqual(resp.status_code, 403)

    def test_04_close_nonexistent_ticket_returns_404(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        resp = admin_client.put(
            "/api/tickets/999999",
            json={"estado": "resuelto", "solucion_cierre": "No existe"},
        )
        self.assertEqual(resp.status_code, 404)

    def test_05_close_already_resolved_ticket_returns_403(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)

        r1 = admin_client.put(
            f"/api/tickets/{ticket['id']}",
            json={"estado": "resuelto", "solucion_cierre": "Primer cierre"},
        )
        self.assertEqual(r1.status_code, 200)

        r2 = admin_client.put(
            f"/api/tickets/{ticket['id']}",
            json={"estado": "resuelto", "solucion_cierre": "Segundo cierre"},
        )
        self.assertEqual(r2.status_code, 403)

    def test_06_close_with_other_permitted_fields(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client)

        resp = admin_client.put(
            f"/api/tickets/{ticket['id']}",
            json={
                "titulo": "Falla de red corregida",
                "prioridad": "alta",
                "asignado_a_id": self.admin_id,
                "estado": "resuelto",
                "solucion_cierre": "Cable reemplazado",
            },
        )
        self.assertEqual(resp.status_code, 200, resp.get_data(as_text=True))
        data = resp.get_json()
        self.assertEqual(data["titulo"], "Falla de red corregida")
        self.assertEqual(data["prioridad"], "alta")
        self.assertEqual(data["asignado_a_id"], self.admin_id)
        self.assertEqual(data["estado"], "resuelto")
        self.assertEqual(data["solucion_cierre"], "Cable reemplazado")

    def test_07_unique_history_entries_per_changed_field(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)

        resp = admin_client.put(
            f"/api/tickets/{ticket['id']}",
            json={"prioridad": "critica", "estado": "resuelto", "solucion_cierre": "Resuelto OK"},
        )
        self.assertEqual(resp.status_code, 200)

        hist_resp = admin_client.get(f"/api/tickets/{ticket['id']}/history")
        self.assertEqual(hist_resp.status_code, 200)
        history = hist_resp.get_json()
        updated_fields = [h["campo"] for h in history if h["accion"] == "actualizado"]
        self.assertEqual(len(updated_fields), len(set(updated_fields)), f"Campos duplicados: {updated_fields}")
        for expected_field in ("prioridad", "estado", "cerrado_en", "cerrado_por_id", "solucion_cierre"):
            self.assertIn(expected_field, updated_fields)

    def test_08_failure_during_close_rolls_back_atomically(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)

        prev_prop = self.app.config.get("PROPAGATE_EXCEPTIONS")
        self.app.config["PROPAGATE_EXCEPTIONS"] = False
        try:
            with patch("services.ticket_service.TicketService.add_history", side_effect=RuntimeError("Fallo simulado historial")):
                resp = admin_client.put(
                    f"/api/tickets/{ticket['id']}",
                    json={"titulo": "No debe persistir", "estado": "resuelto", "solucion_cierre": "Tampoco debe persistir"},
                )
                self.assertEqual(resp.status_code, 500)
        finally:
            self.app.config["PROPAGATE_EXCEPTIONS"] = prev_prop

        with self.app.app_context():
            t = Ticket.query.get(ticket["id"])
            self.assertEqual(t.estado, "pendiente")
            self.assertEqual(t.titulo, "Falla de red")
            self.assertIsNone(t.cerrado_en)
            self.assertIsNone(t.solucion_cierre)
            hist_count = TicketHistorial.query.filter_by(ticket_id=ticket["id"]).count()
            self.assertEqual(hist_count, 1)  # Solo el registro 'creado'

    def test_09_concurrent_close_requests_only_one_succeeds(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)
        tid = ticket["id"]

        results = []
        barrier = threading.Barrier(2)

        def close_worker(idx):
            c = self.login_client("admin.test@example.test", "AdminPass123")
            barrier.wait(timeout=10)
            r = c.put(
                f"/api/tickets/{tid}",
                json={"estado": "resuelto", "solucion_cierre": f"Solucion hilo {idx}"},
            )
            results.append((r.status_code, r.get_json()))

        t1 = threading.Thread(target=close_worker, args=(1,))
        t2 = threading.Thread(target=close_worker, args=(2,))
        t1.start()
        t2.start()
        t1.join(timeout=20)
        t2.join(timeout=20)

        codes = sorted(r[0] for r in results)
        self.assertEqual(codes, [200, 403], f"Resultados inesperados en concurrencia: {results}")

        with self.app.app_context():
            hist_estados = TicketHistorial.query.filter_by(
                ticket_id=tid, accion="actualizado", campo="estado"
            ).count()
            self.assertEqual(hist_estados, 1)

    def test_10_sse_and_smtp_not_duplicated_on_close(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client)

        published = []
        original_publish = ticket_event_broker.publish

        def spy_publish(event_name, payload):
            published.append((event_name, payload.get("action")))
            return original_publish(event_name, payload)

        with patch.object(ticket_event_broker, "publish", side_effect=spy_publish), patch(
            "services.mail_service.MailService.send_ticket_status_change", return_value=True
        ) as mock_mail:
            resp = admin_client.put(
                f"/api/tickets/{ticket['id']}",
                json={"estado": "resuelto", "solucion_cierre": "Cerrado con notificacion"},
            )
            self.assertEqual(resp.status_code, 200)
            self.assertEqual(mock_mail.call_count, 1)

        event_names = [e[0] for e in published]
        self.assertEqual(event_names.count("ticket_updated"), 1)
        self.assertEqual(event_names.count("ticket_status_changed"), 1)
        self.assertEqual(event_names.count("activity"), 2)  # ticket_status_changed + ticket_owner_notified

    def test_11_triggers_compatible_and_delete_blocked_after_close(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)
        r_close = admin_client.put(
            f"/api/tickets/{ticket['id']}",
            json={"estado": "resuelto", "solucion_cierre": "Cerrado para probar trigger"},
        )
        self.assertEqual(r_close.status_code, 200)

        r_del = admin_client.delete(f"/api/tickets/{ticket['id']}")
        self.assertEqual(r_del.status_code, 403)

    def test_12_infrastructure_error_non_1644_rolls_back_and_returns_500(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client)

        published = []
        original_execute = db.session.execute

        def failing_execute(statement, *args, **kwargs):
            if "CALL sp_cerrar_ticket" in str(statement):
                raise OperationalError(
                    "CALL sp_cerrar_ticket",
                    {},
                    pymysql.err.OperationalError(1213, "Deadlock found when trying to get lock"),
                )
            return original_execute(statement, *args, **kwargs)

        prev_prop = self.app.config.get("PROPAGATE_EXCEPTIONS")
        self.app.config["PROPAGATE_EXCEPTIONS"] = False
        try:
            with patch.object(db.session, "execute", side_effect=failing_execute), patch.object(
                ticket_event_broker, "publish", side_effect=lambda ev, p: published.append(ev)
            ), patch("services.mail_service.MailService.send_ticket_status_change") as mock_mail:
                resp = admin_client.put(
                    f"/api/tickets/{ticket['id']}",
                    json={
                        "titulo": "Cambio previo que debe revertirse",
                        "estado": "resuelto",
                        "solucion_cierre": "Cierre interrumpido por deadlock",
                    },
                )
                self.assertEqual(resp.status_code, 500)
                self.assertEqual(mock_mail.call_count, 0)
        finally:
            self.app.config["PROPAGATE_EXCEPTIONS"] = prev_prop

        self.assertEqual(published, [])
        with self.app.app_context():
            t = Ticket.query.get(ticket["id"])
            self.assertEqual(t.estado, "pendiente")
            self.assertEqual(t.titulo, "Falla de red")
            self.assertIsNone(t.cerrado_en)
            self.assertIsNone(t.solucion_cierre)
            hist_count = TicketHistorial.query.filter_by(ticket_id=ticket["id"]).count()
            self.assertEqual(hist_count, 1)  # Solo el registro 'creado'

    def test_13_unexpected_1644_message_rolls_back_and_returns_500(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client)

        published = []
        original_execute = db.session.execute

        def unexpected_1644_execute(statement, *args, **kwargs):
            if "CALL sp_cerrar_ticket" in str(statement):
                raise OperationalError(
                    "CALL sp_cerrar_ticket",
                    {},
                    pymysql.err.OperationalError(1644, "Error interno inesperado del procedimiento"),
                )
            return original_execute(statement, *args, **kwargs)

        prev_prop = self.app.config.get("PROPAGATE_EXCEPTIONS")
        self.app.config["PROPAGATE_EXCEPTIONS"] = False
        try:
            with patch.object(db.session, "execute", side_effect=unexpected_1644_execute), patch.object(
                ticket_event_broker, "publish", side_effect=lambda ev, p: published.append(ev)
            ), patch("services.mail_service.MailService.send_ticket_status_change") as mock_mail:
                resp = admin_client.put(
                    f"/api/tickets/{ticket['id']}",
                    json={
                        "titulo": "Cambio previo que debe revertirse",
                        "estado": "resuelto",
                        "solucion_cierre": "Cierre interrumpido por 1644 inesperado",
                    },
                )
                self.assertEqual(resp.status_code, 500)
                self.assertEqual(mock_mail.call_count, 0)
        finally:
            self.app.config["PROPAGATE_EXCEPTIONS"] = prev_prop

        self.assertEqual(published, [])
        with self.app.app_context():
            t = Ticket.query.get(ticket["id"])
            self.assertEqual(t.estado, "pendiente")
            self.assertEqual(t.titulo, "Falla de red")
            self.assertIsNone(t.cerrado_en)
            self.assertIsNone(t.solucion_cierre)
            hist_count = TicketHistorial.query.filter_by(ticket_id=ticket["id"]).count()
            self.assertEqual(hist_count, 1)

    def test_14_history_permissions_and_status_codes(self):
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        otro_client = self.login_client("otro.test@example.test", "OtroPass123")
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        anon_client = self.app.test_client()

        ticket = self.create_sample_ticket(cli_client)
        tid = ticket["id"]

        # Sin sesion -> 401
        self.assertEqual(anon_client.get(f"/api/tickets/{tid}/history").status_code, 401)
        # Ticket inexistente -> 404
        self.assertEqual(admin_client.get("/api/tickets/999999/history").status_code, 404)
        # Cliente ajeno -> 403
        self.assertEqual(otro_client.get(f"/api/tickets/{tid}/history").status_code, 403)
        # Cliente propietario -> 200
        self.assertEqual(cli_client.get(f"/api/tickets/{tid}/history").status_code, 200)
        # Admin -> 200
        self.assertEqual(admin_client.get(f"/api/tickets/{tid}/history").status_code, 200)

    def test_15_history_contract_json_detalle_and_iso_date(self):
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client, titulo="Detalle JSON test")

        resp = cli_client.get(f"/api/tickets/{ticket['id']}/history")
        self.assertEqual(resp.status_code, 200)
        rows = resp.get_json()
        self.assertEqual(len(rows), 1)
        row = rows[0]

        expected_keys = {
            "id", "ticket_id", "usuario_id", "usuario", "accion",
            "campo", "valor_anterior", "valor_nuevo", "detalle", "creado_en",
        }
        self.assertEqual(set(row.keys()), expected_keys)
        self.assertEqual(row["accion"], "creado")
        self.assertEqual(row["usuario"], "Cliente Test")
        self.assertIsInstance(row["detalle"], dict)
        self.assertEqual(row["detalle"]["titulo"], "Detalle JSON test")
        self.assertRegex(row["creado_en"], r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}")

    def test_16_history_left_join_with_null_usuario_and_desc_order(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        cli_client = self.login_client("cliente.test@example.test", "ClientePass123")
        ticket = self.create_sample_ticket(cli_client)
        tid = ticket["id"]

        # Admin actualiza y luego se elimina referencia de usuario en historial (simulando usuario borrado)
        r_upd = admin_client.put(f"/api/tickets/{tid}", json={"prioridad": "alta"})
        self.assertEqual(r_upd.status_code, 200)

        with self.app.app_context():
            db.session.execute(
                db.text("UPDATE ticket_historial SET usuario_id = NULL WHERE ticket_id = :tid AND accion = 'actualizado'"),
                {"tid": tid},
            )
            db.session.commit()

        resp = admin_client.get(f"/api/tickets/{tid}/history")
        self.assertEqual(resp.status_code, 200)
        rows = resp.get_json()
        self.assertEqual(len(rows), 2)
        self.assertGreater(rows[0]["id"], rows[1]["id"])
        self.assertIsNone(rows[0]["usuario_id"])
        self.assertIsNone(rows[0]["usuario"])

    def test_17_history_empty_and_consecutive_calls_no_sync_error(self):
        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)
        tid = ticket["id"]

        with self.app.app_context():
            db.session.execute(db.text("DELETE FROM ticket_historial WHERE ticket_id = :tid"), {"tid": tid})
            db.session.commit()

        # Llamadas consecutivas en la misma sesion / conexion
        for _ in range(3):
            r = admin_client.get(f"/api/tickets/{tid}/history")
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.get_json(), [])

        # Otra operacion ORM posterior en el mismo endpoint no debe fallar
        r_list = admin_client.get("/api/tickets")
        self.assertEqual(r_list.status_code, 200)

    def test_18_history_non_mysql_dialect_uses_orm_fallback(self):
        from services.ticket_service import TicketService

        admin_client = self.login_client("admin.test@example.test", "AdminPass123")
        ticket = self.create_sample_ticket(admin_client)
        tid = ticket["id"]

        with self.app.app_context():
            user = Usuario.query.get(self.admin_id)
            svc = TicketService()
            with patch.object(db.engine.dialect, "name", "sqlite"), patch.object(
                svc, "_list_history_via_procedure"
            ) as mock_sp:
                items = svc.list_history_for_user(tid, user)
                self.assertEqual(mock_sp.call_count, 0)
                self.assertEqual(len(items), 1)
                self.assertIsInstance(items[0], TicketHistorial)


if __name__ == "__main__":
    unittest.main(verbosity=2)
