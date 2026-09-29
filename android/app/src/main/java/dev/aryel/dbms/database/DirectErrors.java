/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

final class DirectErrors {
    private DirectErrors() {}

    static String redact(String message) {
        if (message == null) return "Error de conexión a la base de datos";
        return message
                .replaceAll("(?i)([a-z][a-z0-9+.-]*://)[^\\s/@]+@", "$1[credenciales]@")
                // «using password: YES/NO» de MySQL solo indica si se envió contraseña.
                .replaceAll("(?i)((?:password|passwd|pwd|token|secret|passphrase)\\s*[=:]\\s*)(?!(?:YES|NO)\\)(?:[\\s;&,]|$))[^\\s;&,]+",
                        "$1[oculto]");
    }

    static String friendlyMessage(Throwable error) {
        Throwable cause = error;
        while (cause != null) {
            String message = cause.getMessage() == null ? "" : cause.getMessage();
            if (message.startsWith("HostKey has been changed")) {
                // JSch con la huella fijada del salto: la clave presentada es otra.
                return "La clave del servidor SSH no coincide con la huella guardada en el salto. "
                        + "Puede ser un servidor suplantado o una reinstalación: compruébalo con quien "
                        + "lo administra antes de cambiar la huella.";
            }
            if (cause instanceof javax.net.ssl.SSLHandshakeException
                    || message.contains("trust anchors")
                    || message.contains("PKIX path")) {
                return "Falló la verificación TLS: Android no confía en el certificado del servidor. "
                        + "Comprueba la cadena de certificados y la autoridad emisora. "
                        + "En producción utiliza certificados de confianza.";
            }
            cause = cause.getCause();
        }
        if (error instanceof NoClassDefFoundError) {
            return "El controlador no es compatible con esta versión de Android: " + redact(error.getMessage());
        }
        String message = error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage();
        Throwable root = error;
        while (root.getCause() != null && root.getCause() != root) root = root.getCause();
        String rootMessage = root.getMessage();
        String detail = root != error && rootMessage != null && !rootMessage.isEmpty() && !message.contains(rootMessage)
                ? redact(message + "; causa: " + rootMessage)
                : redact(message);
        String hint = constraintHint(error);
        return hint == null ? detail : hint + "\nDetalle del servidor: " + detail;
    }

    /**
     * Explica en español las violaciones de integridad más comunes; el servidor
     * responde en su idioma. PostgreSQL usa el SQLSTATE y MySQL/MariaDB su código.
     */
    static String constraintHint(Throwable error) {
        for (Throwable cause = error; cause != null; cause = cause.getCause() == cause ? null : cause.getCause()) {
            if (!(cause instanceof java.sql.SQLException)) continue;
            java.sql.SQLException sql = (java.sql.SQLException) cause;
            String state = sql.getSQLState() == null ? "" : sql.getSQLState();
            int code = sql.getErrorCode();
            // SQL Server usa 547 tanto para claves foráneas como para CHECK.
            boolean sqlServerCheck = code == 547 && String.valueOf(sql.getMessage()).contains("CHECK");
            if ("23502".equals(state) || code == 1048 || code == 1364 || code == 515) {
                return "Falta un valor obligatorio: la columna no admite NULL y no tiene valor predeterminado.";
            }
            if ("23505".equals(state) || code == 1062 || code == 2627 || code == 2601) {
                return "Ya existe una fila con ese valor en la clave primaria o en una columna única.";
            }
            if ("23503".equals(state) || code == 1451 || code == 1452 || (code == 547 && !sqlServerCheck)) {
                return "La operación rompe una clave foránea: el valor referenciado no existe o hay filas que dependen de esta.";
            }
            if ("23514".equals(state) || code == 3819 || sqlServerCheck) {
                return "Un valor no cumple una restricción CHECK de la tabla.";
            }
            // 42501 en PostgreSQL; en MySQL/MariaDB: tabla, columna, privilegio global,
            // base de datos y KILL de una sesión ajena; en SQL Server: objeto, columna,
            // CREATE, VIEW SERVER STATE y KILL.
            if ("42501".equals(state) || code == 1142 || code == 1143 || code == 1227
                    || code == 1044 || code == 1095
                    || code == 229 || code == 230 || code == 262 || code == 297 || code == 300
                    || code == 6102) {
                return "Tu usuario no tiene permiso para esta operación en el servidor.";
            }
        }
        return null;
    }
}
