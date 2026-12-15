from flask_sqlalchemy import SQLAlchemy
from sqlalchemy import CheckConstraint, Enum, UniqueConstraint, text
from sqlalchemy.dialects.mysql import LONGTEXT
from sqlalchemy.sql import func

db = SQLAlchemy()

USER_ROLE = Enum("admin", "cliente", name="user_role")
TICKET_STATUS = Enum("pendiente", "proceso", "resuelto", name="ticket_status")
TICKET_PRIORITY = Enum("baja", "media", "alta", "critica", name="ticket_priority")
HISTORY_ACTION = Enum("creado", "actualizado", "eliminado", name="history_action")


class Usuario(db.Model):
    __table_args__ = (
        UniqueConstraint("email", name="uq_usuario_email"),
        CheckConstraint("TRIM(email) <> ''", name="chk_usuario_email_not_empty"),
        CheckConstraint("nombre IS NULL OR TRIM(nombre) <> ''", name="chk_usuario_nombre_not_empty"),
        CheckConstraint("telefono IS NULL OR TRIM(telefono) <> ''", name="chk_usuario_telefono_not_empty"),
        CheckConstraint("cargo IS NULL OR TRIM(cargo) <> ''", name="chk_usuario_cargo_not_empty"),
        CheckConstraint("rol IN ('admin', 'cliente')", name="chk_usuario_rol"),
        {"mysql_charset": "utf8mb4", "mysql_collate": "utf8mb4_unicode_ci"},
    )

    id = db.Column(db.Integer, primary_key=True)
    nombre = db.Column(db.String(100))
    email = db.Column(db.String(254), nullable=False)
    password = db.Column(db.String(255), nullable=False)
    rol = db.Column(USER_ROLE, nullable=False, default="cliente", server_default=text("'cliente'"), index=True)
    activo = db.Column(db.Boolean, nullable=False, default=True, server_default=text("1"))
    telefono = db.Column(db.String(30))
    cargo = db.Column(db.String(100))
    bio = db.Column(db.Text)
    foto_perfil = db.Column(LONGTEXT)
    creado_en = db.Column(db.DateTime, nullable=False, server_default=text("CURRENT_TIMESTAMP"))
    actualizado_en = db.Column(db.DateTime, nullable=False, server_default=text("CURRENT_TIMESTAMP"), onupdate=func.now())

    def to_dict(self):
        return {
            "id": self.id,
            "nombre": self.nombre,
            "email": self.email,
            "rol": self.rol,
            "activo": self.activo,
            "telefono": self.telefono,
            "cargo": self.cargo,
            "bio": self.bio,
            "foto_perfil": self.foto_perfil,
        }

    def is_admin(self):
        return self.rol == "admin"


class Ticket(db.Model):
    __table_args__ = (
        db.Index("ix_ticket_estado_prioridad_creado", "estado", "prioridad", "creado_en"),
        CheckConstraint("TRIM(titulo) <> ''", name="chk_ticket_titulo_not_empty"),
        CheckConstraint("TRIM(descripcion) <> ''", name="chk_ticket_descripcion_not_empty"),
        CheckConstraint("TRIM(tipo_ticket) <> ''", name="chk_ticket_tipo_not_empty"),
        CheckConstraint("TRIM(area) <> ''", name="chk_ticket_area_not_empty"),
        CheckConstraint("TRIM(departamento) <> ''", name="chk_ticket_departamento_not_empty"),
        CheckConstraint("estado IN ('pendiente', 'proceso', 'resuelto')", name="chk_ticket_estado"),
        CheckConstraint("prioridad IN ('baja', 'media', 'alta', 'critica')", name="chk_ticket_prioridad"),
        CheckConstraint(
            "estado <> 'resuelto' OR (cerrado_en IS NOT NULL AND solucion_cierre IS NOT NULL AND TRIM(solucion_cierre) <> '')",
            name="chk_ticket_resuelto_con_cierre",
        ),
        {"mysql_charset": "utf8mb4", "mysql_collate": "utf8mb4_unicode_ci"},
    )

    id = db.Column(db.Integer, primary_key=True)
    titulo = db.Column(db.String(200), nullable=False)
    descripcion = db.Column(db.Text, nullable=False)
    tipo_ticket = db.Column(db.String(100), nullable=False, default="General", server_default=text("'General'"))
    observacion = db.Column(db.Text)
    reportado_por = db.Column(db.String(100))
    area = db.Column(db.String(100), nullable=False, server_default=text("'Sin area'"))
    departamento = db.Column(db.String(100), nullable=False, server_default=text("'Sin departamento'"))
    prioridad = db.Column(TICKET_PRIORITY, nullable=False, default="media", server_default=text("'media'"))
    usuario_id = db.Column(
        db.Integer,
        db.ForeignKey("usuario.id", name="fk_ticket_usuario", onupdate="CASCADE", ondelete="RESTRICT"),
        nullable=False,
        index=True,
    )
    usuario = db.relationship("Usuario", foreign_keys=[usuario_id])
    asignado_a_id = db.Column(
        db.Integer,
        db.ForeignKey("usuario.id", name="fk_ticket_asignado_a", onupdate="CASCADE", ondelete="SET NULL"),
        index=True,
    )
    asignado_a = db.relationship("Usuario", foreign_keys=[asignado_a_id])
    estado = db.Column(TICKET_STATUS, nullable=False, default="pendiente", server_default=text("'pendiente'"))
    solucion_cierre = db.Column(db.Text)
    cerrado_por_id = db.Column(
        db.Integer,
        db.ForeignKey("usuario.id", name="fk_ticket_cerrado_por", onupdate="CASCADE", ondelete="SET NULL"),
        index=True,
    )
    cerrado_por = db.relationship("Usuario", foreign_keys=[cerrado_por_id])
    creado_en = db.Column(db.DateTime, nullable=False, server_default=text("CURRENT_TIMESTAMP"), index=True)
    actualizado_en = db.Column(db.DateTime, nullable=False, server_default=text("CURRENT_TIMESTAMP"), onupdate=func.now())
    cerrado_en = db.Column(db.DateTime)

    def to_dict(self):
        return {
            "id": self.id,
            "titulo": self.titulo,
            "descripcion": self.descripcion,
            "tipo_ticket": self.tipo_ticket,
            "observacion": self.observacion,
            "reportado_por": self.reportado_por,
            "area": self.area,
            "departamento": self.departamento,
            "prioridad": self.prioridad,
            "estado": self.estado,
            "solucion_cierre": self.solucion_cierre,
            "cerrado_por_id": self.cerrado_por_id,
            "cerrado_por": self.cerrado_por.nombre if self.cerrado_por else None,
            "usuario_id": self.usuario_id,
            "usuario": self.usuario.nombre if self.usuario else None,
            "asignado_a_id": self.asignado_a_id,
            "asignado_a": self.asignado_a.nombre if self.asignado_a else None,
            "creado_en": self.creado_en.isoformat() if self.creado_en else None,
            "actualizado_en": self.actualizado_en.isoformat() if self.actualizado_en else None,
            "cerrado_en": self.cerrado_en.isoformat() if self.cerrado_en else None,
        }

    def belongs_to(self, user):
        return user is not None and self.usuario_id == user.id


class TicketHistorial(db.Model):
    __tablename__ = "ticket_historial"
    __table_args__ = (
        CheckConstraint("accion IN ('creado', 'actualizado', 'eliminado')", name="chk_ticket_historial_accion"),
        CheckConstraint("campo IS NULL OR TRIM(campo) <> ''", name="chk_ticket_historial_campo_not_empty"),
        {"mysql_charset": "utf8mb4", "mysql_collate": "utf8mb4_unicode_ci"},
    )

    id = db.Column(db.Integer, primary_key=True)
    ticket_id = db.Column(
        db.Integer,
        db.ForeignKey("ticket.id", name="fk_ticket_historial_ticket", onupdate="CASCADE", ondelete="SET NULL"),
        index=True,
    )
    usuario_id = db.Column(
        db.Integer,
        db.ForeignKey("usuario.id", name="fk_ticket_historial_usuario", onupdate="CASCADE", ondelete="SET NULL"),
        index=True,
    )
    accion = db.Column(HISTORY_ACTION, nullable=False)
    campo = db.Column(db.String(100))
    valor_anterior = db.Column(db.Text)
    valor_nuevo = db.Column(db.Text)
    detalle = db.Column(db.JSON)
    creado_en = db.Column(db.DateTime, nullable=False, server_default=text("CURRENT_TIMESTAMP"))

    ticket = db.relationship("Ticket")
    usuario = db.relationship("Usuario")

    def to_dict(self):
        return {
            "id": self.id,
            "ticket_id": self.ticket_id,
            "usuario_id": self.usuario_id,
            "usuario": self.usuario.nombre if self.usuario else None,
            "accion": self.accion,
            "campo": self.campo,
            "valor_anterior": self.valor_anterior,
            "valor_nuevo": self.valor_nuevo,
            "detalle": self.detalle,
            "creado_en": self.creado_en.isoformat() if self.creado_en else None,
        }


class InvitacionUsuario(db.Model):
    __table_args__ = (
        UniqueConstraint("token", name="uq_invitacion_usuario_token"),
        db.Index("ix_invitacion_usuario_email_usada_expira", "email", "usada", "expira_en"),
        CheckConstraint("TRIM(email) <> ''", name="chk_invitacion_usuario_email_not_empty"),
        CheckConstraint("rol IN ('admin', 'cliente')", name="chk_invitacion_usuario_rol"),
        CheckConstraint("expira_en > creada_en", name="chk_invitacion_usuario_expira_despues_creada"),
        CheckConstraint("usada = false OR usada_en IS NOT NULL", name="chk_invitacion_usuario_usada_con_fecha"),
        {"mysql_charset": "utf8mb4", "mysql_collate": "utf8mb4_unicode_ci"},
    )

    id = db.Column(db.Integer, primary_key=True)
    email = db.Column(db.String(254), nullable=False)
    rol = db.Column(USER_ROLE, nullable=False, default="cliente", server_default=text("'cliente'"))
    token = db.Column(db.String(128), nullable=False)
    usada = db.Column(db.Boolean, nullable=False, default=False, server_default=text("0"))
    invitado_por_id = db.Column(
        db.Integer,
        db.ForeignKey("usuario.id", name="fk_invitacion_usuario_invitado_por", onupdate="CASCADE", ondelete="SET NULL"),
        index=True,
    )
    invitado_por = db.relationship("Usuario")
    creada_en = db.Column(db.DateTime, nullable=False)
    expira_en = db.Column(db.DateTime, nullable=False)
    usada_en = db.Column(db.DateTime)
    creada_ip = db.Column(db.String(45))

    def is_available(self, now):
        return not self.usada and self.expira_en >= now

    def to_dict(self):
        return {
            "id": self.id,
            "email": self.email,
            "rol": self.rol,
            "usada": self.usada,
            "invitado_por_id": self.invitado_por_id,
            "creada_en": self.creada_en.isoformat(),
            "expira_en": self.expira_en.isoformat(),
        }


class PasswordResetToken(db.Model):
    __tablename__ = "password_reset_token"
    __table_args__ = (
        UniqueConstraint("token_hash", name="uq_password_reset_token_hash"),
        CheckConstraint("expira_en > creada_en", name="chk_password_reset_token_expira_despues_creada"),
        CheckConstraint("usado = false OR usada_en IS NOT NULL", name="chk_password_reset_token_usado_con_fecha"),
        {"mysql_charset": "utf8mb4", "mysql_collate": "utf8mb4_unicode_ci"},
    )

    id = db.Column(db.Integer, primary_key=True)
    usuario_id = db.Column(
        db.Integer,
        db.ForeignKey("usuario.id", name="fk_password_reset_token_usuario", onupdate="CASCADE", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    usuario = db.relationship("Usuario")
    token_hash = db.Column(db.CHAR(64), nullable=False)
    usado = db.Column(db.Boolean, nullable=False, default=False, server_default=text("0"))
    creada_en = db.Column(db.DateTime, nullable=False)
    expira_en = db.Column(db.DateTime, nullable=False, index=True)
    usada_en = db.Column(db.DateTime)
    solicitada_ip = db.Column(db.String(45))

    def is_available(self, now):
        return not self.usado and self.expira_en >= now
