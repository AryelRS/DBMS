package dev.aryel.dbms.database;

import org.json.JSONObject;

import java.sql.Connection;
import java.sql.DatabaseMetaData;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Detalle de columnas que JDBC no expone y que el diseñador necesita para
 * modificar una columna existente sin perder atributos:
 *
 * <ul>
 *   <li>PostgreSQL: tipo completo ({@code format_type}), identidad y columna generada.</li>
 *   <li>MySQL/MariaDB: {@code COLUMN_TYPE}, colación, {@code ON UPDATE}, invisibilidad,
 *       columna generada y el valor predeterminado como fragmento SQL ({@code default_sql}),
 *       porque {@code MODIFY COLUMN} reemplaza la definición completa.</li>
 * </ul>
 *
 * Todas las consultas son parametrizadas. Es información complementaria: si el catálogo no
 * está disponible (versión antigua o permisos), las columnas se devuelven sin estos campos y
 * la interfaz no ofrece modificarlas.
 */
final class DirectJdbcColumnDetails {
    private DirectJdbcColumnDetails() {}

    private static final Pattern CURRENT_TIMESTAMP =
            Pattern.compile("(?i)current_timestamp(\\(\\d*\\))?");
    private static final Pattern ON_UPDATE =
            Pattern.compile("(?i)on update (current_timestamp(\\(\\d*\\))?)");
    private static final Pattern COLLATION = Pattern.compile("[A-Za-z0-9_]+");
    private static final Pattern GENERATED_COLUMN = Pattern.compile("(?i)\\b(VIRTUAL|STORED|PERSISTENT) GENERATED\\b");

    static void enrich(Connection connection, String dbType, String database, String schema,
                       String table, BridgeArray columns) {
        try {
            Map<String, BridgeObject> byName = new HashMap<>();
            for (int i = 0; i < columns.length(); i++) {
                JSONObject column = columns.getJSONObject(i);
                if (column instanceof BridgeObject) byName.put(column.optString("name"), (BridgeObject) column);
            }
            if ("postgres".equals(dbType)) {
                enrichPostgres(connection, schema, table, byName);
            } else if ("mysql".equals(dbType)) {
                enrichMysql(connection, database, table, byName);
            }
        } catch (Exception ignored) {
            // Complementario: sin estos campos la interfaz solo deja de ofrecer «Modificar columna».
        }
    }

    private static void enrichPostgres(Connection connection, String schema, String table,
                                       Map<String, BridgeObject> byName) throws SQLException {
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT a.attname, format_type(a.atttypid, a.atttypmod), a.attidentity::text, "
                        + "a.attgenerated::text FROM pg_catalog.pg_attribute a "
                        + "WHERE a.attrelid = to_regclass(quote_ident(?) || '.' || quote_ident(?)) "
                        + "AND a.attnum > 0 AND NOT a.attisdropped")) {
            statement.setString(1, schema == null || schema.isEmpty() ? "public" : schema);
            statement.setString(2, table);
            try (ResultSet rows = statement.executeQuery()) {
                while (rows.next()) {
                    BridgeObject column = byName.get(rows.getString(1));
                    if (column == null) continue;
                    column.put("column_type", rows.getString(2))
                            .put("identity", nullToEmpty(rows.getString(3)))
                            .put("generated", !nullToEmpty(rows.getString(4)).isEmpty());
                }
            }
        }
    }

    private static void enrichMysql(Connection connection, String database, String table,
                                    Map<String, BridgeObject> byName) throws SQLException {
        DatabaseMetaData meta = connection.getMetaData();
        boolean mariaDb = meta.getDatabaseProductVersion().toLowerCase(Locale.ROOT).contains("mariadb");
        String catalog = database == null || database.isEmpty() ? connection.getCatalog() : database;
        try (PreparedStatement statement = connection.prepareStatement(
                "SELECT COLUMN_NAME, COLUMN_TYPE, COLUMN_DEFAULT, EXTRA, COLLATION_NAME, "
                        + "GENERATION_EXPRESSION FROM information_schema.COLUMNS "
                        + "WHERE TABLE_SCHEMA = ? AND TABLE_NAME = ?")) {
            statement.setString(1, catalog);
            statement.setString(2, table);
            try (ResultSet rows = statement.executeQuery()) {
                while (rows.next()) {
                    BridgeObject column = byName.get(rows.getString(1));
                    if (column == null) continue;
                    String extra = nullToEmpty(rows.getString(4));
                    String collation = nullToEmpty(rows.getString(5));
                    boolean generated = !nullToEmpty(rows.getString(6)).isEmpty()
                            || GENERATED_COLUMN.matcher(extra).find();
                    column.put("column_type", rows.getString(2))
                            .put("default_sql", DirectJson.nullable(
                                    mysqlDefaultSql(mariaDb, rows.getString(3), extra)))
                            .put("collation", COLLATION.matcher(collation).matches() ? collation : "")
                            .put("on_update", onUpdate(extra))
                            .put("invisible", extra.toUpperCase(Locale.ROOT).contains("INVISIBLE"))
                            .put("generated", generated);
                }
            }
        }
    }

    /**
     * Valor predeterminado como fragmento SQL listo para {@code DEFAULT ...}, o {@code null}
     * si la columna no tiene. MariaDB ya lo publica como SQL ({@code 'texto'}, {@code 5},
     * {@code current_timestamp()}, {@code NULL}). MySQL publica el literal sin comillas y,
     * con {@code DEFAULT_GENERATED}, la expresión con {@code \} y {@code '} escapadas.
     */
    static String mysqlDefaultSql(boolean mariaDb, String columnDefault, String extra) {
        if (columnDefault == null) return null;
        if (mariaDb) return columnDefault;
        if (extra != null && extra.toUpperCase(Locale.ROOT).contains("DEFAULT_GENERATED")) {
            String expression = unescapeBackslashes(columnDefault);
            return CURRENT_TIMESTAMP.matcher(expression).matches() ? expression : "(" + expression + ")";
        }
        return "'" + columnDefault.replace("\\", "\\\\").replace("'", "''") + "'";
    }

    /** {@code on update CURRENT_TIMESTAMP(3)} → {@code CURRENT_TIMESTAMP(3)}; vacío si no hay. */
    static String onUpdate(String extra) {
        Matcher matcher = ON_UPDATE.matcher(extra == null ? "" : extra);
        return matcher.find() ? matcher.group(1) : "";
    }

    static String unescapeBackslashes(String value) {
        StringBuilder result = new StringBuilder(value.length());
        for (int i = 0; i < value.length(); i++) {
            char current = value.charAt(i);
            if (current == '\\' && i + 1 < value.length()) current = value.charAt(++i);
            result.append(current);
        }
        return result.toString();
    }

    /** Regla referencial de {@link DatabaseMetaData#getImportedKeys} como palabra SQL. */
    static String referentialRule(int rule) {
        switch (rule) {
            case DatabaseMetaData.importedKeyCascade: return "CASCADE";
            case DatabaseMetaData.importedKeySetNull: return "SET NULL";
            case DatabaseMetaData.importedKeySetDefault: return "SET DEFAULT";
            case DatabaseMetaData.importedKeyRestrict: return "RESTRICT";
            default: return "NO ACTION";
        }
    }

    private static String nullToEmpty(String value) {
        return value == null ? "" : value;
    }
}
