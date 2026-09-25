package dev.aryel.dbms.database;

import org.postgresql.ssl.PGjdbcHostnameVerifier;

import java.util.Properties;

import javax.net.ssl.HostnameVerifier;
import javax.net.ssl.SSLSession;

/**
 * Con túneles SSH/HTTP pgJDBC conecta a 127.0.0.1. En verify-full el
 * certificado debe corresponder al servidor configurado, no al extremo local
 * del túnel; se delega en el verificador estándar de pgJDBC con ese nombre.
 */
public final class DirectTunnelHostnameVerifier implements HostnameVerifier {
    static final String PROPERTY = "dbmsTlsHost";
    private final String expectedHost;

    public DirectTunnelHostnameVerifier(Properties info) {
        this.expectedHost = info.getProperty(PROPERTY, "");
    }

    @Override
    public boolean verify(String hostname, SSLSession session) {
        return PGjdbcHostnameVerifier.INSTANCE.verify(
                expectedHost.isEmpty() ? hostname : expectedHost, session);
    }
}
