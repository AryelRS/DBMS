package dev.aryel.dbms.database;

/**
 * Un salto SSH sin huella fijada presentó una clave de servidor observada, pero la
 * conexión se abandonó antes de autenticarse: sin confirmación explícita no hay
 * garantía de que sea el servidor esperado (confianza en el primer uso, TOFU).
 *
 * <p>No es una {@link Exception} comprobada para no obligar a declararla en cada
 * método intermedio ({@link DirectConnectionProbe}, {@link DirectSshTunnelProbe},
 * los conectores JDBC/Redis/Mongo/etcd): se captura explícitamente donde puede
 * traducirse en la respuesta estructurada que espera Flutter
 * ({@link DatabaseBridge}) y, en las pruebas de conexión y de túnel, para que no
 * se confunda con un fallo genérico de la fase SSH.</p>
 */
final class DirectSshUnknownHostKeyException extends RuntimeException {
    final String fingerprint;
    final String profileId;
    final String profileName;

    DirectSshUnknownHostKeyException(String fingerprint, String profileId, String profileName) {
        super("La huella del servidor SSH de «" + (profileName.isEmpty() ? "el salto SSH" : profileName)
                + "» no está confirmada: " + fingerprint
                + ". Confírmala para guardarla y volver a intentarlo.");
        this.fingerprint = fingerprint;
        this.profileId = profileId;
        this.profileName = profileName;
    }
}
