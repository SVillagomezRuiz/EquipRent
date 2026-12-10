-- =============================================================================
-- V5__bitacora_cambios.sql
-- Proyecto: EquipRent
-- Propósito: bitácora de auditoría inmutable (README §4). Cada INSERT, UPDATE o
--            DELETE sobre las tablas que modifica la app queda registrado con:
--              - QUIÉN: usuario del JWT (o el que envía la app), IP y dispositivo
--              - QUÉ:   tabla, id del registro, operación
--              - CÓMO:  datos antes, datos después y solo los campos que cambiaron
--
-- El backend fija el contexto de cada transacción con
--     set_config('equiprent.usuario' | 'equiprent.ip' | 'equiprent.dispositivo', valor, true)
-- (ver shared/audit/ContextoAuditoria.java). Si el cambio se hace a mano
-- desde DataGrip, no hay contexto y se registra el usuario de PostgreSQL.
--
-- Consultar en DataGrip:
--     SELECT * FROM equiprent.v_bitacora;            -- lo más reciente primero
-- =============================================================================

CREATE TABLE IF NOT EXISTS equiprent.bitacora_cambio (
    bitacora_cambio_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    fecha_hora         TIMESTAMPTZ  NOT NULL DEFAULT CURRENT_TIMESTAMP,
    usuario            VARCHAR(100) NOT NULL,
    ip_cliente         VARCHAR(64),
    dispositivo        VARCHAR(255),
    origen             VARCHAR(20)  NOT NULL,          -- API | MANUAL (DataGrip, psql...)
    operacion          VARCHAR(10)  NOT NULL,
    tabla              VARCHAR(100) NOT NULL,
    registro_id        BIGINT,
    datos_antes        JSONB,
    datos_despues      JSONB,
    campos_cambiados   JSONB,                          -- {"campo": {"antes": x, "despues": y}}
    CONSTRAINT ck_bitacora_operacion CHECK (operacion IN ('INSERT', 'UPDATE', 'DELETE'))
);

CREATE INDEX IF NOT EXISTS idx_bitacora_fecha    ON equiprent.bitacora_cambio (fecha_hora DESC);
CREATE INDEX IF NOT EXISTS idx_bitacora_usuario  ON equiprent.bitacora_cambio (usuario);
CREATE INDEX IF NOT EXISTS idx_bitacora_registro ON equiprent.bitacora_cambio (tabla, registro_id);

-- -----------------------------------------------------------------------------
-- Función genérica de auditoría: sirve para cualquier tabla cuya PK sea
-- <nombre_tabla>_id (convención del proyecto, ver convenciones-bd-v0.1.md).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION equiprent.fn_bitacora_cambio()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_antes    JSONB;
    v_despues  JSONB;
    v_cambios  JSONB;
    v_usuario  TEXT := NULLIF(current_setting('equiprent.usuario', true), '');
    v_ip       TEXT := NULLIF(current_setting('equiprent.ip', true), '');
    v_disp     TEXT := NULLIF(current_setting('equiprent.dispositivo', true), '');
    v_pk       TEXT := TG_TABLE_NAME || '_id';
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        v_antes := to_jsonb(OLD);
    END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        v_despues := to_jsonb(NEW);
    END IF;

    IF TG_OP = 'UPDATE' THEN
        SELECT jsonb_object_agg(d.key, jsonb_build_object('antes', v_antes -> d.key, 'despues', d.value))
        INTO v_cambios
        FROM jsonb_each(v_despues) AS d
        WHERE (v_antes -> d.key) IS DISTINCT FROM d.value;

        -- UPDATE que no cambió nada (JPA guarda igual): no ensucia la bitácora.
        IF v_cambios IS NULL THEN
            RETURN NEW;
        END IF;
    END IF;

    INSERT INTO equiprent.bitacora_cambio
        (usuario, ip_cliente, dispositivo, origen, operacion, tabla, registro_id,
         datos_antes, datos_despues, campos_cambiados)
    VALUES
        (COALESCE(v_usuario, session_user::TEXT),
         COALESCE(v_ip, host(inet_client_addr())),
         v_disp,
         CASE WHEN v_usuario IS NULL THEN 'MANUAL' ELSE 'API' END,
         TG_OP,
         TG_TABLE_NAME,
         (COALESCE(v_despues, v_antes) ->> v_pk)::BIGINT,
         v_antes,
         v_despues,
         v_cambios);

    RETURN COALESCE(NEW, OLD);
END;
$$;

-- Tablas que hoy modifica la app (web y móvil): UnidadEquipo 1:N Mantenimiento.
DROP TRIGGER IF EXISTS trg_bitacora_unidad_equipo ON equiprent.unidad_equipo;
CREATE TRIGGER trg_bitacora_unidad_equipo
    AFTER INSERT OR UPDATE OR DELETE ON equiprent.unidad_equipo
    FOR EACH ROW EXECUTE FUNCTION equiprent.fn_bitacora_cambio();

DROP TRIGGER IF EXISTS trg_bitacora_mantenimiento ON equiprent.mantenimiento;
CREATE TRIGGER trg_bitacora_mantenimiento
    AFTER INSERT OR UPDATE OR DELETE ON equiprent.mantenimiento
    FOR EACH ROW EXECUTE FUNCTION equiprent.fn_bitacora_cambio();

-- La bitácora es inmutable: nadie (ni la app) puede editar ni borrar sus filas.
CREATE OR REPLACE FUNCTION equiprent.fn_bitacora_inmutable()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'La bitácora de cambios es inmutable: no se permite % sobre bitacora_cambio', TG_OP;
END;
$$;

DROP TRIGGER IF EXISTS trg_bitacora_inmutable ON equiprent.bitacora_cambio;
CREATE TRIGGER trg_bitacora_inmutable
    BEFORE UPDATE OR DELETE ON equiprent.bitacora_cambio
    FOR EACH ROW EXECUTE FUNCTION equiprent.fn_bitacora_inmutable();

-- -----------------------------------------------------------------------------
-- Vista legible para DataGrip: una fila por cambio, lo más reciente arriba.
-- Hora mostrada en Bolivia (UTC-4).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW equiprent.v_bitacora AS
SELECT
    b.bitacora_cambio_id                                        AS id,
    to_char(b.fecha_hora AT TIME ZONE 'America/La_Paz', 'YYYY-MM-DD HH24:MI:SS') AS fecha_hora_bolivia,
    b.usuario,
    b.ip_cliente,
    b.dispositivo,
    b.origen,
    b.operacion,
    b.tabla,
    b.registro_id,
    CASE b.operacion
        WHEN 'INSERT' THEN 'Creó ' || b.tabla || ' #' || b.registro_id
        WHEN 'DELETE' THEN 'Eliminó ' || b.tabla || ' #' || b.registro_id
        ELSE 'Modificó ' || b.tabla || ' #' || b.registro_id || ': ' ||
             (SELECT string_agg(c.key || ' [' || COALESCE(c.value -> 'antes' #>> '{}', 'null')
                                      || ' -> ' || COALESCE(c.value -> 'despues' #>> '{}', 'null') || ']', ', '
                                ORDER BY c.key)
              FROM jsonb_each(b.campos_cambiados) AS c)
    END                                                         AS resumen,
    b.campos_cambiados,
    b.datos_antes,
    b.datos_despues
FROM equiprent.bitacora_cambio b
ORDER BY b.bitacora_cambio_id DESC;
