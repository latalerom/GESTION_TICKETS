from collections import defaultdict
from datetime import datetime, timedelta
import hashlib
import logging
import re
from secrets import token_urlsafe
import threading

from flask import current_app
from werkzeug.security import generate_password_hash

from models import PasswordResetToken, Usuario, db
from services.invitation_service import InvitationService
from services.mail_service import MailService

logger = logging.getLogger(__name__)


class RateLimitError(Exception):
    """Error lanzado cuando se supera el limite de solicitudes permitidas."""


class PasswordResetService:
    TOKEN_TTL_MINUTES = 30
    RATE_LIMIT_MAX = 3
    RATE_LIMIT_WINDOW = timedelta(minutes=15)
    EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

    def __init__(self, mail_service=None):
        self.mail_service = mail_service or MailService()
        self._lock = threading.Lock()
        self._ip_attempts = defaultdict(list)
        self._email_attempts = defaultdict(list)

    def normalize_email(self, email):
        return (email or "").strip().lower()

    def _prune_and_check(self, store, key, now):
        cutoff = now - self.RATE_LIMIT_WINDOW
        recent = [ts for ts in store[key] if ts > cutoff]
        store[key] = recent
        return len(recent) >= self.RATE_LIMIT_MAX

    def _record_rate_limit(self, email, client_ip, now):
        ip_key = (client_ip or "unknown").strip() or "unknown"
        with self._lock:
            if self._prune_and_check(self._ip_attempts, ip_key, now):
                raise RateLimitError(
                    "Has superado el limite de solicitudes permitido. Intenta nuevamente en 15 minutos."
                )
            if self._prune_and_check(self._email_attempts, email, now):
                raise RateLimitError(
                    "Has superado el limite de solicitudes permitido. Intenta nuevamente en 15 minutos."
                )
            self._ip_attempts[ip_key].append(now)
            self._email_attempts[email].append(now)

    def clear_rate_limits(self):
        with self._lock:
            self._ip_attempts.clear()
            self._email_attempts.clear()

    @staticmethod
    def hash_token(raw_token):
        return hashlib.sha256((raw_token or "").encode("utf-8")).hexdigest()

    def request_reset(self, email, client_ip=None):
        email = self.normalize_email(email)
        if not email or len(email) > 254 or not self.EMAIL_RE.match(email):
            raise ValueError("Debes ingresar un correo electronico valido")

        now = datetime.utcnow()
        self._record_rate_limit(email, client_ip, now)

        user = Usuario.query.filter_by(email=email).first()
        if user is None or not user.activo:
            return False

        raw_token = token_urlsafe(32)
        token_hash = self.hash_token(raw_token)

        # Invalida tokens activos previos solo cuando se emite un nuevo token valido.
        PasswordResetToken.query.filter_by(usuario_id=user.id, usado=False).update(
            {"usado": True, "usada_en": now}
        )

        record = PasswordResetToken(
            usuario_id=user.id,
            token_hash=token_hash,
            usado=False,
            creada_en=now,
            expira_en=now + timedelta(minutes=self.TOKEN_TTL_MINUTES),
            solicitada_ip=(client_ip or "")[:45] or None,
        )
        db.session.add(record)
        db.session.commit()

        app_url = (current_app.config.get("APP_URL") or "http://localhost:8081").rstrip("/")
        link = f"{app_url}/reset-password.html?token={raw_token}"
        sent = self.mail_service.send_password_reset_link(
            user.email, link, expires_minutes=self.TOKEN_TTL_MINUTES
        )
        if not sent:
            logger.warning(
                "No se pudo enviar correo de recuperacion para usuario_id=%s: %s",
                user.id,
                self.mail_service.last_error,
            )
        return sent

    def validate_token(self, raw_token):
        token_text = (raw_token or "").strip()
        if not token_text:
            return None

        token_hash = self.hash_token(token_text)
        record = PasswordResetToken.query.filter_by(token_hash=token_hash).first()
        now = datetime.utcnow()
        if (
            record is None
            or not record.is_available(now)
            or record.usuario is None
            or not record.usuario.activo
        ):
            return None

        return record

    def confirm_reset(self, raw_token, password, confirm_password=None):
        token_text = (raw_token or "").strip()
        if not token_text:
            raise ValueError("El enlace de recuperacion es invalido o ha expirado")

        if not confirm_password:
            raise ValueError("Debes confirmar la nueva contrasena")

        if password != confirm_password:
            raise ValueError("Las contrasenas no coinciden")

        InvitationService().validate_password(password)

        token_hash = self.hash_token(token_text)
        now = datetime.utcnow()

        try:
            record = (
                db.session.query(PasswordResetToken)
                .filter_by(token_hash=token_hash)
                .with_for_update()
                .first()
            )
            if (
                record is None
                or not record.is_available(now)
                or record.usuario is None
                or not record.usuario.activo
            ):
                db.session.rollback()
                raise ValueError("El enlace de recuperacion es invalido o ha expirado")

            record.usado = True
            record.usada_en = now
            record.usuario.password = generate_password_hash(password)

            PasswordResetToken.query.filter(
                PasswordResetToken.usuario_id == record.usuario_id,
                PasswordResetToken.id != record.id,
                PasswordResetToken.usado.is_(False),
            ).update({"usado": True, "usada_en": now})

            db.session.commit()
            return record.usuario
        except ValueError:
            raise
        except Exception:
            db.session.rollback()
            raise
