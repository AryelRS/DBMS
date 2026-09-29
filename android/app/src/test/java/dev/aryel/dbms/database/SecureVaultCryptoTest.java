package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import javax.crypto.AEADBadTagException;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;

import org.junit.Test;

/**
 * Prueba el formato cifrado de {@link SecureVaultStore} (AAD versionado y migración)
 * con una clave AES normal: Android Keystore no existe en la JVM, así que
 * {@link SecureVaultStore#encode} y {@link SecureVaultStore#decode} aceptan la clave
 * como parámetro en lugar de pedirla al Keystore.
 */
public class SecureVaultCryptoTest {
    private static SecretKey key() throws Exception {
        KeyGenerator generator = KeyGenerator.getInstance("AES");
        generator.init(256);
        return generator.generateKey();
    }

    @Test
    public void encodedRecordsCarryTheVersionPrefixAndRoundTrip() throws Exception {
        SecretKey key = key();
        SecureVaultStore.Encoded encoded = SecureVaultStore.encode("direct.connection.uno", "contenido secreto", key);
        assertTrue("el valor cifrado debe llevar el prefijo de versión", encoded.value.startsWith(SecureVaultStore.AAD_VERSION));

        SecureVaultStore.Decoded decoded = SecureVaultStore.decode("direct.connection.uno", encoded.value, encoded.iv, key);
        assertEquals("contenido secreto", decoded.value);
        assertTrue("un registro recién cifrado ya lleva AAD", decoded.hadAad);
    }

    @Test
    public void legacyRecordsWithoutPrefixAreReadAndFlaggedForMigration() throws Exception {
        SecretKey key = key();
        // Formato heredado: cifrado sin updateAAD y sin el prefijo "v2:", como antes de S11.
        javax.crypto.Cipher cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(javax.crypto.Cipher.ENCRYPT_MODE, key);
        byte[] cipherText = cipher.doFinal("valor heredado".getBytes(java.nio.charset.StandardCharsets.UTF_8));
        String legacyValue = java.util.Base64.getEncoder().encodeToString(cipherText);
        String legacyIv = java.util.Base64.getEncoder().encodeToString(cipher.getIV());

        SecureVaultStore.Decoded decoded = SecureVaultStore.decode("direct.ssh.profile.viejo", legacyValue, legacyIv, key);
        assertEquals("valor heredado", decoded.value);
        assertFalse("un registro heredado no lleva AAD todavía", decoded.hadAad);

        // La migración perezosa (re-cifrado con encode) produce un registro v2 que ya
        // exige la clave correcta para descifrarse.
        SecureVaultStore.Encoded migrated = SecureVaultStore.encode("direct.ssh.profile.viejo", decoded.value, key);
        SecureVaultStore.Decoded redecoded =
                SecureVaultStore.decode("direct.ssh.profile.viejo", migrated.value, migrated.iv, key);
        assertTrue(redecoded.hadAad);
        assertEquals("valor heredado", redecoded.value);
    }

    @Test
    public void recordMovedToAnotherKeyFailsAuthentication() throws Exception {
        SecretKey key = key();
        SecureVaultStore.Encoded encoded = SecureVaultStore.encode("direct.ssh.key.origen", "clave privada de origen", key);

        // Simula que el par valor/IV de "origen" se copió a la ranura de otro registro
        // ("destino"), por ejemplo con acceso de escritura directo a los datos de la app.
        assertThrows(AEADBadTagException.class,
                () -> SecureVaultStore.decode("direct.ssh.key.destino", encoded.value, encoded.iv, key));

        // Con el nombre correcto, el mismo registro se sigue leyendo con normalidad.
        SecureVaultStore.Decoded decoded = SecureVaultStore.decode("direct.ssh.key.origen", encoded.value, encoded.iv, key);
        assertEquals("clave privada de origen", decoded.value);
    }
}
