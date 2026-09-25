/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;


import org.json.JSONArray;
import org.json.JSONObject;

import java.math.BigDecimal;
import java.sql.Connection;
import java.sql.DatabaseMetaData;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/** Ejecuta cambios de tabla estructurados como una única transacción JDBC. */
final class DirectJdbcTableTransaction {
    private static final int MAX_CHANGES = 100;

    private DirectJdbcTableTransaction() {}

    static BridgeObject execute(JSONObject config, String database, String schema, String table, BridgeArray changes)
            throws Exception {
        if (changes.length() < 1) throw new IllegalArgumentException("No hay cambios de tabla pendientes");
        if (changes.length() > MAX_CHANGES) throw new IllegalArgumentException("Se permiten como máximo 100 cambios por transacción");
        String type = config.optString("dbType");
        if (!"postgres".equals(type) && !"mysql".equals(type) && !"sqlserver".equals(type)) {
            throw new IllegalArgumentException("La edición transaccional admite PostgreSQL, MySQL/MariaDB y SQL Server");
        }

        try (Connection connection = DirectJdbcConnectionFactory.open(config, database)) {
            TableDefinition definition = loadDefinition(connection.getMetaData(), database, schema, table);
            connection.setReadOnly(false);
            connection.setAutoCommit(false);
            int affectedRows = 0;
            try {
                for (int index = 0; index < changes.length(); index++) {
                    JSONObject change = changes.optJSONObject(index);
                    if (change == null) throw new IllegalArgumentException("El cambio " + (index + 1) + " tiene un formato no válido");
                    int affected = executeChange(connection, type, definition, change);
                    if (affected != 1) {
                        throw new SQLException("El cambio " + (index + 1) + " afectó " + affected
                                + " filas; la fila pudo cambiar. Se revirtió la transacción.");
                    }
                    affectedRows += affected;
                }
                connection.commit();
                return new BridgeObject()
                        .put("committed", true)
                        .put("operationCount", changes.length())
                        .put("affectedRows", affectedRows);
            } catch (Throwable error) {
                try {
                    connection.rollback();
                } catch (Throwable rollbackError) {
                    error.addSuppressed(rollbackError);
                }
                if (error instanceof Exception) throw (Exception) error;
                throw (Error) error;
            }
        }
    }

    private static int executeChange(Connection connection, String type, TableDefinition table, JSONObject change)
            throws Exception {
        String kind = change.optString("kind");
        if ("insert".equals(kind)) return insert(connection, type, table, requiredValues(change, "values"));
        if ("update".equals(kind)) {
            return update(
                    connection,
                    type,
                    table,
                    requiredValues(change, "values"),
                    requiredPrimaryKey(change, table));
        }
        if ("delete".equals(kind)) return delete(connection, type, table, requiredPrimaryKey(change, table));
        throw new IllegalArgumentException("Tipo de cambio de transacción no admitido: " + kind);
    }

    private static int insert(Connection connection, String type, TableDefinition table, JSONObject values)
            throws Exception {
        List<String> columns = checkedColumns(values, table, false);
        String sql;
        if (columns.isEmpty()) {
            sql = "mysql".equals(type)
                    ? "INSERT INTO " + table.qualifiedName + " () VALUES ()"
                    : "INSERT INTO " + table.qualifiedName + " DEFAULT VALUES";
        } else {
            sql = "INSERT INTO " + table.qualifiedName + " (" + quoted(columns, type) + ") VALUES ("
                    + placeholders(columns.size()) + ")";
        }
        try (PreparedStatement statement = connection.prepareStatement(sql)) {
            bindObject(statement, 1, values, columns, table);
            return statement.executeUpdate();
        }
    }

    private static int update(Connection connection, String type, TableDefinition table,
                              JSONObject values, JSONObject primaryKey) throws Exception {
        List<String> columns = checkedColumns(values, table, true);
        if (columns.isEmpty()) throw new IllegalArgumentException("La actualización no incluye campos modificados");
        List<String> keys = new ArrayList<>(table.primaryKeys);
        StringBuilder sql = new StringBuilder("UPDATE ").append(table.qualifiedName).append(" SET ");
        for (int index = 0; index < columns.size(); index++) {
            if (index > 0) sql.append(", ");
            sql.append(quote(columns.get(index), type)).append(" = ?");
        }
        sql.append(" WHERE ").append(keyPredicates(keys, type));
        try (PreparedStatement statement = connection.prepareStatement(sql.toString())) {
            int next = bindObject(statement, 1, values, columns, table);
            bindObject(statement, next, primaryKey, keys, table);
            return statement.executeUpdate();
        }
    }

    private static int delete(Connection connection, String type, TableDefinition table, JSONObject primaryKey)
            throws Exception {
        List<String> keys = new ArrayList<>(table.primaryKeys);
        String sql = "DELETE FROM " + table.qualifiedName + " WHERE " + keyPredicates(keys, type);
        try (PreparedStatement statement = connection.prepareStatement(sql)) {
            bindObject(statement, 1, primaryKey, keys, table);
            return statement.executeUpdate();
        }
    }

    private static JSONObject requiredValues(JSONObject change, String name) {
        JSONObject values = change.optJSONObject(name);
        if (values == null) throw new IllegalArgumentException(name + " no puede estar vacío");
        return values;
    }

    private static JSONObject requiredPrimaryKey(JSONObject change, TableDefinition table) {
        if (table.primaryKeys.isEmpty()) throw new IllegalArgumentException("La tabla no tiene clave primaria; no se puede identificar la fila con seguridad");
        JSONObject values = requiredValues(change, "primaryKey");
        for (String key : table.primaryKeys) {
            if (!values.has(key)) throw new IllegalArgumentException("Falta el campo de clave primaria: " + key);
        }
        if (values.length() != table.primaryKeys.size()) throw new IllegalArgumentException("Los campos de clave primaria no coinciden con la definición de la base");
        return values;
    }

    private static List<String> checkedColumns(JSONObject values, TableDefinition table, boolean rejectPrimaryKeys) {
        List<String> result = new ArrayList<>();
        JSONArray names = values.names();
        if (names == null) return result;
        for (int index = 0; index < names.length(); index++) {
            String name = names.optString(index);
            if (!table.columns.containsKey(name)) throw new IllegalArgumentException("El campo no existe: " + name);
            if (rejectPrimaryKeys && table.primaryKeys.contains(name)) {
                throw new IllegalArgumentException("La transacción segura no permite modificar la clave primaria: " + name);
            }
            result.add(name);
        }
        return result;
    }

    private static int bindObject(PreparedStatement statement, int start, JSONObject values,
                                  List<String> columns, TableDefinition table) throws Exception {
        int parameter = start;
        for (String column : columns) {
            Object value = values.isNull(column) ? null : values.get(column);
            ColumnDefinition definition = table.columns.get(column);
            if (value == null) {
                statement.setNull(parameter++, definition.jdbcType);
            } else {
                statement.setObject(parameter++, jdbcValue(value, definition.jdbcType), definition.jdbcType);
            }
        }
        return parameter;
    }

    static Object jdbcValue(Object value, int jdbcType) {
        if (!(value instanceof String)) return value;
        String text = (String) value;
        try {
            switch (jdbcType) {
                case Types.TINYINT:
                case Types.SMALLINT:
                case Types.INTEGER:
                case Types.BIGINT:
                case Types.NUMERIC:
                case Types.DECIMAL:
                    return new BigDecimal(text.trim());
                case Types.FLOAT:
                case Types.REAL:
                case Types.DOUBLE:
                    return Double.parseDouble(text.trim());
                case Types.BOOLEAN:
                case Types.BIT:
                    String normalized = text.trim().toLowerCase(Locale.ROOT);
                    if ("true".equals(normalized) || "1".equals(normalized)) return true;
                    if ("false".equals(normalized) || "0".equals(normalized)) return false;
                    throw new IllegalArgumentException("El valor booleano debe ser true, false, 1 o 0");
                default:
                    return text;
            }
        } catch (NumberFormatException error) {
            throw new IllegalArgumentException("El valor no coincide con el tipo numérico de la base: " + text);
        }
    }

    private static TableDefinition loadDefinition(DatabaseMetaData metadata, String database, String schema, String table)
            throws Exception {
        Map<String, ColumnDefinition> columns = new LinkedHashMap<>();
        try (ResultSet rows = metadata.getColumns(
                DirectJson.databaseOrNull(database), DirectJson.emptyToNull(schema), table, "%")) {
            while (rows.next()) {
                String name = rows.getString("COLUMN_NAME");
                columns.put(name, new ColumnDefinition(rows.getInt("DATA_TYPE")));
            }
        }
        if (columns.isEmpty()) throw new IllegalArgumentException("La tabla no existe o no tiene campos visibles");
        Set<String> primaryKeys = new LinkedHashSet<>();
        try (ResultSet rows = metadata.getPrimaryKeys(
                DirectJson.databaseOrNull(database), DirectJson.emptyToNull(schema), table)) {
            while (rows.next()) primaryKeys.add(rows.getString("COLUMN_NAME"));
        }
        String type = databaseType(metadata);
        String qualifiedName = schema == null || schema.isEmpty()
                ? quote(table, type)
                : quote(schema, type) + "." + quote(table, type);
        return new TableDefinition(qualifiedName, columns, primaryKeys);
    }

    private static String databaseType(DatabaseMetaData metadata) throws SQLException {
        String product = metadata.getDatabaseProductName().toLowerCase(Locale.ROOT);
        if (product.contains("mysql") || product.contains("mariadb")) return "mysql";
        if (product.contains("microsoft") || product.contains("sql server")) return "sqlserver";
        return "postgres";
    }

    static String quote(String identifier, String type) {
        if (identifier == null || identifier.isEmpty() || identifier.length() > 256 || identifier.indexOf('\0') >= 0) {
            throw new IllegalArgumentException("El nombre del objeto de la base no es válido");
        }
        if ("mysql".equals(type)) return "`" + identifier.replace("`", "``") + "`";
        if ("sqlserver".equals(type)) return "[" + identifier.replace("]", "]]") + "]";
        return "\"" + identifier.replace("\"", "\"\"") + "\"";
    }

    static String placeholders(int count) {
        List<String> values = new ArrayList<>();
        for (int index = 0; index < count; index++) values.add("?");
        return String.join(", ", values);
    }

    private static String quoted(List<String> columns, String type) {
        List<String> values = new ArrayList<>();
        for (String column : columns) values.add(quote(column, type));
        return String.join(", ", values);
    }

    private static String keyPredicates(List<String> keys, String type) {
        List<String> predicates = new ArrayList<>();
        for (String key : keys) predicates.add(quote(key, type) + " = ?");
        return String.join(" AND ", predicates);
    }

    private static final class ColumnDefinition {
        final int jdbcType;

        ColumnDefinition(int jdbcType) {
            this.jdbcType = jdbcType;
        }
    }

    private static final class TableDefinition {
        final String qualifiedName;
        final Map<String, ColumnDefinition> columns;
        final Set<String> primaryKeys;

        TableDefinition(String qualifiedName, Map<String, ColumnDefinition> columns, Set<String> primaryKeys) {
            this.qualifiedName = qualifiedName;
            this.columns = columns;
            this.primaryKeys = primaryKeys;
        }
    }
}
