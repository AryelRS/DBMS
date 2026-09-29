/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import android.content.Context;
import android.content.SharedPreferences;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Base64;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

/**
 * Bóveda cifrada con AES-256-GCM sobre una clave de Android Keystore no exportable.
 *
 * <p>Cada registro lleva como AAD (datos autenticados adicionales) su propia clave de
 * bóveda con un prefijo de versión ({@link #AAD_VERSION}): un registro descifrado con
 * la clave de otro (por ejemplo, si alguien con acceso de escritura a los datos de la
 * app intercambia los pares valor/IV de dos registros) falla la autenticación GCM en
 * lugar de devolver un secreto bajo un nombre distinto del suyo. Los registros
 * guardados antes de este cambio no llevan AAD; se siguen leyendo (formato heredado)
 * y se reescriben con AAD la primera vez que se leen.</p>
 */
final class SecureVaultStore {
    static final String KEY_ALIAS = "dbms_flutter_vault_v1";
    static final String PREFERENCES = "dbx_secure_vault";
    static final String VALUE_SUFFIX = ".value";
    static final String IV_SUFFIX = ".iv";
    /** Prefijo del valor cifrado que marca los registros con AAD; ausente en los heredados. */
    static final String AAD_VERSION = "v2:";

    private final Context context;

    SecureVaultStore(Context context) {
        this.context = context.getApplicationContext();
    }

    private SharedPreferences preferences() {
        return context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE);
    }

    private static synchronized SecretKey encryptionKey() throws Exception {
        KeyStore keyStore = KeyStore.getInstance("AndroidKeyStore");
        keyStore.load(null);
        if (!keyStore.containsAlias(KEY_ALIAS)) {
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setRandomizedEncryptionRequired(true)
                    .build());
            generator.generateKey();
        }
        return ((KeyStore.SecretKeyEntry) keyStore.getEntry(KEY_ALIAS, null)).getSecretKey();
    }

    void put(String key, String value) throws Exception {
        Encoded encoded = encode(key, value, encryptionKey());
        if (!preferences().edit()
                .putString(key + VALUE_SUFFIX, encoded.value)
                .putString(key + IV_SUFFIX, encoded.iv)
                .commit()) {
            throw new IllegalStateException("No se pudo guardar el registro cifrado");
        }
    }

    String get(String key) throws Exception {
        String storedValue = preferences().getString(key + VALUE_SUFFIX, null);
        String storedIv = preferences().getString(key + IV_SUFFIX, null);
        if (storedValue == null || storedIv == null) return null;
        Decoded decoded = decode(key, storedValue, storedIv, encryptionKey());
        if (!decoded.hadAad) {
            // Migración perezosa: la próxima lectura ya encontrará el registro con AAD.
            // Si falla el guardado (por ejemplo, sin espacio), el valor descifrado se
            // devuelve igualmente y se reintentará la migración en otra lectura.
            try {
                put(key, decoded.value);
            } catch (Exception ignored) {
            }
        }
        return decoded.value;
    }

    void remove(String key) {
        preferences().edit()
                .remove(key + VALUE_SUFFIX)
                .remove(key + IV_SUFFIX)
                .commit();
    }

    /**
     * Cifra {@code plaintext} con {@code secretKey}, vinculado mediante AAD a
     * {@code recordKey}. Separado de {@link #encryptionKey()} (Android Keystore, sin
     * implementación en la JVM) para poder probar el formato con una clave AES normal.
     */
    static Encoded encode(String recordKey, String plaintext, SecretKey secretKey) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, secretKey);
        cipher.updateAAD(aad(recordKey));
        byte[] encrypted = cipher.doFinal(plaintext.getBytes(StandardCharsets.UTF_8));
        return new Encoded(
                AAD_VERSION + Base64.getEncoder().encodeToString(encrypted),
                Base64.getEncoder().encodeToString(cipher.getIV()));
    }

    /**
     * Descifra un registro guardado. Si {@code storedValue} no lleva el prefijo de
     * versión, se descifra sin AAD (formato heredado) y {@code hadAad} queda en falso.
     * Un registro cuyo AAD no coincide con {@code recordKey} (por ejemplo, movido desde
     * otro nombre) falla con {@link javax.crypto.AEADBadTagException}.
     */
    static Decoded decode(String recordKey, String storedValue, String storedIv, SecretKey secretKey)
            throws Exception {
        boolean hadAad = storedValue.startsWith(AAD_VERSION);
        String encoded = hadAad ? storedValue.substring(AAD_VERSION.length()) : storedValue;
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(
                Cipher.DECRYPT_MODE,
                secretKey,
                new GCMParameterSpec(128, Base64.getDecoder().decode(storedIv)));
        if (hadAad) cipher.updateAAD(aad(recordKey));
        String plaintext = new String(
                cipher.doFinal(Base64.getDecoder().decode(encoded)),
                StandardCharsets.UTF_8);
        return new Decoded(plaintext, hadAad);
    }

    private static byte[] aad(String recordKey) {
        return (AAD_VERSION + recordKey).getBytes(StandardCharsets.UTF_8);
    }

    static final class Encoded {
        final String value;
        final String iv;

        Encoded(String value, String iv) {
            this.value = value;
            this.iv = iv;
        }
    }

    static final class Decoded {
        final String value;
        final boolean hadAad;

        Decoded(String value, boolean hadAad) {
            this.value = value;
            this.hadAad = hadAad;
        }
    }
}
