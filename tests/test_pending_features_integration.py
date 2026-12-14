from datetime import datetime, timedelta
import hashlib
import re
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

BACKEND_DIR = Path(__file__).resolve().parent.parent / "backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app import create_app  # noqa: E402
from models import PasswordResetToken, TicketHistorial, Usuario, db  # noqa: E402
from werkzeug.security import generate_password_hash  # noqa: E402


class PendingFeaturesIntegrationTestCase(unittest.TestCase):
    """Pruebas de integracion en MySQL 8.4.13 para asignacion, historial y recuperacion."""

    @classmethod
    def setUpClass(cls):
        cls.app = create_app()
        cls.app.config["TESTING"] = True

    def setUp(self):
        with self.app.app_context():
            db.session.remove()
            db.session.execute(db.text("SET FOREIGN_KEY_CHECKS = 0"))
            db.session.execute(db.text("TRUNCATE TABLE password_reset_token"))
            db.session.execute(db.text("TRUNCATE TABLE ticket_historial"))
            db.session.execute(db.text("TRUNCATE TABLE ticket"))
            db.session.execute(db.text("TRUNCATE TABLE invitacion_usuario"))
            db.session.execute(db.text("TRUNCATE TABLE usuario"))
            db.session.execute(db.text("SET FOREIGN_KEY_CHECKS = 1"))
            db.session.commit()

            self.admin1 = Usuario(
                nombre="Admin Uno",
                email="admin1@example.test",
                password=generate_password_hash("AdminPass123"),
                rol="admin",
                activo=True,
            )
            self.admin2 = Usuario(
                nombre="Admin Dos",
                email="admin2@example.test",
                password=generate_password_hash("AdminPass456"),
                rol="admin",
                activo=True,
            )
            self.admin_inactivo = Usuario(
                nombre="Admin Inactivo",
                email="admin.inactivo@example.test",
                password=generate_password_hash("AdminPass789"),
                rol="admin",
                activo=False,
            )
            self.cliente = Usuario(
                nombre="Cliente Uno",
                email="cliente1@example.test",
                password=generate_password_hash("ClientePass123"),
                rol="cliente",
                activo=True,
            )
            self.otro_cliente = Usuario(
                nombre="Cliente Dos",
                email="cliente2@example.test",
                password=generate_password_hash("ClientePass456"),
                rol="cliente",
                activo=True,
            )
            db.session.add_all([self.admin1, self.admin2, self.admin_inactivo, self.cliente, self.otro_cliente])
            db.session.commit()

            self.admin1_id = self.admin1.id
            self.admin2_id = self.admin2.id
            self.admin_inactivo_id = self.admin_inactivo.id
            self.cliente_id = self.cliente.id
            self.otro_cliente_id = self.otro_cliente.id

        # Limpiar rate limits en memoria entre pruebas
        auth_view = self.app.view_functions["auth.request_password_reset"].__self__
        auth_view.password_reset_service.clear_rate_limits()

    def tearDown(self):
        with self.app.app_context():
            db.session.remove()

    def login_client(self, email, password):
        client = self.app.test_client()
        resp = client.post("/api/login", json={"email": email, "password": password})
        self.assertEqual(resp.status_code, 200, resp.get_data(as_text=True))
        return client

    def create_ticket(self, client, titulo="Caso de prueba"):
        resp = client.post(
            "/api/tickets",
            json={
                "titulo": titulo,
                "descripcion": "Detalle del caso de prueba",
                "tipo_ticket": "Redes",
                "area": "Sistemas",
                "departamento": "Oficina",
            },
        )
        self.assertEqual(resp.status_code, 201, resp.get_data(as_text=True))
        return resp.get_json()

    # --- MIGRACION 005 ---
    def test_01_migration_005_applied_and_table_exists(self):
        with self.app.app_context():
            row = db.session.execute(
                db.text(
                    "SELECT version, status FROM schema_migrations WHERE version = '005_recuperacion_contrasena'"
                )
            ).fetchone()
            self.assertIsNotNone(row)
            self.assertEqual(row[1], "applied")

    # --- ASIGNACION DE RESPONSABLES ---
    def test_02_assign_change_and_unassign_with_history(self):
        admin_client = self.login_client("admin1@example.test", "AdminPass123")
        cliente_client = self.login_client("cliente1@example.test", "ClientePass123")
        ticket = self.create_ticket(cliente_client)
        tid = ticket["id"]

        # Asignar a admin1
        r1 = admin_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": self.admin1_id})
        self.assertEqual(r1.status_code, 200, r1.get_data(as_text=True))
        self.assertEqual(r1.get_json()["asignado_a_id"], self.admin1_id)
        self.assertEqual(r1.get_json()["asignado_a"], "Admin Uno")

        # Cambiar a admin2
        r2 = admin_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": self.admin2_id})
        self.assertEqual(r2.status_code, 200, r2.get_data(as_text=True))
        self.assertEqual(r2.get_json()["asignado_a_id"], self.admin2_id)
        self.assertEqual(r2.get_json()["asignado_a"], "Admin Dos")

        # Desasignar con null explicito
        r3 = admin_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": None})
        self.assertEqual(r3.status_code, 200, r3.get_data(as_text=True))
        self.assertIsNone(r3.get_json()["asignado_a_id"])
        self.assertIsNone(r3.get_json()["asignado_a"])

        # Verificar historial
        hist = admin_client.get(f"/api/tickets/{tid}/history").get_json()
        assign_entries = [h for h in hist if h["campo"] == "asignado_a_id"]
        self.assertEqual(len(assign_entries), 3)

    def test_03_reject_invalid_assignees_and_unauthorized_user(self):
        admin_client = self.login_client("admin1@example.test", "AdminPass123")
        cliente_client = self.login_client("cliente1@example.test", "ClientePass123")
        ticket = self.create_ticket(cliente_client)
        tid = ticket["id"]

        # Cliente rechazado como responsable
        r_cli = admin_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": self.cliente_id})
        self.assertEqual(r_cli.status_code, 400)

        # Admin inactivo rechazado
        r_inact = admin_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": self.admin_inactivo_id})
        self.assertEqual(r_inact.status_code, 400)

        # Usuario inexistente rechazado
        r_none = admin_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": 999999})
        self.assertEqual(r_none.status_code, 400)

        # Cliente intentando asignar su propio ticket -> 403
        r_unauth = cliente_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": self.admin1_id})
        self.assertEqual(r_unauth.status_code, 403)

    # --- HISTORIAL DE CAMBIOS ---
    def test_04_history_permissions_null_user_and_404(self):
        admin_client = self.login_client("admin1@example.test", "AdminPass123")
        cliente_client = self.login_client("cliente1@example.test", "ClientePass123")
        otro_client = self.login_client("cliente2@example.test", "ClientePass456")

        ticket = self.create_ticket(cliente_client)
        tid = ticket["id"]
        admin_client.put(f"/api/tickets/{tid}", json={"asignado_a_id": self.admin1_id, "prioridad": "alta"})

        # Insertar entrada historica con usuario_id NULL
        with self.app.app_context():
            db.session.add(
                TicketHistorial(
                    ticket_id=tid,
                    usuario_id=None,
                    accion="actualizado",
                    campo="observacion",
                    valor_anterior=None,
                    valor_nuevo="Nota del sistema",
                    detalle={"origen": "sistema"},
                )
            )
            db.session.commit()

        # Propietario consulta -> 200 con multiples registros incluyendo usuario NULL
        r_owner = cliente_client.get(f"/api/tickets/{tid}/history")
        self.assertEqual(r_owner.status_code, 200)
        hist = r_owner.get_json()
        self.assertGreaterEqual(len(hist), 4)
        self.assertTrue(any(item["usuario_id"] is None and item["usuario"] is None for item in hist))

        # Otro cliente -> 403
        self.assertEqual(otro_client.get(f"/api/tickets/{tid}/history").status_code, 403)

        # Ticket inexistente -> 404
        self.assertEqual(admin_client.get("/api/tickets/999999/history").status_code, 404)

    # --- RECUPERACION DE CONTRASENA ---
    def test_05_password_reset_neutral_responses_and_hashed_token(self):
        client = self.app.test_client()
        captured_links = []

        def fake_send(email, link, expires_minutes=30):
            captured_links.append((email, link))
            return True

        with patch("services.mail_service.MailService.send_password_reset_link", side_effect=fake_send):
            r_exist = client.post(
                "/api/password-reset/request",
                json={"email": "cliente1@example.test"},
                environ_base={"REMOTE_ADDR": "10.0.0.1"},
            )
            r_missing = client.post(
                "/api/password-reset/request",
                json={"email": "noexiste@example.test"},
                environ_base={"REMOTE_ADDR": "10.0.0.2"},
            )

        self.assertEqual(r_exist.status_code, 200)
        self.assertEqual(r_missing.status_code, 200)
        self.assertEqual(r_exist.get_json(), r_missing.get_json())
        self.assertEqual(len(captured_links), 1)

        raw_token = captured_links[0][1].split("token=")[1]
        expected_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()

        with self.app.app_context():
            rec = PasswordResetToken.query.filter_by(usuario_id=self.cliente_id).first()
            self.assertIsNotNone(rec)
            self.assertEqual(rec.token_hash, expected_hash)
            self.assertNotEqual(rec.token_hash, raw_token)
            self.assertFalse(rec.usado)

    def test_06_password_reset_valid_confirm_single_use_and_login(self):
        client = self.app.test_client()
        captured = []

        with patch(
            "services.mail_service.MailService.send_password_reset_link",
            side_effect=lambda e, l, expires_minutes=30: captured.append(l) or True,
        ):
            client.post(
                "/api/password-reset/request",
                json={"email": "cliente1@example.test"},
                environ_base={"REMOTE_ADDR": "10.0.0.10"},
            )
            # Emitir un segundo token debe invalidar el primero
            client.post(
                "/api/password-reset/request",
                json={"email": "cliente1@example.test"},
                environ_base={"REMOTE_ADDR": "10.0.0.10"},
            )

        token_old = captured[0].split("token=")[1]
        token_new = captured[1].split("token=")[1]

        self.assertEqual(client.get(f"/api/password-reset/{token_old}").status_code, 400)
        self.assertEqual(client.get(f"/api/password-reset/{token_new}").status_code, 200)
        self.assertEqual(client.get("/api/password-reset/token-inventado-xyz").status_code, 400)

        r_confirm = client.post(
            "/api/password-reset/confirm",
            json={
                "token": token_new,
                "password": "NuevaClave2026",
                "confirm_password": "NuevaClave2026",
            },
        )
        self.assertEqual(r_confirm.status_code, 200, r_confirm.get_data(as_text=True))

        # Reutilizar token -> 400
        r_reuse = client.post(
            "/api/password-reset/confirm",
            json={
                "token": token_new,
                "password": "OtraClave2026",
                "confirm_password": "OtraClave2026",
            },
        )
        self.assertEqual(r_reuse.status_code, 400)

        # Login con clave anterior rechazado, con nueva clave exitoso
        self.assertEqual(
            client.post("/api/login", json={"email": "cliente1@example.test", "password": "ClientePass123"}).status_code,
            401,
        )
        self.assertEqual(
            client.post("/api/login", json={"email": "cliente1@example.test", "password": "NuevaClave2026"}).status_code,
            200,
        )

    def test_07_password_reset_expired_token_rejected(self):
        client = self.app.test_client()
        captured = []

        with patch(
            "services.mail_service.MailService.send_password_reset_link",
            side_effect=lambda e, l, expires_minutes=30: captured.append(l) or True,
        ):
            client.post(
                "/api/password-reset/request",
                json={"email": "cliente1@example.test"},
                environ_base={"REMOTE_ADDR": "10.0.0.20"},
            )

        token = captured[0].split("token=")[1]
        with self.app.app_context():
            rec = PasswordResetToken.query.filter_by(usuario_id=self.cliente_id).first()
            rec.creada_en = datetime.utcnow() - timedelta(minutes=45)
            rec.expira_en = datetime.utcnow() - timedelta(minutes=15)
            db.session.commit()

        self.assertEqual(client.get(f"/api/password-reset/{token}").status_code, 400)
        self.assertEqual(
            client.post(
                "/api/password-reset/confirm",
                json={"token": token, "password": "NuevaClave2026", "confirm_password": "NuevaClave2026"},
            ).status_code,
            400,
        )

    def test_08_rate_limits_independent_by_email_and_ip(self):
        client = self.app.test_client()
        captured = []

        with patch(
            "services.mail_service.MailService.send_password_reset_link",
            side_effect=lambda e, l, expires_minutes=30: captured.append(l) or True,
        ):
            # 3 solicitudes para mismo correo desde IPs distintas -> 4ta rechazada (limite por correo)
            for i in range(3):
                r = client.post(
                    "/api/password-reset/request",
                    json={"email": "cliente1@example.test"},
                    environ_base={"REMOTE_ADDR": f"10.1.0.{i+1}"},
                )
                self.assertEqual(r.status_code, 200)

            r_email_limit = client.post(
                "/api/password-reset/request",
                json={"email": "cliente1@example.test"},
                environ_base={"REMOTE_ADDR": "10.1.0.99"},
            )
            self.assertEqual(r_email_limit.status_code, 429)

            # El token previamente emitido para cliente1 sigue siendo valido (no bloqueado por el 429)
            last_token = captured[-1].split("token=")[1]
            self.assertEqual(client.get(f"/api/password-reset/{last_token}").status_code, 200)

            # 3 solicitudes desde misma IP para correos distintos -> 4ta rechazada (limite por IP)
            for i in range(3):
                r = client.post(
                    "/api/password-reset/request",
                    json={"email": f"otro{i}@example.test"},
                    environ_base={"REMOTE_ADDR": "10.2.0.50"},
                )
                self.assertEqual(r.status_code, 200)

            # Intentar evadir limite con X-Real-IP y X-Forwarded-For falsificados desde IP no confiable
            r_ip_limit = client.post(
                "/api/password-reset/request",
                json={"email": "cliente2@example.test"},
                environ_base={"REMOTE_ADDR": "10.2.0.50"},
                headers={"X-Real-IP": "198.51.100.10", "X-Forwarded-For": "203.0.113.99"},
            )
            self.assertEqual(r_ip_limit.status_code, 429)

            # Pero cliente2 desde otra IP NO queda bloqueado por el abuso de 10.2.0.50
            r_other_ip = client.post(
                "/api/password-reset/request",
                json={"email": "cliente2@example.test"},
                environ_base={"REMOTE_ADDR": "10.2.0.51"},
            )
            self.assertEqual(r_other_ip.status_code, 200)

            # Desde un proxy confiable configurado, si se respeta X-Real-IP valido
            prev_trusted = self.app.config.get("TRUSTED_PROXY_IPS", "")
            self.app.config["TRUSTED_PROXY_IPS"] = "172.20.0.10"
            try:
                for i in range(3):
                    r = client.post(
                        "/api/password-reset/request",
                        json={"email": f"proxy{i}@example.test"},
                        environ_base={"REMOTE_ADDR": "172.20.0.10"},
                        headers={"X-Real-IP": f"198.51.100.{i+1}"},
                    )
                    self.assertEqual(r.status_code, 200)
                r_proxy_4th = client.post(
                    "/api/password-reset/request",
                    json={"email": "proxy_extra@example.test"},
                    environ_base={"REMOTE_ADDR": "172.20.0.10"},
                    headers={"X-Real-IP": "198.51.100.1"},
                )
                self.assertEqual(r_proxy_4th.status_code, 200)
            finally:
                self.app.config["TRUSTED_PROXY_IPS"] = prev_trusted

    def test_09_concurrent_confirm_reset_only_one_succeeds(self):
        import threading

        client = self.app.test_client()
        captured = []
        with patch(
            "services.mail_service.MailService.send_password_reset_link",
            side_effect=lambda e, l, expires_minutes=30: captured.append(l) or True,
        ):
            r = client.post(
                "/api/password-reset/request",
                json={"email": "cliente1@example.test"},
                environ_base={"REMOTE_ADDR": "10.3.0.1"},
            )
            self.assertEqual(r.status_code, 200)

        raw_token = captured[0].split("token=")[1]
        barrier = threading.Barrier(2)
        statuses = []
        lock = threading.Lock()

        def worker(new_password):
            with self.app.app_context():
                c = self.app.test_client()
                barrier.wait(timeout=10)
                resp = c.post(
                    "/api/password-reset/confirm",
                    json={
                        "token": raw_token,
                        "password": new_password,
                        "confirm_password": new_password,
                    },
                )
                with lock:
                    statuses.append(resp.status_code)

        t1 = threading.Thread(target=worker, args=("ClaveConcurr1",))
        t2 = threading.Thread(target=worker, args=("ClaveConcurr2",))
        t1.start()
        t2.start()
        t1.join(timeout=15)
        t2.join(timeout=15)

        self.assertEqual(sorted(statuses), [200, 400], f"Expected [200, 400], got {statuses}")

    def test_10_confirm_password_required_and_must_match_without_consuming_token(self):
        client = self.app.test_client()
        captured = []
        with patch(
            "services.mail_service.MailService.send_password_reset_link",
            side_effect=lambda e, l, expires_minutes=30: captured.append(l) or True,
        ):
            r = client.post(
                "/api/password-reset/request",
                json={"email": "cliente1@example.test"},
                environ_base={"REMOTE_ADDR": "10.4.0.1"},
            )
            self.assertEqual(r.status_code, 200)

        raw_token = captured[0].split("token=")[1]

        # Omitir confirm_password -> 400 y token sigue valido
        r_missing = client.post(
            "/api/password-reset/confirm",
            json={"token": raw_token, "password": "ValidPassword2026"},
        )
        self.assertEqual(r_missing.status_code, 400)
        self.assertEqual(client.get(f"/api/password-reset/{raw_token}").status_code, 200)

        # Enviar confirm_password distinto -> 400 y token sigue valido
        r_mismatch = client.post(
            "/api/password-reset/confirm",
            json={
                "token": raw_token,
                "password": "ValidPassword2026",
                "confirm_password": "OtraPassword2026",
            },
        )
        self.assertEqual(r_mismatch.status_code, 400)
        self.assertEqual(client.get(f"/api/password-reset/{raw_token}").status_code, 200)

        # Confirmacion correcta -> 200 y token queda consumido
        r_ok = client.post(
            "/api/password-reset/confirm",
            json={
                "token": raw_token,
                "password": "ValidPassword2026",
                "confirm_password": "ValidPassword2026",
            },
        )
        self.assertEqual(r_ok.status_code, 200)
        self.assertEqual(client.get(f"/api/password-reset/{raw_token}").status_code, 400)


if __name__ == "__main__":
    unittest.main(verbosity=2)
