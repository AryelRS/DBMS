package dev.aryel.dbms.database;

import org.mariadb.jdbc.Configuration;
import org.mariadb.jdbc.HostAddress;
import org.mariadb.jdbc.export.ExceptionFactory;
import org.mariadb.jdbc.plugin.tls.main.DefaultTlsSocketPlugin;

import java.sql.SQLException;

import javax.net.ssl.HostnameVerifier;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSession;
import javax.net.ssl.TrustManager;

/**
 * Plugin TLS de MariaDB Connector/J para verify-full en Android.
 *
 * <p>El verificador del controlador recurre a {@code javax.naming.ldap.LdapName},
 * ausente en Android, cuando el SAN no coincide o falta, y termina con
 * {@code NoClassDefFoundError}. Aquí se conserva la validación de confianza del
 * controlador y el nombre se comprueba con el verificador estándar de Android.
 * Con túneles se verifica el servidor configurado, no el extremo 127.0.0.1.</p>
 */
public class DirectMariaDbTlsPlugin extends DefaultTlsSocketPlugin {
    static final String TYPE = "dbms-android";
    private volatile String expectedHost = "";

    @Override
    public String type() {
        return TYPE;
    }

    @Override
    public TrustManager[] getTrustManager(Configuration conf, ExceptionFactory exceptionFactory, HostAddress hostAddress)
            throws SQLException {
        // El controlador usa esta misma instancia para confiar y después verificar el nombre.
        expectedHost = conf.nonMappedOptions().getProperty(DirectTunnelHostnameVerifier.PROPERTY, "");
        return super.getTrustManager(conf, exceptionFactory, hostAddress);
    }

    @Override
    public void verify(String host, SSLSession session, long serverThreadId) throws SSLException {
        String name = expectedHost.isEmpty() ? host : expectedHost;
        if (!hostnameVerifier().verify(name, session)) {
            throw new SSLPeerUnverifiedException(
                    "El certificado del servidor no corresponde a " + name + " (verify-full)");
        }
    }

    /** Verificador estándar de la plataforma (SAN DNS/IP, RFC 2818). */
    HostnameVerifier hostnameVerifier() {
        return HttpsURLConnection.getDefaultHostnameVerifier();
    }
}
