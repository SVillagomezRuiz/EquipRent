package com.equiprent.shared.audit;

import jakarta.servlet.http.HttpServletRequest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.authentication.AnonymousAuthenticationToken;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Component;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

/**
 * Bitácora de cambios (migración V5): le dice a PostgreSQL QUIÉN hace el cambio.
 *
 * Los adaptadores de persistencia lo llaman justo antes de cada INSERT/UPDATE/DELETE,
 * dentro de la misma transacción. Fija tres variables LOCALES de la transacción
 * (set_config(..., true): desaparecen al hacer COMMIT/ROLLBACK, así una conexión del
 * pool nunca arrastra el usuario de otra petición). El trigger equiprent.fn_bitacora_cambio
 * las lee y guarda la fila en equiprent.bitacora_cambio.
 *
 * - usuario:     "sub" del JWT (quien hizo login). Sin token: cabecera X-Usuario que
 *                envía la app, marcada como "(sin token)". Si no hay nada: "anonimo".
 * - ip:          primera IP de X-Forwarded-For (Render pone ahí la IP real del teléfono).
 * - dispositivo: cabecera X-Dispositivo de la app móvil; si no viene, el User-Agent.
 */
@Component
public class ContextoAuditoria {

    private static final String SQL =
            "SELECT set_config('equiprent.usuario', ?, true), "
                    + "set_config('equiprent.ip', ?, true), "
                    + "set_config('equiprent.dispositivo', ?, true)";

    private final JdbcTemplate jdbcTemplate;

    public ContextoAuditoria(JdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    /** Debe llamarse dentro de una transacción (@Transactional del servicio). */
    public void aplicar() {
        HttpServletRequest request = requestActual();
        String usuario = recortar(usuarioActual(request), 100);
        String ip = recortar(ipCliente(request), 64);
        String dispositivo = recortar(dispositivo(request), 255);
        jdbcTemplate.queryForList(SQL, usuario, ip, dispositivo);
    }

    private static String usuarioActual(HttpServletRequest request) {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth != null && auth.isAuthenticated() && !(auth instanceof AnonymousAuthenticationToken)) {
            return auth.getName();
        }
        if (request == null) {
            return "sistema";
        }
        String declarado = request.getHeader("X-Usuario");
        if (declarado != null && !declarado.isBlank()) {
            return declarado.trim() + " (sin token)";
        }
        return "anonimo";
    }

    private static String ipCliente(HttpServletRequest request) {
        if (request == null) {
            return "";
        }
        String reenviada = request.getHeader("X-Forwarded-For");
        if (reenviada != null && !reenviada.isBlank()) {
            return reenviada.split(",")[0].trim();
        }
        return request.getRemoteAddr();
    }

    private static String dispositivo(HttpServletRequest request) {
        if (request == null) {
            return "";
        }
        String app = request.getHeader("X-Dispositivo");
        if (app != null && !app.isBlank()) {
            return app.trim();
        }
        String agente = request.getHeader("User-Agent");
        return agente == null ? "" : agente;
    }

    private static HttpServletRequest requestActual() {
        if (RequestContextHolder.getRequestAttributes() instanceof ServletRequestAttributes atributos) {
            return atributos.getRequest();
        }
        return null;
    }

    private static String recortar(String valor, int maximo) {
        if (valor == null) {
            return "";
        }
        return valor.length() <= maximo ? valor : valor.substring(0, maximo);
    }
}
