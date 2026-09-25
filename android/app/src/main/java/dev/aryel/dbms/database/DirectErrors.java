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
        if (root != error && rootMessage != null && !rootMessage.isEmpty() && !message.contains(rootMessage)) {
            return redact(message + "; causa: " + rootMessage);
        }
        return redact(message);
    }
}
