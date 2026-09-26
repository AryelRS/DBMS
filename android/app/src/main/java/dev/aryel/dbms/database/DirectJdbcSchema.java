package dev.aryel.dbms.database;

import java.sql.Connection;
import java.sql.PreparedStatement;

/**
 * Helper de esquema compartido por los ejecutores JDBC. {@code Connection.setSchema}
 * (JDBC 4.1) no está disponible en el {@code android.jar} de compilación, así que el
 * esquema se fija con {@code search_path} mediante una sentencia parametrizada: el
 * valor viaja como parámetro y {@code quote_ident} lo cita en el servidor, sin
 * concatenar SQL. Lo usan consultas, scripts y exportaciones.
 */
final class DirectJdbcSchema {
    private DirectJdbcSchema() {}

    static void setSearchPath(Connection connection, String schema) throws Exception {
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT set_config('search_path', quote_ident(?), false)")) {
            statement.setString(1, schema);
            statement.execute();
        }
    }
}
