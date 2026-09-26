package dev.aryel.dbms.database;

import android.content.Context;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedWriter;
import java.io.Closeable;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.sql.Blob;
import java.sql.Clob;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.sql.Statement;
import java.time.temporal.TemporalAccessor;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Pattern;

/**
 * Ejecuta la consulta completa (no solo la página) en modo lectura y escribe las filas
 * directamente en un archivo de la caché privada, sin pasarlas por Flutter. Conexión
 * dedicada (nunca el grupo): el estado de sesión (search_path, streaming) no debe
 * filtrarse a otra petición. Cancelable mediante el mismo {@code executionId} que usan
 * {@link DirectJdbcQueryRunner} y {@link DirectJdbcScriptRunner}.
 */
final class DirectJdbcExporter {
    static final int DEFAULT_MAX_ROWS = 1_000_000;
    static final int ABSOLUTE_MAX_ROWS = 1_000_000;
    /** Límite físico de una hoja de cálculo (1.048.576 filas totales, fila 1 = cabecera). */
    static final int XLSX_MAX_DATA_ROWS = 1_048_575;
    static final long MAX_BYTES = 256L * 1024 * 1024;
    static final long STALE_FILE_AGE_MS = 24L * 60 * 60 * 1000;
    private static final Set<String> SUPPORTED_FORMATS =
            new HashSet<>(Arrays.asList("csv", "json", "xlsx"));

    private final ExportRegistry running = new ExportRegistry();

    /** Autoridad de seguridad y de formato, sin abrir ninguna conexión. */
    static void assertExportAllowed(String sql, String format) {
        if (!DirectSqlSafety.isReadOnlySql(sql)) {
            throw new IllegalArgumentException("La exportación completa solo admite consultas de lectura.");
        }
        if (!SUPPORTED_FORMATS.contains(format)) {
            throw new IllegalArgumentException("Formato de exportación no admitido.");
        }
    }

    /**
     * El valor por defecto (cuando no se pide un {@code maxRows} concreto) es 1.000.000
     * para todos los formatos. El tope que puede pedir explícitamente el llamador es
     * ese mismo 1.000.000 en CSV/JSON, pero en XLSX sube al límite físico de la hoja
     * (1.048.575 filas de datos): Excel admite algo más que el máximo general.
     */
    static int clampMaxRows(int requested, String format) {
        int ceiling = "xlsx".equals(format) ? XLSX_MAX_DATA_ROWS : ABSOLUTE_MAX_ROWS;
        return requested <= 0 ? DEFAULT_MAX_ROWS : Math.min(requested, ceiling);
    }

    BridgeObject execute(
            Context context,
            JSONObject config,
            String database,
            String schema,
            String sql,
            JSONArray parameters,
            String format,
            String executionId,
            int requestedMaxRows) throws Exception {
        assertExportAllowed(sql, format);
        int maxRows = clampMaxRows(requestedMaxRows, format);
        File dir = exportsDir(context);
        cleanStale(dir);
        File file = new File(dir, "export-" + UUID.randomUUID() + "." + format);
        long started = System.nanoTime();
        try (Connection connection = DirectJdbcConnectionFactory.open(config, database)) {
            Result result = runOnConnection(
                    connection, config, schema, sql, parameters, file, format, maxRows, executionId);
            return new BridgeObject()
                    .put("exportId", file.getName())
                    .put("mimeType", mimeType(format))
                    .put("rows", result.rows)
                    .put("columns", result.columns)
                    .put("bytes", file.length())
                    .put("truncated", result.truncated)
                    .put("execution_time_ms", (System.nanoTime() - started) / 1_000_000);
        } catch (Throwable error) {
            // Red de seguridad: si DirectJdbcConnectionFactory.open() falla antes de que
            // runOnConnection llegue a crear el archivo, no debe quedar nada residual.
            file.delete();
            if (error instanceof Exception) throw (Exception) error;
            throw (Error) error;
        }
    }

    /**
     * Lógica JDBC sobre una conexión ya abierta (no la cierra); separada de
     * {@link #execute} para poder probarla con una {@link Connection} de prueba, igual
     * que {@code DirectJdbcScriptRunner.runOnConnection}. Registra y retira el
     * {@code executionId} igual que hace el ejecutor de scripts, para que
     * {@link #cancel} pueda cancelarla mientras está en curso.
     */
    Result runOnConnection(
            Connection connection,
            JSONObject config,
            String schema,
            String sql,
            JSONArray parameters,
            File file,
            String format,
            int maxRows,
            String executionId) throws Exception {
        String key = executionId == null || executionId.isEmpty() ? null : executionId;
        ExportState state = key == null ? null : running.register(key);
        try {
            String dbType = config.optString("dbType");
            connection.setReadOnly(true);
            // Postgres necesita un cursor del lado del servidor (autocommit desactivado +
            // fetchSize) para transmitir por lotes; el conector de MySQL/MariaDB transmite
            // por lotes solo con fetchSize, sin tocar autocommit.
            if ("postgres".equals(dbType)) connection.setAutoCommit(false);
            boolean applySchema = "postgres".equals(dbType) && schema != null && !schema.trim().isEmpty();
            if (applySchema) DirectJdbcSchema.setSearchPath(connection, schema.trim());
            try (Statement statement = parameters == null
                    ? connection.createStatement()
                    : connection.prepareStatement(sql)) {
                if (state != null) state.statement = statement;
                // Sin límite: una exportación grande puede tardar; sigue siendo cancelable
                // mediante el registro por executionId (Statement.cancel()).
                statement.setQueryTimeout(0);
                try {
                    statement.setFetchSize(1000);
                } catch (SQLException ignored) {
                    // Controlador sin soporte de streaming explícito: continúa sin él.
                }
                boolean hasRows;
                if (parameters == null) {
                    hasRows = statement.execute(sql);
                } else {
                    DirectJdbcQueryRunner.bindParameters((PreparedStatement) statement, parameters);
                    hasRows = ((PreparedStatement) statement).execute();
                }
                if (!hasRows) {
                    throw new IllegalArgumentException("La consulta no devolvió resultados para exportar.");
                }
                try (ResultSet resultSet = statement.getResultSet()) {
                    return writeAll(resultSet, file, format, maxRows, state);
                }
            }
        } catch (Throwable error) {
            // El archivo parcial (si llegó a crearse) nunca debe quedar a medio escribir.
            file.delete();
            if (state != null && state.cancelled.get()) {
                throw new IllegalArgumentException("Exportación cancelada.");
            }
            if (error instanceof Exception) throw (Exception) error;
            throw (Error) error;
        } finally {
            if (key != null) running.remove(key);
        }
    }

    /**
     * Recorre el {@link ResultSet} y escribe el archivo; no abre ninguna conexión ni
     * toca Android, así que se prueba directamente con un {@code ResultSet} de prueba.
     * No se usa {@code Statement.setMaxRows}: se pide siempre una fila de más que
     * {@code maxRows} para distinguir «se acabaron los datos» de «se alcanzó el límite».
     */
    static Result writeAll(ResultSet resultSet, File file, String format, int maxRows, ExportState state)
            throws Exception {
        return writeAll(resultSet, file, format, maxRows, state, MAX_BYTES);
    }

    /**
     * Sobrecarga con el tope de bytes como parámetro, para que las pruebas puedan
     * fijar un límite pequeño sin escribir cientos de megabytes de datos de prueba.
     */
    static Result writeAll(
            ResultSet resultSet, File file, String format, int maxRows, ExportState state, long maxBytes)
            throws Exception {
        ResultSetMetaData metadata = resultSet.getMetaData();
        int columnCount = metadata.getColumnCount();
        List<String> columnNames = new ArrayList<>(columnCount);
        for (int column = 1; column <= columnCount; column++) columnNames.add(metadata.getColumnLabel(column));
        try (ExportRowWriter writer = createWriter(format, file, maxBytes)) {
            writer.writeHeader(columnNames);
            long rows = 0;
            boolean truncated = false;
            while (resultSet.next()) {
                if (state != null && state.cancelled.get()) throw new ExportCancelled();
                if (rows >= maxRows) {
                    truncated = true;
                    break;
                }
                List<ExportCell> cells = new ArrayList<>(columnCount);
                for (int column = 1; column <= columnCount; column++) {
                    cells.add(classify(resultSet.getObject(column)));
                }
                if (!writer.writeRow(cells)) {
                    truncated = true;
                    break;
                }
                rows++;
            }
            if (state != null && state.cancelled.get()) throw new ExportCancelled();
            return new Result(rows, columnCount, truncated);
        }
    }

    /** Cancela la exportación en curso; usado por el método de puente {@code cancel}. */
    boolean cancel(String executionId) {
        if (executionId == null || executionId.isEmpty()) return false;
        ExportState state = running.get(executionId);
        if (state == null) return false;
        state.cancelled.set(true);
        Statement statement = state.statement;
        if (statement != null) {
            try {
                statement.cancel();
            } catch (Throwable ignored) {
                // Best effort: el bucle principal también consulta la bandera «cancelled».
            }
        }
        return true;
    }

    private static ExportRowWriter createWriter(String format, File file, long maxBytes) throws IOException {
        switch (format) {
            case "csv":
                return new CsvExportWriter(file, maxBytes);
            case "json":
                return new JsonExportWriter(file, maxBytes);
            case "xlsx":
                return new DirectXlsxWriter(file, maxBytes);
            default:
                throw new IllegalArgumentException("Formato de exportación no admitido.");
        }
    }

    static String mimeType(String format) {
        switch (format) {
            case "csv":
                return "text/csv";
            case "json":
                return "application/json";
            case "xlsx":
                return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
            default:
                throw new IllegalArgumentException("Formato de exportación no admitido.");
        }
    }

    private static File exportsDir(Context context) {
        File dir = new File(context.getCacheDir(), "exports");
        if (!dir.exists()) dir.mkdirs();
        return dir;
    }

    private static void cleanStale(File dir) {
        File[] files = dir.listFiles();
        if (files == null) return;
        long cutoff = System.currentTimeMillis() - STALE_FILE_AGE_MS;
        for (File file : files) {
            if (file.lastModified() < cutoff) deleteRecursively(file);
        }
    }

    private static void deleteRecursively(File file) {
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) for (File child : children) deleteRecursively(child);
        }
        file.delete();
    }

    /**
     * Empaqueta un valor JDBC para exportar. Conceptualmente sigue a
     * {@link DirectJdbcQueryRunner#jsonValue}: binarios en base64, fechas con
     * {@code toString()}. Difiere deliberadamente en los decimales: aquí
     * {@link BigDecimal}/{@link BigInteger} se clasifican como número (no como texto),
     * para que JSON los escriba como número exacto sin comillas y CSV/XLSX no les
     * apliquen la protección de fórmulas pensada para texto proveniente de la base.
     */
    static ExportCell classify(Object raw) throws SQLException {
        if (raw == null) return ExportCell.NULL_CELL;
        if (raw instanceof byte[]) {
            return ExportCell.text("base64:" + Base64.getEncoder().encodeToString((byte[]) raw));
        }
        if (raw instanceof Blob) {
            Blob blob = (Blob) raw;
            byte[] bytes = blob.getBytes(1, (int) Math.min(blob.length(), 1_048_576));
            return ExportCell.text("base64:" + Base64.getEncoder().encodeToString(bytes));
        }
        if (raw instanceof Clob) {
            Clob clob = (Clob) raw;
            return ExportCell.text(clob.getSubString(1, (int) Math.min(clob.length(), 1_048_576)));
        }
        if (raw instanceof Boolean) return ExportCell.bool((Boolean) raw);
        if (raw instanceof BigDecimal) return ExportCell.number(((BigDecimal) raw).toPlainString());
        if (raw instanceof BigInteger || raw instanceof Number) return ExportCell.number(raw.toString());
        if (raw instanceof java.util.Date || raw instanceof TemporalAccessor) return ExportCell.text(raw.toString());
        return ExportCell.text(String.valueOf(raw));
    }

    /** Resultado de escribir el archivo: filas y columnas escritas, y si se truncó. */
    static final class Result {
        final long rows;
        final int columns;
        final boolean truncated;

        Result(long rows, int columns, boolean truncated) {
            this.rows = rows;
            this.columns = columns;
            this.truncated = truncated;
        }
    }

    /** Lanzada cuando se detecta cancelación fuera de una espera de red bloqueante. */
    static final class ExportCancelled extends RuntimeException {}

    static final class ExportState {
        final AtomicBoolean cancelled = new AtomicBoolean(false);
        volatile Statement statement;
    }

    /** Registro de exportaciones en curso por executionId, independiente de consultas y scripts. */
    private static final class ExportRegistry {
        private final ConcurrentHashMap<String, ExportState> exports = new ConcurrentHashMap<>();

        ExportState register(String key) {
            ExportState state = new ExportState();
            exports.put(key, state);
            return state;
        }

        ExportState get(String key) {
            return exports.get(key);
        }

        void remove(String key) {
            exports.remove(key);
        }
    }

    /** Valor de celda ya clasificado, independiente del formato de salida. */
    static final class ExportCell {
        enum Kind { NULL, TEXT, NUMBER, BOOLEAN }

        static final ExportCell NULL_CELL = new ExportCell(Kind.NULL, null, false);

        final Kind kind;
        final String text;
        final boolean bool;

        private ExportCell(Kind kind, String text, boolean bool) {
            this.kind = kind;
            this.text = text;
            this.bool = bool;
        }

        static ExportCell text(String value) {
            return new ExportCell(Kind.TEXT, value, false);
        }

        static ExportCell number(String digits) {
            return new ExportCell(Kind.NUMBER, digits, false);
        }

        static ExportCell bool(boolean value) {
            return new ExportCell(Kind.BOOLEAN, null, value);
        }
    }

    /** Escritor de un formato de exportación; escribe siempre a través de {@link #writeRow}. */
    interface ExportRowWriter extends Closeable {
        void writeHeader(List<String> columns) throws IOException;

        /** @return falso si escribirla superaría el tope de bytes; en ese caso no se escribe. */
        boolean writeRow(List<ExportCell> cells) throws IOException;
    }

    /**
     * CSV en UTF-8 con BOM y CRLF. Todas las celdas van entre comillas dobles excepto
     * NULL (celda vacía). Protección de fórmulas idéntica a
     * {@code lib/features/query/result_export.dart}: antepone {@code '} cuando el
     * texto empieza (tras espacios opcionales) por {@code = + @ - \t \r \n}.
     */
    private static final class CsvExportWriter implements ExportRowWriter {
        private static final Pattern FORMULA_PREFIX = Pattern.compile("^\\s*[=+@\\t\\r\\n-]");

        private final OutputStream raw;
        private final long maxBytes;
        private long writtenBytes;

        CsvExportWriter(File file, long maxBytes) throws IOException {
            this.raw = new FileOutputStream(file);
            this.maxBytes = maxBytes;
            byte[] bom = {(byte) 0xEF, (byte) 0xBB, (byte) 0xBF};
            raw.write(bom);
            writtenBytes += bom.length;
        }

        @Override
        public void writeHeader(List<String> columns) throws IOException {
            List<ExportCell> cells = new ArrayList<>(columns.size());
            for (String column : columns) cells.add(ExportCell.text(column));
            byte[] line = buildLine(cells);
            raw.write(line);
            writtenBytes += line.length;
        }

        @Override
        public boolean writeRow(List<ExportCell> cells) throws IOException {
            byte[] line = buildLine(cells);
            if (writtenBytes + line.length > maxBytes) return false;
            raw.write(line);
            writtenBytes += line.length;
            return true;
        }

        private static byte[] buildLine(List<ExportCell> cells) {
            StringBuilder builder = new StringBuilder();
            for (int i = 0; i < cells.size(); i++) {
                if (i > 0) builder.append(',');
                appendCell(builder, cells.get(i));
            }
            builder.append("\r\n");
            return builder.toString().getBytes(StandardCharsets.UTF_8);
        }

        private static void appendCell(StringBuilder builder, ExportCell cell) {
            if (cell.kind == ExportCell.Kind.NULL) return;
            String text;
            switch (cell.kind) {
                case BOOLEAN:
                    text = cell.bool ? "true" : "false";
                    break;
                case NUMBER:
                    text = cell.text;
                    break;
                default:
                    text = cell.text;
                    if (FORMULA_PREFIX.matcher(text).find()) text = "'" + text;
            }
            builder.append('"').append(text.replace("\"", "\"\"")).append('"');
        }

        @Override
        public void close() throws IOException {
            raw.close();
        }
    }

    /** {@code {"columns": [...], "rows": [[...], ...]}} escrito en streaming. */
    private static final class JsonExportWriter implements ExportRowWriter {
        private final BufferedWriter out;
        private final long maxBytes;
        private long writtenBytes;
        private boolean firstRow = true;

        JsonExportWriter(File file, long maxBytes) throws IOException {
            this.out = new BufferedWriter(new OutputStreamWriter(new FileOutputStream(file), StandardCharsets.UTF_8));
            this.maxBytes = maxBytes;
        }

        @Override
        public void writeHeader(List<String> columns) throws IOException {
            StringBuilder builder = new StringBuilder();
            builder.append("{\"columns\":[");
            for (int i = 0; i < columns.size(); i++) {
                if (i > 0) builder.append(',');
                builder.append(jsonString(columns.get(i)));
            }
            builder.append("],\"rows\":[");
            String text = builder.toString();
            out.write(text);
            writtenBytes += text.getBytes(StandardCharsets.UTF_8).length;
        }

        @Override
        public boolean writeRow(List<ExportCell> cells) throws IOException {
            StringBuilder builder = new StringBuilder();
            if (!firstRow) builder.append(',');
            builder.append('[');
            for (int i = 0; i < cells.size(); i++) {
                if (i > 0) builder.append(',');
                appendValue(builder, cells.get(i));
            }
            builder.append(']');
            byte[] bytes = builder.toString().getBytes(StandardCharsets.UTF_8);
            if (writtenBytes + bytes.length > maxBytes) return false;
            out.write(builder.toString());
            writtenBytes += bytes.length;
            firstRow = false;
            return true;
        }

        private static void appendValue(StringBuilder builder, ExportCell cell) {
            switch (cell.kind) {
                case NULL:
                    builder.append("null");
                    return;
                case BOOLEAN:
                    builder.append(cell.bool ? "true" : "false");
                    return;
                case NUMBER:
                    // BigDecimal/entero: dígitos válidos como número JSON, exactos. Los
                    // dobles especiales (Infinity/NaN) no son JSON válido: se degradan a texto.
                    if (cell.text.contains("Infinity") || cell.text.contains("NaN")) {
                        builder.append(jsonString(cell.text));
                    } else {
                        builder.append(cell.text);
                    }
                    return;
                default:
                    builder.append(jsonString(cell.text));
            }
        }

        private static String jsonString(String text) {
            StringBuilder builder = new StringBuilder(text.length() + 2);
            builder.append('"');
            for (int i = 0; i < text.length(); i++) {
                char c = text.charAt(i);
                switch (c) {
                    case '"':
                        builder.append("\\\"");
                        break;
                    case '\\':
                        builder.append("\\\\");
                        break;
                    case '\n':
                        builder.append("\\n");
                        break;
                    case '\r':
                        builder.append("\\r");
                        break;
                    case '\t':
                        builder.append("\\t");
                        break;
                    case '\b':
                        builder.append("\\b");
                        break;
                    case '\f':
                        builder.append("\\f");
                        break;
                    default:
                        if (c < 0x20) builder.append(String.format(Locale.ROOT, "\\u%04x", (int) c));
                        else builder.append(c);
                }
            }
            builder.append('"');
            return builder.toString();
        }

        @Override
        public void close() throws IOException {
            out.write("]}");
            out.close();
        }
    }
}
