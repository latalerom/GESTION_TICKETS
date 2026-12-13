from pathlib import Path

import logging

from flask import Flask, jsonify, send_from_directory

from config import Config
from controllers.auth_controller import auth_bp
from controllers.ticket_controller import ticket_bp
from models import db
from services.database_seeder import DatabaseSeeder
from services.migration_service import MigrationService
from services.schema_service import SchemaService
from swagger.swagger_config import SwaggerConfig

FRONTEND_DIR = Path(__file__).resolve().parent.parent / "frontend"


class ApplicationFactory:
    def __init__(self, config_class=Config, frontend_dir=FRONTEND_DIR):
        self.config_class = config_class
        self.frontend_dir = frontend_dir

    def create(self):
        app = Flask(__name__)
        app.config.from_object(self.config_class)

        db.init_app(app)
        SwaggerConfig.init_app(app)

        self.register_blueprints(app)
        self.register_error_handlers(app)
        self.register_frontend_routes(app)
        self.initialize_database(app)

        return app

    def register_blueprints(self, app):
        app.register_blueprint(auth_bp)
        app.register_blueprint(ticket_bp)

    def register_error_handlers(self, app):
        @app.errorhandler(404)
        def not_found(error):
            return jsonify({"error": "Recurso no encontrado"}), 404

        @app.errorhandler(500)
        def internal_error(error):
            app.logger.exception("Error interno no controlado")
            return jsonify({"error": "Ocurrio un error inesperado"}), 500

    def register_frontend_routes(self, app):
        @app.route("/")
        def index():
            return send_from_directory(self.frontend_dir, "index.html")

        @app.route("/<path:filename>")
        def frontend(filename):
            return send_from_directory(self.frontend_dir, filename)

    def initialize_database(self, app):
        with app.app_context():
            migration_service = MigrationService()

            def run_init(raw_conn):
                db.create_all()
                SchemaService().sync()
                migration_service.apply_pending(raw_conn=raw_conn)
                DatabaseSeeder().seed()

            migration_service.run_serialized(run_init)


def create_app():
    return ApplicationFactory().create()


app = create_app()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    app.run(host="0.0.0.0", port=5000, debug=app.config["DEBUG"])
