-- =============================================================================
-- scripts/verify_restore.sql
-- Validacion de integridad entre la base origen y la base restaurada aislada.
-- Solo lectura sobre ambas bases de datos (usa una tabla temporal de sesion).
--
-- Uso:
--   SET @src_db = 'soporte_db';
--   SET @dst_db = 'soporte_db_restore_test';
--   SOURCE scripts/verify_restore.sql;
-- =============================================================================

SET @src_db = COALESCE(NULLIF(@src_db, ''), 'soporte_db');
SET @dst_db = COALESCE(NULLIF(@dst_db, ''), 'soporte_db_restore_test');

-- Validacion defensiva de identificadores de esquema antes de SQL dinamico
SET @valid_src = (@src_db REGEXP '^[A-Za-z0-9_]+$');
SET @valid_dst = (@dst_db REGEXP '^[A-Za-z0-9_]+$');

DROP TEMPORARY TABLE IF EXISTS tmp_verify_results;
CREATE TEMPORARY TABLE tmp_verify_results (
    section VARCHAR(64) NOT NULL,
    item VARCHAR(128) NOT NULL,
    src_val TEXT NULL,
    dst_val TEXT NULL,
    status VARCHAR(16) NOT NULL
);

DELIMITER $$

DROP PROCEDURE IF EXISTS sp_tmp_verify_restore$$
CREATE PROCEDURE sp_tmp_verify_restore(IN p_src VARCHAR(64), IN p_dst VARCHAR(64))
BEGIN
    DECLARE v_mismatches INT DEFAULT 0;

    IF p_src NOT REGEXP '^[A-Za-z0-9_]+$' OR p_dst NOT REGEXP '^[A-Za-z0-9_]+$' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Nombre de base de datos invalido en verify_restore.sql';
    END IF;

    IF p_src = p_dst THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La base origen y destino no pueden ser iguales';
    END IF;

    -- 1. Conteos de filas por tabla (5 tablas)
    SET @sql_cnt = CONCAT(
        'INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status) ',
        'SELECT ''ROW_COUNT'', t.tbl, CAST(t.src_cnt AS CHAR), CAST(t.dst_cnt AS CHAR), ',
        'IF(t.src_cnt = t.dst_cnt, ''OK'', ''MISMATCH'') FROM (',
        'SELECT ''usuario'' AS tbl, (SELECT COUNT(*) FROM `', p_src, '`.`usuario`) AS src_cnt, (SELECT COUNT(*) FROM `', p_dst, '`.`usuario`) AS dst_cnt UNION ALL ',
        'SELECT ''ticket'', (SELECT COUNT(*) FROM `', p_src, '`.`ticket`), (SELECT COUNT(*) FROM `', p_dst, '`.`ticket`) UNION ALL ',
        'SELECT ''ticket_historial'', (SELECT COUNT(*) FROM `', p_src, '`.`ticket_historial`), (SELECT COUNT(*) FROM `', p_dst, '`.`ticket_historial`) UNION ALL ',
        'SELECT ''invitacion_usuario'', (SELECT COUNT(*) FROM `', p_src, '`.`invitacion_usuario`), (SELECT COUNT(*) FROM `', p_dst, '`.`invitacion_usuario`) UNION ALL ',
        'SELECT ''schema_migrations'', (SELECT COUNT(*) FROM `', p_src, '`.`schema_migrations`), (SELECT COUNT(*) FROM `', p_dst, '`.`schema_migrations`)',
        ') t'
    );
    PREPARE stmt_cnt FROM @sql_cnt;
    EXECUTE stmt_cnt;
    DEALLOCATE PREPARE stmt_cnt;

    -- 2. Comparacion determinista de datos (128-bit BIT_XOR de SHA2 por fila, NULL-safe y soporte binario/JSON)
    SET @sql_hash_usuario = CONCAT(
        'INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status) ',
        'SELECT ''DATA_HASH'', ''usuario'', s.h, d.h, IF(s.h = d.h, ''OK'', ''MISMATCH'') FROM ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(nombre, ''<N>''), COALESCE(email, ''<N>''), ',
        'COALESCE(password, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), COALESCE(CAST(activo AS CHAR), ''<N>''), ',
        'COALESCE(telefono, ''<N>''), COALESCE(cargo, ''<N>''), COALESCE(bio, ''<N>''), ',
        'COALESCE(SHA2(foto_perfil, 256), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(nombre, ''<N>''), COALESCE(email, ''<N>''), ',
        'COALESCE(password, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), COALESCE(CAST(activo AS CHAR), ''<N>''), ',
        'COALESCE(telefono, ''<N>''), COALESCE(cargo, ''<N>''), COALESCE(bio, ''<N>''), ',
        'COALESCE(SHA2(foto_perfil, 256), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_src, '`.`usuario`) s, ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(nombre, ''<N>''), COALESCE(email, ''<N>''), ',
        'COALESCE(password, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), COALESCE(CAST(activo AS CHAR), ''<N>''), ',
        'COALESCE(telefono, ''<N>''), COALESCE(cargo, ''<N>''), COALESCE(bio, ''<N>''), ',
        'COALESCE(SHA2(foto_perfil, 256), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(nombre, ''<N>''), COALESCE(email, ''<N>''), ',
        'COALESCE(password, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), COALESCE(CAST(activo AS CHAR), ''<N>''), ',
        'COALESCE(telefono, ''<N>''), COALESCE(cargo, ''<N>''), COALESCE(bio, ''<N>''), ',
        'COALESCE(SHA2(foto_perfil, 256), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_dst, '`.`usuario`) d'
    );
    PREPARE stmt_hu FROM @sql_hash_usuario;
    EXECUTE stmt_hu;
    DEALLOCATE PREPARE stmt_hu;

    SET @sql_hash_ticket = CONCAT(
        'INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status) ',
        'SELECT ''DATA_HASH'', ''ticket'', s.h, d.h, IF(s.h = d.h, ''OK'', ''MISMATCH'') FROM ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(titulo, ''<N>''), COALESCE(descripcion, ''<N>''), ',
        'COALESCE(tipo_ticket, ''<N>''), COALESCE(observacion, ''<N>''), COALESCE(reportado_por, ''<N>''), ',
        'COALESCE(area, ''<N>''), COALESCE(departamento, ''<N>''), COALESCE(CAST(prioridad AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(asignado_a_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(estado AS CHAR), ''<N>''), COALESCE(solucion_cierre, ''<N>''), ',
        'COALESCE(CAST(cerrado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(cerrado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(titulo, ''<N>''), COALESCE(descripcion, ''<N>''), ',
        'COALESCE(tipo_ticket, ''<N>''), COALESCE(observacion, ''<N>''), COALESCE(reportado_por, ''<N>''), ',
        'COALESCE(area, ''<N>''), COALESCE(departamento, ''<N>''), COALESCE(CAST(prioridad AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(asignado_a_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(estado AS CHAR), ''<N>''), COALESCE(solucion_cierre, ''<N>''), ',
        'COALESCE(CAST(cerrado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(cerrado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_src, '`.`ticket`) s, ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(titulo, ''<N>''), COALESCE(descripcion, ''<N>''), ',
        'COALESCE(tipo_ticket, ''<N>''), COALESCE(observacion, ''<N>''), COALESCE(reportado_por, ''<N>''), ',
        'COALESCE(area, ''<N>''), COALESCE(departamento, ''<N>''), COALESCE(CAST(prioridad AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(asignado_a_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(estado AS CHAR), ''<N>''), COALESCE(solucion_cierre, ''<N>''), ',
        'COALESCE(CAST(cerrado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(cerrado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(titulo, ''<N>''), COALESCE(descripcion, ''<N>''), ',
        'COALESCE(tipo_ticket, ''<N>''), COALESCE(observacion, ''<N>''), COALESCE(reportado_por, ''<N>''), ',
        'COALESCE(area, ''<N>''), COALESCE(departamento, ''<N>''), COALESCE(CAST(prioridad AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(asignado_a_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(estado AS CHAR), ''<N>''), COALESCE(solucion_cierre, ''<N>''), ',
        'COALESCE(CAST(cerrado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(actualizado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(cerrado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_dst, '`.`ticket`) d'
    );
    PREPARE stmt_ht FROM @sql_hash_ticket;
    EXECUTE stmt_ht;
    DEALLOCATE PREPARE stmt_ht;

    SET @sql_hash_hist = CONCAT(
        'INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status) ',
        'SELECT ''DATA_HASH'', ''ticket_historial'', s.h, d.h, IF(s.h = d.h, ''OK'', ''MISMATCH'') FROM ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(CAST(ticket_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(accion AS CHAR), ''<N>''), ',
        'COALESCE(campo, ''<N>''), COALESCE(valor_anterior, ''<N>''), COALESCE(valor_nuevo, ''<N>''), ',
        'COALESCE(CAST(detalle AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(CAST(ticket_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(accion AS CHAR), ''<N>''), ',
        'COALESCE(campo, ''<N>''), COALESCE(valor_anterior, ''<N>''), COALESCE(valor_nuevo, ''<N>''), ',
        'COALESCE(CAST(detalle AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_src, '`.`ticket_historial`) s, ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(CAST(ticket_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(accion AS CHAR), ''<N>''), ',
        'COALESCE(campo, ''<N>''), COALESCE(valor_anterior, ''<N>''), COALESCE(valor_nuevo, ''<N>''), ',
        'COALESCE(CAST(detalle AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(CAST(ticket_id AS CHAR), ''<N>''), ',
        'COALESCE(CAST(usuario_id AS CHAR), ''<N>''), COALESCE(CAST(accion AS CHAR), ''<N>''), ',
        'COALESCE(campo, ''<N>''), COALESCE(valor_anterior, ''<N>''), COALESCE(valor_nuevo, ''<N>''), ',
        'COALESCE(CAST(detalle AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creado_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_dst, '`.`ticket_historial`) d'
    );
    PREPARE stmt_hh FROM @sql_hash_hist;
    EXECUTE stmt_hh;
    DEALLOCATE PREPARE stmt_hh;

    SET @sql_hash_inv = CONCAT(
        'INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status) ',
        'SELECT ''DATA_HASH'', ''invitacion_usuario'', s.h, d.h, IF(s.h = d.h, ''OK'', ''MISMATCH'') FROM ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(email, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), ',
        'COALESCE(token, ''<N>''), COALESCE(CAST(usada AS CHAR), ''<N>''), ',
        'COALESCE(CAST(invitado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(expira_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(usada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(creada_ip, ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(email, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), ',
        'COALESCE(token, ''<N>''), COALESCE(CAST(usada AS CHAR), ''<N>''), ',
        'COALESCE(CAST(invitado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(expira_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(usada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(creada_ip, ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_src, '`.`invitacion_usuario`) s, ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(email, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), ',
        'COALESCE(token, ''<N>''), COALESCE(CAST(usada AS CHAR), ''<N>''), ',
        'COALESCE(CAST(invitado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(expira_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(usada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(creada_ip, ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(CAST(id AS CHAR), ''<N>''), COALESCE(email, ''<N>''), COALESCE(CAST(rol AS CHAR), ''<N>''), ',
        'COALESCE(token, ''<N>''), COALESCE(CAST(usada AS CHAR), ''<N>''), ',
        'COALESCE(CAST(invitado_por_id AS CHAR), ''<N>''), ',
        'COALESCE(DATE_FORMAT(creada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(expira_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(usada_en, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(creada_ip, ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_dst, '`.`invitacion_usuario`) d'
    );
    PREPARE stmt_hi FROM @sql_hash_inv;
    EXECUTE stmt_hi;
    DEALLOCATE PREPARE stmt_hi;

    SET @sql_hash_mig = CONCAT(
        'INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status) ',
        'SELECT ''DATA_HASH'', ''schema_migrations'', s.h, d.h, IF(s.h = d.h, ''OK'', ''MISMATCH'') FROM ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(version, ''<N>''), COALESCE(filename, ''<N>''), COALESCE(checksum, ''<N>''), ',
        'COALESCE(CAST(status AS CHAR), ''<N>''), COALESCE(error_message, ''<N>''), ',
        'COALESCE(DATE_FORMAT(applied_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(updated_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(version, ''<N>''), COALESCE(filename, ''<N>''), COALESCE(checksum, ''<N>''), ',
        'COALESCE(CAST(status AS CHAR), ''<N>''), COALESCE(error_message, ''<N>''), ',
        'COALESCE(DATE_FORMAT(applied_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(updated_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_src, '`.`schema_migrations`) s, ',
        '(SELECT CONCAT(COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(version, ''<N>''), COALESCE(filename, ''<N>''), COALESCE(checksum, ''<N>''), ',
        'COALESCE(CAST(status AS CHAR), ''<N>''), COALESCE(error_message, ''<N>''), ',
        'COALESCE(DATE_FORMAT(applied_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(updated_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 1, 16), 16, 10)), 0), '':'', ',
        'COALESCE(BIT_XOR(CONV(SUBSTR(SHA2(CONCAT_WS(''|'', ',
        'COALESCE(version, ''<N>''), COALESCE(filename, ''<N>''), COALESCE(checksum, ''<N>''), ',
        'COALESCE(CAST(status AS CHAR), ''<N>''), COALESCE(error_message, ''<N>''), ',
        'COALESCE(DATE_FORMAT(applied_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>''), ',
        'COALESCE(DATE_FORMAT(updated_at, ''%Y-%m-%d %H:%i:%s.%f''), ''<N>'')), 256), 17, 16), 16, 10)), 0)) AS h FROM `', p_dst, '`.`schema_migrations`) d'
    );
    PREPARE stmt_hm FROM @sql_hash_mig;
    EXECUTE stmt_hm;
    DEALLOCATE PREPARE stmt_hm;

    -- 3. Comparacion de indices (PK, UK, secundarios)
    INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status)
    SELECT
        'INDEXES',
        'statistics_diff_count',
        '0',
        CAST(COUNT(*) AS CHAR),
        IF(COUNT(*) = 0, 'OK', 'MISMATCH')
    FROM (
        SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, SEQ_IN_INDEX, COLUMN_NAME, INDEX_TYPE
        FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = p_src
        EXCEPT
        SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, SEQ_IN_INDEX, COLUMN_NAME, INDEX_TYPE
        FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = p_dst
        UNION ALL
        SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, SEQ_IN_INDEX, COLUMN_NAME, INDEX_TYPE
        FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = p_dst
        EXCEPT
        SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, SEQ_IN_INDEX, COLUMN_NAME, INDEX_TYPE
        FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = p_src
    ) idx_diff;

    -- 4. Comparacion de restricciones (PK, UK, FK, CHECK)
    INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status)
    SELECT
        'CONSTRAINTS',
        'table_constraints_diff_count',
        '0',
        CAST(COUNT(*) AS CHAR),
        IF(COUNT(*) = 0, 'OK', 'MISMATCH')
    FROM (
        SELECT TABLE_NAME, CONSTRAINT_NAME, CONSTRAINT_TYPE
        FROM information_schema.TABLE_CONSTRAINTS WHERE TABLE_SCHEMA = p_src
        EXCEPT
        SELECT TABLE_NAME, CONSTRAINT_NAME, CONSTRAINT_TYPE
        FROM information_schema.TABLE_CONSTRAINTS WHERE TABLE_SCHEMA = p_dst
        UNION ALL
        SELECT TABLE_NAME, CONSTRAINT_NAME, CONSTRAINT_TYPE
        FROM information_schema.TABLE_CONSTRAINTS WHERE TABLE_SCHEMA = p_dst
        EXCEPT
        SELECT TABLE_NAME, CONSTRAINT_NAME, CONSTRAINT_TYPE
        FROM information_schema.TABLE_CONSTRAINTS WHERE TABLE_SCHEMA = p_src
    ) tc_diff;

    INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status)
    SELECT
        'FOREIGN_KEYS',
        'referential_constraints_diff_count',
        '0',
        CAST(COUNT(*) AS CHAR),
        IF(COUNT(*) = 0, 'OK', 'MISMATCH')
    FROM (
        SELECT TABLE_NAME, CONSTRAINT_NAME, REFERENCED_TABLE_NAME, UPDATE_RULE, DELETE_RULE
        FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = p_src
        EXCEPT
        SELECT TABLE_NAME, CONSTRAINT_NAME, REFERENCED_TABLE_NAME, UPDATE_RULE, DELETE_RULE
        FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = p_dst
        UNION ALL
        SELECT TABLE_NAME, CONSTRAINT_NAME, REFERENCED_TABLE_NAME, UPDATE_RULE, DELETE_RULE
        FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = p_dst
        EXCEPT
        SELECT TABLE_NAME, CONSTRAINT_NAME, REFERENCED_TABLE_NAME, UPDATE_RULE, DELETE_RULE
        FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = p_src
    ) fk_diff;

    INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status)
    SELECT
        'CHECK_CONSTRAINTS',
        'check_constraints_diff_count',
        '0',
        CAST(COUNT(*) AS CHAR),
        IF(COUNT(*) = 0, 'OK', 'MISMATCH')
    FROM (
        SELECT tc.TABLE_NAME, cc.CONSTRAINT_NAME, cc.CHECK_CLAUSE
        FROM information_schema.CHECK_CONSTRAINTS cc
        JOIN information_schema.TABLE_CONSTRAINTS tc
          ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
        WHERE cc.CONSTRAINT_SCHEMA = p_src
        EXCEPT
        SELECT tc.TABLE_NAME, cc.CONSTRAINT_NAME, cc.CHECK_CLAUSE
        FROM information_schema.CHECK_CONSTRAINTS cc
        JOIN information_schema.TABLE_CONSTRAINTS tc
          ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
        WHERE cc.CONSTRAINT_SCHEMA = p_dst
        UNION ALL
        SELECT tc.TABLE_NAME, cc.CONSTRAINT_NAME, cc.CHECK_CLAUSE
        FROM information_schema.CHECK_CONSTRAINTS cc
        JOIN information_schema.TABLE_CONSTRAINTS tc
          ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
        WHERE cc.CONSTRAINT_SCHEMA = p_dst
        EXCEPT
        SELECT tc.TABLE_NAME, cc.CONSTRAINT_NAME, cc.CHECK_CLAUSE
        FROM information_schema.CHECK_CONSTRAINTS cc
        JOIN information_schema.TABLE_CONSTRAINTS tc
          ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
        WHERE cc.CONSTRAINT_SCHEMA = p_src
    ) chk_diff;

    -- 5. Procedimientos almacenados (3), Triggers (2), Vistas (2)
    INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status)
    SELECT
        'ROUTINE',
        r_name,
        SHA2(COALESCE(s_def, '<MISSING>'), 256),
        SHA2(COALESCE(d_def, '<MISSING>'), 256),
        IF(s_def IS NOT NULL AND d_def IS NOT NULL AND s_def = d_def, 'OK', 'MISMATCH')
    FROM (
        SELECT 'sp_resumen_tickets' AS r_name
        UNION ALL SELECT 'sp_obtener_historial_ticket'
        UNION ALL SELECT 'sp_cerrar_ticket'
    ) expected_r
    LEFT JOIN (
        SELECT ROUTINE_NAME, ROUTINE_DEFINITION AS s_def
        FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = p_src AND ROUTINE_TYPE = 'PROCEDURE'
    ) sr ON sr.ROUTINE_NAME = expected_r.r_name
    LEFT JOIN (
        SELECT ROUTINE_NAME, ROUTINE_DEFINITION AS d_def
        FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = p_dst AND ROUTINE_TYPE = 'PROCEDURE'
    ) dr ON dr.ROUTINE_NAME = expected_r.r_name;

    INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status)
    SELECT
        'TRIGGER',
        t_name,
        SHA2(COALESCE(s_def, '<MISSING>'), 256),
        SHA2(COALESCE(d_def, '<MISSING>'), 256),
        IF(s_def IS NOT NULL AND d_def IS NOT NULL AND s_def = d_def, 'OK', 'MISMATCH')
    FROM (
        SELECT 'trg_ticket_before_update_inmutable' AS t_name
        UNION ALL SELECT 'trg_ticket_before_delete_inmutable'
    ) expected_t
    LEFT JOIN (
        SELECT TRIGGER_NAME, CONCAT(ACTION_TIMING, ':', EVENT_MANIPULATION, ':', EVENT_OBJECT_TABLE, ':', ACTION_STATEMENT) AS s_def
        FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA = p_src
    ) st ON st.TRIGGER_NAME = expected_t.t_name
    LEFT JOIN (
        SELECT TRIGGER_NAME, CONCAT(ACTION_TIMING, ':', EVENT_MANIPULATION, ':', EVENT_OBJECT_TABLE, ':', ACTION_STATEMENT) AS d_def
        FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA = p_dst
    ) dt ON dt.TRIGGER_NAME = expected_t.t_name;

    INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status)
    SELECT
        'VIEW',
        v_name,
        SHA2(COALESCE(s_def, '<MISSING>'), 256),
        SHA2(COALESCE(d_def, '<MISSING>'), 256),
        IF(s_def IS NOT NULL AND d_def IS NOT NULL AND s_def = d_def, 'OK', 'MISMATCH')
    FROM (
        SELECT 'vw_resumen_tickets' AS v_name
        UNION ALL SELECT 'vw_historial_tickets'
    ) expected_v
    LEFT JOIN (
        SELECT TABLE_NAME, CONCAT(SECURITY_TYPE, ':', REPLACE(VIEW_DEFINITION, CONCAT('`', p_src, '`.'), '')) AS s_def
        FROM information_schema.VIEWS WHERE TABLE_SCHEMA = p_src
    ) sv ON sv.TABLE_NAME = expected_v.v_name
    LEFT JOIN (
        SELECT TABLE_NAME, CONCAT(SECURITY_TYPE, ':', REPLACE(VIEW_DEFINITION, CONCAT('`', p_dst, '`.'), '')) AS d_def
        FROM information_schema.VIEWS WHERE TABLE_SCHEMA = p_dst
    ) dv ON dv.TABLE_NAME = expected_v.v_name;

    -- 6. Checksums y estados de schema_migrations (001-004)
    SET @sql_mig_rows = CONCAT(
        'INSERT INTO tmp_verify_results (section, item, src_val, dst_val, status) ',
        'SELECT ''MIGRATION'', m.ver, CONCAT(COALESCE(s.status, ''<MISSING>''), '':'', COALESCE(s.checksum, '''')), ',
        'CONCAT(COALESCE(d.status, ''<MISSING>''), '':'', COALESCE(d.checksum, '''')), ',
        'IF(s.status = ''applied'' AND d.status = ''applied'' AND s.checksum = d.checksum, ''OK'', ''MISMATCH'') ',
        'FROM (SELECT ''001_optimizar_indices'' AS ver UNION ALL SELECT ''002_procedimientos_almacenados'' ',
        'UNION ALL SELECT ''003_triggers_inmutabilidad'' UNION ALL SELECT ''004_vistas_consulta'') m ',
        'LEFT JOIN `', p_src, '`.`schema_migrations` s ON s.version = m.ver ',
        'LEFT JOIN `', p_dst, '`.`schema_migrations` d ON d.version = m.ver'
    );
    PREPARE stmt_mr FROM @sql_mig_rows;
    EXECUTE stmt_mr;
    DEALLOCATE PREPARE stmt_mr;

    -- 7. CHECKSUM TABLE complementario
    SET @sql_chk_tbl = CONCAT(
        'CHECKSUM TABLE ',
        '`', p_src, '`.`usuario`, `', p_dst, '`.`usuario`, ',
        '`', p_src, '`.`ticket`, `', p_dst, '`.`ticket`, ',
        '`', p_src, '`.`ticket_historial`, `', p_dst, '`.`ticket_historial`, ',
        '`', p_src, '`.`invitacion_usuario`, `', p_dst, '`.`invitacion_usuario`, ',
        '`', p_src, '`.`schema_migrations`, `', p_dst, '`.`schema_migrations`'
    );
    PREPARE stmt_ct FROM @sql_chk_tbl;
    EXECUTE stmt_ct;
    DEALLOCATE PREPARE stmt_ct;

    -- 8. Inspeccion de DEFINERs en la base restaurada
    SELECT 'ROUTINE' AS object_type, ROUTINE_NAME AS object_name, DEFINER, SECURITY_TYPE
    FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = p_dst
    UNION ALL
    SELECT 'TRIGGER' AS object_type, TRIGGER_NAME AS object_name, DEFINER, 'DEFINER' AS SECURITY_TYPE
    FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA = p_dst
    UNION ALL
    SELECT 'VIEW' AS object_type, TABLE_NAME AS object_name, DEFINER, SECURITY_TYPE
    FROM information_schema.VIEWS WHERE TABLE_SCHEMA = p_dst
    ORDER BY object_type, object_name;

    -- Resultado consolidado
    SELECT section, item, src_val, dst_val, status FROM tmp_verify_results;

    SELECT COUNT(*) INTO v_mismatches FROM tmp_verify_results WHERE status <> 'OK';
    IF v_mismatches > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La validacion de restauracion detecto discrepancias (MISMATCH)';
    END IF;
END$$

DELIMITER ;

CALL sp_tmp_verify_restore(@src_db, @dst_db);
DROP PROCEDURE IF EXISTS sp_tmp_verify_restore;
DROP TEMPORARY TABLE IF EXISTS tmp_verify_results;
