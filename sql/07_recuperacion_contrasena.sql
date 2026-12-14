-- =============================================================================
-- Migracion 005: tabla de tokens de recuperacion de contrasena
-- Almacena unicamente el hash SHA-256 del token (nunca el token en texto plano).
-- =============================================================================

CREATE TABLE IF NOT EXISTS password_reset_token (
    id INT NOT NULL AUTO_INCREMENT,
    usuario_id INT NOT NULL,
    token_hash CHAR(64) NOT NULL,
    usado BOOLEAN NOT NULL DEFAULT FALSE,
    creada_en DATETIME NOT NULL,
    expira_en DATETIME NOT NULL,
    usada_en DATETIME NULL,
    solicitada_ip VARCHAR(45) NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_password_reset_token_hash (token_hash),
    KEY ix_password_reset_token_usuario_id (usuario_id),
    KEY ix_password_reset_token_expira_en (expira_en),
    CONSTRAINT fk_password_reset_token_usuario
        FOREIGN KEY (usuario_id) REFERENCES usuario (id)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT chk_password_reset_token_expira_despues_creada
        CHECK (expira_en > creada_en),
    CONSTRAINT chk_password_reset_token_usado_con_fecha
        CHECK (usado = FALSE OR usada_en IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
