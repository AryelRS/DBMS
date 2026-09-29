/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español, ajustes de seguridad/compatibilidad,
 * SELECT ... INTO como escritura y límite de filas seguro en SQL Server.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;

final class DirectSqlSafety {
    private static final Set<String> READ_PREFIXES = new HashSet<>(Arrays.asList(
            "select", "with", "show", "describe", "desc", "explain", "pragma", "values"));
    private static final Set<String> WRITE_KEYWORDS = new HashSet<>(Arrays.asList(
            "insert", "update", "delete", "merge", "replace", "upsert", "create", "alter",
            "drop", "truncate", "grant", "revoke", "call", "execute", "exec", "copy",
            "vacuum", "reindex", "attach", "detach", "load",
            // SELECT ... INTO crea tablas (PostgreSQL, SQL Server) o escribe archivos
            // en el servidor (MySQL INTO OUTFILE/DUMPFILE).
            "into"));

    private DirectSqlSafety() {}

    /**
     * Si se puede limitar el número de filas con {@code Statement.setMaxRows}. jTDS lo
     * implementa con {@code SET ROWCOUNT}, que en SQL Server también limita INSERT,
     * UPDATE y DELETE: solo se aplica allí a sentencias de lectura. Los demás
     * controladores lo limitan en el cliente o solo en SELECT.
     */
    static boolean canLimitRows(String dbType, String sql) {
        return !"sqlserver".equals(dbType) || isReadOnlySql(sql);
    }

    static boolean isReadOnlySql(String sql) {
        String normalized = sql
                .replaceAll("(?s)/\\*.*?\\*/", " ")
                .replaceAll("(?m)--[^\\n]*$", " ")
                .toLowerCase(Locale.ROOT)
                .trim();
        String withoutTrailingDelimiter = normalized.replaceFirst(";\\s*$", "");
        if (withoutTrailingDelimiter.contains(";")) return false;
        int end = normalized.indexOf(' ');
        int newline = normalized.indexOf('\n');
        if (end < 0 || (newline >= 0 && newline < end)) end = newline;
        String first = end < 0 ? normalized : normalized.substring(0, end);
        if (!READ_PREFIXES.contains(first)) return false;
        for (String keyword : WRITE_KEYWORDS) {
            if (normalized.matches("(?s).*\\b" + keyword + "\\b.*")) return false;
        }
        return true;
    }
}
