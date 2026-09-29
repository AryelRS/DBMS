/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español, ajustes de seguridad/compatibilidad y solo
 * lectura impuesta también por el servidor.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import org.json.JSONObject;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.Arrays;
import java.util.List;
import java.util.Properties;

final class DirectJdbcConnectionFactory {
    /** Modos TLS que pgJDBC implementa y la interfaz ofrece para PostgreSQL. */
    static final List<String> POSTGRES_SSL_MODES = Arrays.asList(
            "disable", "prefer", "require", "verify-ca", "verify-full");
    /** MariaDB Connector/J 3.x no tiene modo «prefer»: solo disable, trust, verify-ca y verify-full. */
    static final List<String> MYSQL_SSL_MODES = Arrays.asList(
            "disable", "require", "verify-ca", "verify-full");

    private DirectJdbcConnectionFactory() {}

    /**
     * Modo TLS efectivo de PostgreSQL y MySQL. Conserva el contrato anterior
     * ({@code ssl=false} desactiva TLS y «required» equivale a «require»).
     */
    static String effectiveSslMode(String type, boolean ssl, String sslMode) {
        String mode = sslMode == null || sslMode.trim().isEmpty() ? "verify-full" : sslMode.trim();
        if ("required".equals(mode)) mode = "require";
        if (!ssl) return "disable";
        List<String> supported = "postgres".equals(type) ? POSTGRES_SSL_MODES
                : "mysql".equals(type) ? MYSQL_SSL_MODES : null;
        if (supported != null && !supported.contains(mode)) {
            throw new IllegalArgumentException("mysql".equals(type) && "prefer".equals(mode)
                    ? "MariaDB Connector/J no admite el modo TLS «prefer»; elige desactivado, require, verify-ca o verify-full"
                    : "Modo TLS no admitido para este motor: " + mode);
        }
        return mode;
    }

    static Connection open(JSONObject config, String requestedDatabase) throws Exception {
        return open(config, requestedDatabase, false);
    }

    /**
     * @param traced registra DNS/TCP del socket real del controlador para la
     *               prueba de conexión; no abre conexiones adicionales.
     */
    static Connection open(JSONObject config, String requestedDatabase, boolean traced) throws Exception {
        String type = config.optString("dbType");
        String host = config.optString("host");
        int port = config.optInt("port");
        String database = requestedDatabase == null || requestedDatabase.isEmpty()
                ? DirectJson.optionalDatabase(config) : requestedDatabase;
        if (database.isEmpty() && type.equals("postgres")) database = "postgres";
        if (database.isEmpty() && type.equals("sqlserver")) database = "master";
        String connectionString = config.optString("connectionString").trim();
        if (!connectionString.isEmpty()
                && (config.optBoolean("sshEnabled", false) || config.optBoolean("proxyEnabled", false))) {
            throw new IllegalArgumentException("Con túneles SSH/HTTP indica servidor y puerto; no uses una cadena JDBC personalizada");
        }
        DirectTransport.Route route = DirectTransport.open(config, host, port);
        String url;
        if (!connectionString.isEmpty()) {
            url = connectionString;
        } else if (type.equals("postgres")) {
            Class.forName("org.postgresql.Driver");
            url = "jdbc:postgresql://" + route.host + ":" + route.port + "/" + database;
        } else if (type.equals("mysql")) {
            Class.forName("org.mariadb.jdbc.Driver");
            url = "jdbc:mariadb://" + route.host + ":" + route.port + "/" + database;
        } else if (type.equals("sqlserver")) {
            Class.forName("net.sourceforge.jtds.jdbc.Driver");
            url = "jdbc:jtds:sqlserver://" + route.host + ":" + route.port + "/" + database;
        } else {
            route.close();
            throw new IllegalArgumentException("La versión Android aún no incorpora " + type + " controlador");
        }

        Properties properties = new Properties();
        properties.setProperty("user", config.optString("username"));
        properties.setProperty("password", config.optString("password"));
        int connectTimeoutSecs = Math.max(1, config.optInt("connectTimeoutSecs", 10));
        if (type.equals("mysql")) {
            properties.setProperty("connectTimeout", String.valueOf(connectTimeoutSecs * 1_000));
        } else if (type.equals("sqlserver")) {
            properties.setProperty("loginTimeout", String.valueOf(connectTimeoutSecs));
        } else {
            properties.setProperty("connectTimeout", String.valueOf(connectTimeoutSecs));
        }
        applyReadOnlyProperties(properties, type);
        applySecurityProperties(
                properties,
                type,
                config.optBoolean("ssl", false),
                config.optString("sslMode", "verify-full"),
                config.optString("sslRootCert").trim());
        boolean tunneled = connectionString.isEmpty() && !route.host.equals(host);
        if (type.equals("postgres") && tunneled && "verify-full".equals(properties.getProperty("sslmode"))) {
            // El túnel expone 127.0.0.1; verify-full debe comprobar el servidor configurado.
            properties.setProperty("sslhostnameverifier", DirectTunnelHostnameVerifier.class.getName());
            properties.setProperty(DirectTunnelHostnameVerifier.PROPERTY, host);
        }
        if (type.equals("mysql") && tunneled && "verify-full".equals(properties.getProperty("sslMode"))) {
            properties.setProperty(DirectTunnelHostnameVerifier.PROPERTY, host);
        }
        if (traced && (type.equals("postgres") || type.equals("mysql"))) {
            // Ambos controladores instancian la fábrica por nombre y conectan con ella su socket TCP.
            properties.setProperty("socketFactory", DirectTraceSocketFactory.class.getName());
        }
        DriverManager.setLoginTimeout(Math.max(1, config.optInt("connectTimeoutSecs", 10)));
        try {
            return DirectTransport.attach(DriverManager.getConnection(url, properties), route);
        } catch (Throwable error) {
            route.close();
            if (error instanceof Exception) throw (Exception) error;
            throw (Error) error;
        }
    }

    /**
     * Con {@code setReadOnly(true)}, el servidor también impone la lectura: pgJDBC
     * fija la sesión como READ ONLY aunque haya autocommit, y MariaDB Connector/J
     * ejecuta SET SESSION TRANSACTION READ ONLY. Complementa al clasificador léxico,
     * que no detecta funciones con efectos dentro de un SELECT (por ejemplo, nextval).
     * jTDS (SQL Server) no ofrece un modo equivalente.
     */
    static void applyReadOnlyProperties(Properties properties, String type) {
        if (type.equals("postgres")) properties.setProperty("readOnlyMode", "always");
        if (type.equals("mysql")) properties.setProperty("assureReadOnly", "true");
    }

    static void applySecurityProperties(Properties properties, String type, boolean ssl, String sslMode) {
        applySecurityProperties(properties, type, ssl, sslMode, "");
    }

    /**
     * @param rootCert CA PEM opcional; en verify-ca/verify-full sustituye al almacén
     *                 de Android como única autoridad de confianza de esta conexión.
     */
    static void applySecurityProperties(
            Properties properties, String type, boolean ssl, String sslMode, String rootCert) {
        if (type.equals("sqlserver")) {
            properties.setProperty(
                    "ssl",
                    !ssl ? "off" : sslMode.equals("required") ? "require" : "authenticate");
            return;
        }
        String mode = effectiveSslMode(type, ssl, sslMode);
        if (!mode.equals("disable")) {
            if (type.equals("postgres")) {
                // «prefer» intenta TLS y continúa sin cifrado si el servidor no lo admite,
                // igual que el valor predeterminado de pgJDBC/libpq; nunca verifica identidad.
                properties.setProperty("sslmode", mode);
                if (mode.startsWith("verify-") && !rootCert.isEmpty()) {
                    properties.setProperty("sslfactory", DirectPemSslFactory.class.getName());
                    properties.setProperty(DirectPemSslFactory.PROPERTY, rootCert);
                } else if (mode.startsWith("verify-")) {
                    // Usar la confianza TLS del sistema Android; no buscar ~/.postgresql/root.crt.
                    properties.setProperty("sslfactory", "org.postgresql.ssl.DefaultJavaSSLFactory");
                }
            }
            if (type.equals("mysql")) {
                properties.setProperty("sslMode", mode.equals("require") ? "trust" : mode);
                // El verificador de nombres del controlador necesita JNDI (LdapName), ausente en Android.
                if (mode.equals("verify-full")) properties.setProperty("tlsSocketType", DirectMariaDbTlsPlugin.TYPE);
                // MariaDB Connector/J acepta el PEM literal como certificado de confianza.
                if (mode.startsWith("verify-") && !rootCert.isEmpty()) properties.setProperty("serverSslCert", rootCert);
            }
            return;
        }

        if (type.equals("postgres")) properties.setProperty("sslmode", "disable");
        if (type.equals("mysql")) {
            properties.setProperty("sslMode", "disable");
            // MySQL 8 usa caching_sha2_password. Sin TLS, MariaDB Connector/J requiere permitir
            // explícitamente obtener la clave pública RSA para completar la autenticación.
            properties.setProperty("allowPublicKeyRetrieval", "true");
        }
    }

    static boolean isValid(Connection connection, String type, int timeoutSecs) throws SQLException {
        int timeout = Math.max(1, timeoutSecs);
        if (!"sqlserver".equals(type)) return connection.isValid(timeout);

        // jTDS no implementa Connection.isValid de JDBC 4 en Android.
        // Validar SQL Server con una consulta inocua después de autenticar.
        try (Statement statement = connection.createStatement()) {
            statement.setQueryTimeout(timeout);
            try (ResultSet rows = statement.executeQuery("SELECT 1")) {
                return rows.next() && rows.getInt(1) == 1;
            }
        }
    }
}
