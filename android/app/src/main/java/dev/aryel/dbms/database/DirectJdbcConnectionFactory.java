/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import org.json.JSONObject;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.Properties;

final class DirectJdbcConnectionFactory {
    private DirectJdbcConnectionFactory() {}

    static Connection open(JSONObject config, String requestedDatabase) throws Exception {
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
        applySecurityProperties(
                properties,
                type,
                config.optBoolean("ssl", false),
                config.optString("sslMode", "verify-full"));
        DriverManager.setLoginTimeout(Math.max(1, config.optInt("connectTimeoutSecs", 10)));
        try {
            return DirectTransport.attach(DriverManager.getConnection(url, properties), route);
        } catch (Throwable error) {
            route.close();
            if (error instanceof Exception) throw (Exception) error;
            throw (Error) error;
        }
    }

    static void applySecurityProperties(Properties properties, String type, boolean ssl, String sslMode) {
        if (type.equals("sqlserver")) {
            properties.setProperty(
                    "ssl",
                    !ssl ? "off" : sslMode.equals("required") ? "require" : "authenticate");
            return;
        }
        if (ssl) {
            if (type.equals("postgres")) {
                // El contrato compartido usa «required»; pgJDBC requiere «require».
                properties.setProperty("sslmode", sslMode.equals("required") ? "require" : sslMode);
                if (sslMode.equals("verify-full") || sslMode.equals("verify-ca")) {
                    // Usar la confianza TLS del sistema Android; no buscar ~/.postgresql/root.crt.
                    properties.setProperty("sslfactory", "org.postgresql.ssl.DefaultJavaSSLFactory");
                }
            }
            if (type.equals("mysql")) {
                properties.setProperty(
                        "sslMode",
                        sslMode.equals("required") ? "trust"
                                : sslMode.equals("verify-ca") ? "verify-ca" : "verify-full");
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
