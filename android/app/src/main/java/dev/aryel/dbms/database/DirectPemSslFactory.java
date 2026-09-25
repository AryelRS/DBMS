package dev.aryel.dbms.database;

import org.postgresql.ssl.WrappedFactory;

import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.util.Properties;

import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManagerFactory;

/**
 * Fábrica TLS de pgJDBC que confía únicamente en la CA PEM configurada en la
 * conexión ({@value #PROPERTY}). La validación de cadena se mantiene; con
 * verify-full pgJDBC comprueba además el nombre del servidor.
 */
public final class DirectPemSslFactory extends WrappedFactory {
    static final String PROPERTY = "dbmsSslRootCert";

    public DirectPemSslFactory(Properties info) throws GeneralSecurityException, java.io.IOException {
        KeyStore anchors = trustStore(info.getProperty(PROPERTY, ""));
        TrustManagerFactory trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        trust.init(anchors);
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(null, trust.getTrustManagers(), null);
        factory = context.getSocketFactory();
    }

    static KeyStore trustStore(String pem) throws GeneralSecurityException, java.io.IOException {
        KeyStore store = KeyStore.getInstance(KeyStore.getDefaultType());
        store.load(null, null);
        int index = 0;
        for (Certificate certificate : CertificateFactory.getInstance("X.509")
                .generateCertificates(new ByteArrayInputStream(pem.getBytes(StandardCharsets.US_ASCII)))) {
            store.setCertificateEntry("ca-" + index++, certificate);
        }
        if (index == 0) throw new GeneralSecurityException("El certificado CA no contiene certificados X.509");
        return store;
    }
}
