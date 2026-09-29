package dev.aryel.dbms.database;

import org.json.JSONObject;
import org.junit.Test;
import static org.junit.Assert.*;

/** Regresiones del contrato seguro al migrar el puente a Flutter. */
public class ConnectionSecurityTest {
    @Test
    public void summaryNeverReturnsStoredSecrets() throws Exception {
        JSONObject config = new JSONObject()
                .put("id", "prueba").put("name", "Desarrollo").put("dbType", "postgres")
                .put("host", "localhost").put("port", 5432)
                .put("password", "secreto-db").put("sshPassword", "secreto-ssh")
                .put("sshPrivateKey", "secreto-clave").put("sshPrivateKeyPassphrase", "secreto-frase")
                .put("proxyPassword", "secreto-proxy")
                .put("connectionString", "postgresql://usuario:secreto@localhost/base");
        String summary = DirectConnectionValidator.summary(config).toString();
        assertFalse(summary.contains("secreto"));
        assertFalse(summary.contains("password"));
        assertFalse(summary.contains("sshPrivateKey"));
        assertFalse(summary.contains("connectionString"));
        assertTrue(summary.contains("Desarrollo"));
    }

    @Test
    public void validatesPortsAndRestrictsEngines() throws Exception {
        JSONObject config = new JSONObject().put("name", "Desarrollo")
                .put("host", "localhost").put("port", 5432).put("dbType", "postgres");
        DirectConnectionValidator.validateDraft(config);
        config.put("port", 65536);
        assertThrows(IllegalArgumentException.class, () -> DirectConnectionValidator.validateDraft(config));
        config.put("port", 5432).put("dbType", "desconocido");
        assertThrows(IllegalArgumentException.class, () -> DirectConnectionValidator.validateDraft(config));
    }

    @Test
    public void errorsRedactUriAndPasswordParameters() {
        String message = DirectErrors.redact("Falló mongodb://usuario:secreto@localhost/base password=clave; token=sesion");
        assertFalse(message.contains("secreto"));
        assertFalse(message.contains("clave"));
        assertFalse(message.contains("sesion"));
        assertTrue(message.contains("localhost"));
        assertTrue(message.contains("[oculto]"));
    }

    @Test
    public void nestedTlsFailureUsesSpanishGuidance() {
        String message = DirectErrors.friendlyMessage(new RuntimeException("detalle sensible",
                new javax.net.ssl.SSLHandshakeException("PKIX path failed")));
        assertTrue(message.contains("verificación TLS"));
        assertFalse(message.contains("detalle sensible"));
    }
    @Test
    public void postgresEncryptionModesAreAcceptedByTheActualDriver() throws Exception {
        java.util.Properties properties = new java.util.Properties();
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "required");
        org.postgresql.jdbc.SslMode encrypted = org.postgresql.jdbc.SslMode.of(properties);
        assertTrue(encrypted.requireEncryption());
        assertFalse(encrypted.verifyCertificate());
        DirectJdbcConnectionFactory.applySecurityProperties(properties, "postgres", true, "verify-full");
        org.postgresql.jdbc.SslMode verified = org.postgresql.jdbc.SslMode.of(properties);
        assertTrue(verified.requireEncryption());
        assertTrue(verified.verifyCertificate());
        assertTrue(verified.verifyPeerName());
    }
    /**
     * S6: fijar la huella SHA256 de un salto no sobrescribe una ya guardada que no
     * coincida (debe seguir fallando como antes, sin ofrecer reemplazarla), pero sí
     * admite confirmar la primera huella o repetir la misma.
     */
    @Test
    public void pinningAnSshHostKeyNeverOverwritesAMismatch() {
        DirectSshProfileStore.validatePin("", "SHA256:nueva");
        DirectSshProfileStore.validatePin("SHA256:igual", "SHA256:igual");
        IllegalArgumentException error = assertThrows(IllegalArgumentException.class,
                () -> DirectSshProfileStore.validatePin("SHA256:guardada", "SHA256:distinta"));
        assertTrue(error.getMessage().contains("ya tiene una huella fijada"));
        assertThrows(IllegalArgumentException.class, () -> DirectSshProfileStore.validatePin("", ""));
    }

    @Test
    public void readOnlyIsAlsoEnforcedByTheServerWhereTheDriverAllowsIt() {
        java.util.Properties postgres = new java.util.Properties();
        DirectJdbcConnectionFactory.applyReadOnlyProperties(postgres, "postgres");
        org.junit.Assert.assertEquals("always", postgres.getProperty("readOnlyMode"));
        java.util.Properties mysql = new java.util.Properties();
        DirectJdbcConnectionFactory.applyReadOnlyProperties(mysql, "mysql");
        org.junit.Assert.assertEquals("true", mysql.getProperty("assureReadOnly"));
        java.util.Properties sqlServer = new java.util.Properties();
        DirectJdbcConnectionFactory.applyReadOnlyProperties(sqlServer, "sqlserver");
        org.junit.Assert.assertTrue(sqlServer.isEmpty());
    }
}
