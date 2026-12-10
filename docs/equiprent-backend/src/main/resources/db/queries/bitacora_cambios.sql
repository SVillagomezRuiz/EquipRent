-- =============================================================================
-- Consultas de la bitácora (V5) para abrir en DataGrip conectado a Neon.
-- Ctrl+Enter sobre cada consulta. Refrescar (Ctrl+F5 / botón ⟳) para ver lo nuevo.
-- =============================================================================

-- 1. Últimos 50 cambios, en lenguaje claro (quién, cuándo, desde dónde, qué cambió)
SELECT id, fecha_hora_bolivia, usuario, ip_cliente, dispositivo, resumen
FROM equiprent.v_bitacora
LIMIT 50;

-- 2. Todo lo que hizo un usuario
SELECT fecha_hora_bolivia, operacion, tabla, registro_id, resumen
FROM equiprent.v_bitacora
WHERE usuario = 'admin'            -- cambiar por el usuario
ORDER BY id DESC;

-- 3. Historia completa de una unidad (o de un mantenimiento)
SELECT fecha_hora_bolivia, usuario, dispositivo, operacion, resumen
FROM equiprent.v_bitacora
WHERE tabla = 'unidad_equipo' AND registro_id = 1
ORDER BY id;

-- 4. Cuántos cambios hizo cada usuario y desde cuántos teléfonos/IP
SELECT usuario,
       COUNT(*)                     AS cambios,
       COUNT(DISTINCT dispositivo)  AS dispositivos,
       COUNT(DISTINCT ip_cliente)   AS ips,
       MAX(fecha_hora)              AS ultimo_cambio
FROM equiprent.bitacora_cambio
GROUP BY usuario
ORDER BY cambios DESC;

-- 5. Cambios de hoy
SELECT fecha_hora_bolivia, usuario, dispositivo, resumen
FROM equiprent.v_bitacora
WHERE fecha_hora_bolivia::date = (now() AT TIME ZONE 'America/La_Paz')::date;

-- 6. Detalle técnico de un cambio: datos antes / después en JSON
SELECT datos_antes, datos_despues, campos_cambiados
FROM equiprent.bitacora_cambio
WHERE bitacora_cambio_id = 1;
