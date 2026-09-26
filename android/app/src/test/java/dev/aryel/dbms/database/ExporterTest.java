/* Añadido para DBMS Flutter el 25-09-2026: exportación completa de resultados.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import java.io.File;
import java.io.InputStream;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.Statement;
import java.sql.Timestamp;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.IntConsumer;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

import javax.xml.parsers.DocumentBuilder;
import javax.xml.parsers.DocumentBuilderFactory;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;
import org.w3c.dom.Document;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

public class ExporterTest {

    // ---- Lógica pura, sin E/S ----

    @Test
    public void assertExportAllowedAcceptsReadOnlySqlAndKnownFormats() {
        DirectJdbcExporter.assertExportAllowed("SELECT 1", "csv");
        DirectJdbcExporter.assertExportAllowed("  select * from t  ", "json");
        DirectJdbcExporter.assertExportAllowed("WITH x AS (SELECT 1) SELECT * FROM x", "xlsx");
    }

    @Test
    public void assertExportAllowedRejectsWriteStatements() {
        IllegalArgumentException error = assertThrows(IllegalArgumentException.class,
                () -> DirectJdbcExporter.assertExportAllowed("DELETE FROM t", "csv"));
        assertTrue(error.getMessage().contains("solo admite consultas de lectura"));
    }

    @Test
    public void assertExportAllowedRejectsUnsupportedFormat() {
        IllegalArgumentException error = assertThrows(IllegalArgumentException.class,
                () -> DirectJdbcExporter.assertExportAllowed("SELECT 1", "pdf"));
        assertTrue(error.getMessage().contains("Formato"));
    }

    @Test
    public void clampMaxRowsAppliesDefaultAndAbsoluteCeiling() {
        assertEquals(1_000_000, DirectJdbcExporter.clampMaxRows(0, "csv"));
        assertEquals(1_000_000, DirectJdbcExporter.clampMaxRows(-5, "json"));
        assertEquals(500, DirectJdbcExporter.clampMaxRows(500, "csv"));
        assertEquals(1_000_000, DirectJdbcExporter.clampMaxRows(5_000_000, "json"));
    }

    @Test
    public void clampMaxRowsAppliesXlsxSheetCeiling() {
        assertEquals(1_000_000, DirectJdbcExporter.clampMaxRows(0, "xlsx"));
        assertEquals(1_048_575, DirectJdbcExporter.clampMaxRows(2_000_000, "xlsx"));
    }

    @Test
    public void mimeTypeMatchesEachFormat() {
        assertEquals("text/csv", DirectJdbcExporter.mimeType("csv"));
        assertEquals("application/json", DirectJdbcExporter.mimeType("json"));
        assertEquals(
                "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                DirectJdbcExporter.mimeType("xlsx"));
    }

    @Test
    public void classifyMapsJdbcValuesToExportCells() throws Exception {
        assertEquals(DirectJdbcExporter.ExportCell.Kind.NULL, DirectJdbcExporter.classify(null).kind);

        DirectJdbcExporter.ExportCell binary = DirectJdbcExporter.classify(new byte[]{1, 2, 3});
        assertEquals(DirectJdbcExporter.ExportCell.Kind.TEXT, binary.kind);
        assertTrue(binary.text.startsWith("base64:"));

        DirectJdbcExporter.ExportCell bool = DirectJdbcExporter.classify(Boolean.TRUE);
        assertEquals(DirectJdbcExporter.ExportCell.Kind.BOOLEAN, bool.kind);
        assertTrue(bool.bool);

        // Sin notación científica ni pérdida de precisión.
        DirectJdbcExporter.ExportCell decimal =
                DirectJdbcExporter.classify(new BigDecimal("0.000000123456789012345"));
        assertEquals(DirectJdbcExporter.ExportCell.Kind.NUMBER, decimal.kind);
        assertEquals("0.000000123456789012345", decimal.text);

        DirectJdbcExporter.ExportCell bigInt =
                DirectJdbcExporter.classify(new BigInteger("123456789012345678901234567890"));
        assertEquals(DirectJdbcExporter.ExportCell.Kind.NUMBER, bigInt.kind);
        assertEquals("123456789012345678901234567890", bigInt.text);

        DirectJdbcExporter.ExportCell integer = DirectJdbcExporter.classify(42);
        assertEquals(DirectJdbcExporter.ExportCell.Kind.NUMBER, integer.kind);
        assertEquals("42", integer.text);

        DirectJdbcExporter.ExportCell date =
                DirectJdbcExporter.classify(Timestamp.valueOf("2024-01-01 00:00:00"));
        assertEquals(DirectJdbcExporter.ExportCell.Kind.TEXT, date.kind);
        assertEquals("2024-01-01 00:00:00.0", date.text);

        DirectJdbcExporter.ExportCell fallback = DirectJdbcExporter.classify(new Object() {
            @Override
            public String toString() {
                return "obj";
            }
        });
        assertEquals(DirectJdbcExporter.ExportCell.Kind.TEXT, fallback.kind);
        assertEquals("obj", fallback.text);
    }

    // ---- CSV ----

    @Test
    public void writeAllCsvHasBomCrlfQuotingNullCellsAndFormulaGuard() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(
                Arrays.asList("id", "nota"),
                Arrays.asList(
                        Arrays.asList(1, "hola"),
                        Arrays.asList(2, null),
                        Arrays.asList(3, "=SUM(A1:A2)"),
                        Arrays.asList(4, "con \"comillas\" y, coma"),
                        Arrays.asList(5, "-fuera de rango")));
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();

        DirectJdbcExporter.Result result =
                DirectJdbcExporter.writeAll(resultSet.asProxy(), file, "csv", 100, null);

        assertEquals(5, result.rows);
        assertEquals(2, result.columns);
        assertFalse(result.truncated);

        byte[] bytes = Files.readAllBytes(file.toPath());
        assertEquals((byte) 0xEF, bytes[0]);
        assertEquals((byte) 0xBB, bytes[1]);
        assertEquals((byte) 0xBF, bytes[2]);
        String text = new String(bytes, 3, bytes.length - 3, StandardCharsets.UTF_8);
        String expected = "\"id\",\"nota\"\r\n"
                + "\"1\",\"hola\"\r\n"
                + "\"2\",\r\n"
                + "\"3\",\"'=SUM(A1:A2)\"\r\n"
                + "\"4\",\"con \"\"comillas\"\" y, coma\"\r\n"
                + "\"5\",\"'-fuera de rango\"\r\n";
        assertEquals(expected, text);
    }

    @Test
    public void writeAllStopsAtMaxRowsAndMarksTruncated() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(5));
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();

        DirectJdbcExporter.Result result =
                DirectJdbcExporter.writeAll(resultSet.asProxy(), file, "csv", 3, null);

        assertEquals(3, result.rows);
        assertTrue(result.truncated);
    }

    @Test
    public void writeAllCsvStopsAtByteCapAndKeepsWellFormedRows() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(50));
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();

        DirectJdbcExporter.Result result =
                DirectJdbcExporter.writeAll(resultSet.asProxy(), file, "csv", 1000, null, 60);

        assertTrue(result.truncated);
        assertTrue(result.rows < 50);
        byte[] bytes = Files.readAllBytes(file.toPath());
        String text = new String(bytes, 3, bytes.length - 3, StandardCharsets.UTF_8);
        String[] lines = text.split("\r\n");
        // Cabecera + result.rows líneas de datos, cada una bien formada (par de comillas).
        assertEquals(1 + result.rows, lines.length);
        for (String line : lines) {
            assertTrue(line, line.startsWith("\""));
        }
    }

    // ---- JSON ----

    @Test
    public void writeAllJsonRoundTripsNumbersBooleansNullsAndEscapedText() throws Exception {
        String tricky = "línea1\nlínea2\tcon \"comillas\" y \\barra\\";
        FakeResultSet resultSet = FakeResultSet.of(
                Arrays.asList("id", "activo", "saldo", "nota"),
                Arrays.asList(
                        Arrays.asList(1, true, new BigDecimal("1234.500000000000001"), tricky),
                        Arrays.asList(2, false, null, null)));
        File file = File.createTempFile("export", ".json");
        file.deleteOnExit();

        DirectJdbcExporter.Result result =
                DirectJdbcExporter.writeAll(resultSet.asProxy(), file, "json", 100, null);

        assertEquals(2, result.rows);
        assertEquals(4, result.columns);
        assertFalse(result.truncated);

        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
        // El número exacto viaja como token JSON, nunca entre comillas.
        assertTrue(text.contains(",1234.500000000000001,"));
        assertFalse(text.contains("\"1234.500000000000001\""));

        JSONObject parsed = new JSONObject(text);
        assertEquals(Arrays.asList("id", "activo", "saldo", "nota"), toStringList(parsed.getJSONArray("columns")));
        JSONArray rows = parsed.getJSONArray("rows");
        assertEquals(2, rows.length());

        JSONArray row0 = rows.getJSONArray(0);
        assertEquals(1, row0.getInt(0));
        assertTrue(row0.getBoolean(1));
        // El decimal debe llegar como Number (token JSON sin comillas), no como String; la
        // exactitud de los dígitos ya se comprobó arriba sobre el texto crudo del archivo,
        // porque org.json puede representar internamente el número con menos precisión.
        assertTrue("el decimal debe llegar como Number, no como String", row0.get(2) instanceof Number);
        assertEquals(tricky, row0.getString(3));

        JSONArray row1 = rows.getJSONArray(1);
        assertEquals(2, row1.getInt(0));
        assertFalse(row1.getBoolean(1));
        assertTrue(row1.isNull(2));
        assertTrue(row1.isNull(3));
    }

    @Test
    public void writeAllJsonStopsAtByteCapButFileStaysValidJson() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(50));
        File file = File.createTempFile("export", ".json");
        file.deleteOnExit();

        DirectJdbcExporter.Result result =
                DirectJdbcExporter.writeAll(resultSet.asProxy(), file, "json", 1000, null, 40);

        assertTrue(result.truncated);
        assertTrue(result.rows < 50);
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
        JSONObject parsed = new JSONObject(text);
        assertEquals(result.rows, parsed.getJSONArray("rows").length());
    }

    // ---- XLSX ----

    @Test
    public void writeAllXlsxProducesValidZipWithTypedCellsInAllParts() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(
                Arrays.asList("id", "activo", "saldo", "nota"),
                Arrays.asList(
                        Arrays.asList(1, true, new BigDecimal("10.50"), "texto & <raro> \"comillas\""),
                        Arrays.asList(2, false, null, null)));
        File file = File.createTempFile("export", ".xlsx");
        file.deleteOnExit();

        DirectJdbcExporter.Result result =
                DirectJdbcExporter.writeAll(resultSet.asProxy(), file, "xlsx", 100, null);

        assertEquals(2, result.rows);
        DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
        try (ZipFile zip = new ZipFile(file)) {
            for (String name : Arrays.asList(
                    "[Content_Types].xml", "_rels/.rels", "xl/workbook.xml",
                    "xl/_rels/workbook.xml.rels", "xl/worksheets/sheet1.xml")) {
                ZipEntry entry = zip.getEntry(name);
                assertNotNull("Falta la parte " + name, entry);
                DocumentBuilder builder = factory.newDocumentBuilder();
                try (InputStream input = zip.getInputStream(entry)) {
                    assertNotNull(builder.parse(input)); // lanza si el XML no es válido
                }
            }

            Document sheet;
            DocumentBuilder builder = factory.newDocumentBuilder();
            try (InputStream input = zip.getInputStream(zip.getEntry("xl/worksheets/sheet1.xml"))) {
                sheet = builder.parse(input);
            }
            NodeList rows = sheet.getElementsByTagName("row");
            assertEquals(3, rows.getLength()); // cabecera + 2 filas

            Element headerRow = (Element) rows.item(0);
            NodeList headerCells = headerRow.getElementsByTagName("c");
            assertEquals(4, headerCells.getLength());
            assertEquals("id", textOf((Element) headerCells.item(0)));

            Element dataRow1 = (Element) rows.item(1);
            NodeList cells1 = dataRow1.getElementsByTagName("c");
            assertEquals(4, cells1.getLength());
            Element idCell = (Element) cells1.item(0);
            assertFalse(idCell.hasAttribute("t"));
            assertEquals("1", idCell.getElementsByTagName("v").item(0).getTextContent());
            Element boolCell = (Element) cells1.item(1);
            assertEquals("b", boolCell.getAttribute("t"));
            assertEquals("1", boolCell.getElementsByTagName("v").item(0).getTextContent());
            Element saldoCell = (Element) cells1.item(2);
            assertFalse(saldoCell.hasAttribute("t"));
            assertEquals("10.50", saldoCell.getElementsByTagName("v").item(0).getTextContent());
            Element notaCell = (Element) cells1.item(3);
            assertEquals("inlineStr", notaCell.getAttribute("t"));
            assertEquals("texto & <raro> \"comillas\"", textOf(notaCell));

            Element dataRow2 = (Element) rows.item(2);
            NodeList cells2 = dataRow2.getElementsByTagName("c");
            // saldo y nota son NULL: la celda se omite por completo.
            assertEquals(2, cells2.getLength());
        }
    }

    @Test
    public void writeAllXlsxStopsAtByteCapAndKeepsValidZip() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(50));
        File file = File.createTempFile("export", ".xlsx");
        file.deleteOnExit();

        DirectJdbcExporter.Result result =
                DirectJdbcExporter.writeAll(resultSet.asProxy(), file, "xlsx", 1000, null, 500);

        assertTrue(result.truncated);
        assertTrue(result.rows < 50);
        try (ZipFile zip = new ZipFile(file)) {
            ZipEntry entry = zip.getEntry("xl/worksheets/sheet1.xml");
            assertNotNull(entry);
            try (InputStream input = zip.getInputStream(entry)) {
                assertNotNull(DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(input));
            }
        }
    }

    @Test
    public void xlsxColumnLettersFollowBase26Sequence() {
        assertEquals("A", DirectXlsxWriter.columnLetters(1));
        assertEquals("Z", DirectXlsxWriter.columnLetters(26));
        assertEquals("AA", DirectXlsxWriter.columnLetters(27));
        assertEquals("AZ", DirectXlsxWriter.columnLetters(52));
        assertEquals("BA", DirectXlsxWriter.columnLetters(53));
    }

    @Test
    public void xlsxSanitizeXmlStripsControlCharsKeepsTabNewlineAndValidSurrogatePairs() {
        String input = "a\u0000b\u0007c\td\ne";
        assertEquals("abc\td\ne", DirectXlsxWriter.sanitizeXml(input));

        String emoji = "x😀y"; // 😀 par subrogado válido
        assertEquals(emoji, DirectXlsxWriter.sanitizeXml(emoji));

        String lonelyHighSurrogate = "x\uD83Dy"; // subrogado alto suelto: se descarta
        assertEquals("xy", DirectXlsxWriter.sanitizeXml(lonelyHighSurrogate));
    }

    @Test
    public void xlsxTruncateKeepsSurrogatePairsIntact() {
        StringBuilder builder = new StringBuilder();
        for (int i = 0; i < 5; i++) builder.append("ab");
        builder.append("😀"); // par subrogado justo en el límite de corte
        String text = builder.toString();
        String truncated = DirectXlsxWriter.truncate(text, 11);
        assertEquals(10, truncated.length());
        assertFalse(Character.isHighSurrogate(truncated.charAt(truncated.length() - 1)));
    }

    @Test
    public void xlsxEscapeXmlTextEscapesReservedCharacters() {
        assertEquals("&amp;&lt;&gt;&quot;&apos;", DirectXlsxWriter.escapeXmlText("&<>\"'"));
    }

    // ---- Cancelación ----

    @Test
    public void writeAllThrowsWhenCancelledMidLoop() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(5));
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();
        DirectJdbcExporter.ExportState state = new DirectJdbcExporter.ExportState();
        state.cancelled.set(true);

        assertThrows(DirectJdbcExporter.ExportCancelled.class, () -> DirectJdbcExporter.writeAll(
                resultSet.asProxy(), file, "csv", 100, state));
    }

    @Test
    public void cancelOnUnknownOrEmptyExecutionIdReturnsFalse() {
        DirectJdbcExporter exporter = new DirectJdbcExporter();
        assertFalse(exporter.cancel("no-existe"));
        assertFalse(exporter.cancel(""));
        assertFalse(exporter.cancel(null));
    }

    @Test
    public void cancelDuringReadDeletesThePartialFileAndReportsTheSpanishMessage() throws Exception {
        DirectJdbcExporter exporter = new DirectJdbcExporter();
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(5));
        // La segunda fila, al leerse, cancela la exportación desde "otro hilo" (el botón
        // Cancelar de Flutter llama a exporter.cancel(executionId) mientras se transmite).
        resultSet.onNext = index -> {
            if (index == 1) exporter.cancel("export-1");
        };
        FakeConnection connection = new FakeConnection(resultSet);
        JSONObject config = new JSONObject().put("dbType", "postgres");
        File file = File.createTempFile("export", ".csv");
        // Sin deleteOnExit(): comprobamos que runOnConnection lo borra explícitamente.

        IllegalArgumentException error = assertThrows(IllegalArgumentException.class, () -> exporter.runOnConnection(
                connection.proxy(), config, "", "SELECT * FROM t", null, file, "csv", 100, "export-1"));

        assertEquals("Exportación cancelada.", error.getMessage());
        assertFalse(file.exists());
        assertTrue(connection.plainStatement.cancelled);
    }

    // ---- runOnConnection: postgres/mysql streaming, esquema y parámetros ----

    @Test
    public void runOnConnectionSetsPostgresAutoCommitFalseAndFetchSize() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(2));
        FakeConnection connection = new FakeConnection(resultSet);
        JSONObject config = new JSONObject().put("dbType", "postgres");
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();

        DirectJdbcExporter.Result result = new DirectJdbcExporter().runOnConnection(
                connection.proxy(), config, "", "SELECT * FROM t", null, file, "csv", 100, "");

        assertEquals(2, result.rows);
        assertTrue(connection.readOnly);
        assertFalse("postgres necesita autocommit desactivado para el cursor del servidor", connection.autoCommit);
        assertEquals(Integer.valueOf(1000), connection.plainStatement.fetchSize);
    }

    @Test
    public void runOnConnectionKeepsMysqlAutoCommitButStillSetsFetchSize() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(2));
        FakeConnection connection = new FakeConnection(resultSet);
        JSONObject config = new JSONObject().put("dbType", "mysql");
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();

        new DirectJdbcExporter().runOnConnection(
                connection.proxy(), config, "", "SELECT * FROM t", null, file, "csv", 100, "");

        assertTrue("MySQL/MariaDB transmite por lotes solo con fetchSize", connection.autoCommit);
        assertEquals(Integer.valueOf(1000), connection.plainStatement.fetchSize);
    }

    @Test
    public void runOnConnectionAppliesPostgresSchemaThroughParameterizedStatement() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(1));
        FakeConnection connection = new FakeConnection(resultSet);
        JSONObject config = new JSONObject().put("dbType", "postgres");
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();

        new DirectJdbcExporter().runOnConnection(
                connection.proxy(), config, "ventas", "SELECT * FROM t", null, file, "csv", 100, "");

        assertEquals(1, connection.preparedStatements.size());
        FakePreparedStatement schemaStatement = connection.preparedStatements.get(0);
        assertTrue(schemaStatement.sql.contains("set_config"));
        assertTrue(schemaStatement.sql.contains("quote_ident"));
        assertEquals("ventas", schemaStatement.boundParameters.get(1));
    }

    @Test
    public void mysqlAndSqlServerNeverReceiveASchemaStatement() throws Exception {
        for (String type : new String[]{"mysql", "sqlserver"}) {
            FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(1));
            FakeConnection connection = new FakeConnection(resultSet);
            JSONObject config = new JSONObject().put("dbType", type);
            File file = File.createTempFile("export", ".csv");
            file.deleteOnExit();

            new DirectJdbcExporter().runOnConnection(
                    connection.proxy(), config, "ventas", "SELECT * FROM t", null, file, "csv", 100, "");

            assertTrue(connection.preparedStatements.isEmpty());
        }
    }

    @Test
    public void runOnConnectionBindsParametersOnThePreparedQueryStatement() throws Exception {
        FakeResultSet resultSet = FakeResultSet.of(Arrays.asList("n"), rowsOfSingleColumn(1));
        FakeConnection connection = new FakeConnection(resultSet);
        JSONObject config = new JSONObject().put("dbType", "mysql");
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();
        JSONArray parameters = new JSONArray().put("hola").put(42);

        DirectJdbcExporter.Result result = new DirectJdbcExporter().runOnConnection(
                connection.proxy(), config, "", "SELECT * FROM t WHERE a = ? AND b = ?", parameters,
                file, "csv", 100, "");

        assertEquals(1, result.rows);
        assertEquals(1, connection.preparedStatements.size());
        FakePreparedStatement queryStatement = connection.preparedStatements.get(0);
        assertEquals("hola", queryStatement.boundParameters.get(1));
        assertEquals(42, queryStatement.boundParameters.get(2));
    }

    @Test
    public void runOnConnectionRejectsStatementsWithoutAResultSet() throws Exception {
        FakeConnection connection = new FakeConnection(null);
        connection.plainStatement.hasRows = false;
        JSONObject config = new JSONObject().put("dbType", "postgres");
        File file = File.createTempFile("export", ".csv");
        file.deleteOnExit();

        IllegalArgumentException error = assertThrows(IllegalArgumentException.class,
                () -> new DirectJdbcExporter().runOnConnection(
                        connection.proxy(), config, "", "SELECT 1", null, file, "csv", 100, ""));
        assertTrue(error.getMessage().contains("no devolvió resultados"));
    }

    // ---- Utilidades de prueba ----

    private static List<List<Object>> rowsOfSingleColumn(int count) {
        List<List<Object>> rows = new ArrayList<>();
        for (int i = 0; i < count; i++) rows.add(Arrays.asList((Object) ("valor-" + i)));
        return rows;
    }

    private static List<String> toStringList(JSONArray array) throws org.json.JSONException {
        List<String> result = new ArrayList<>();
        for (int i = 0; i < array.length(); i++) result.add(array.getString(i));
        return result;
    }

    private static String textOf(Element cell) {
        NodeList t = cell.getElementsByTagName("t");
        return t.getLength() == 0 ? "" : t.item(0).getTextContent();
    }

    // ---- Dobles de prueba basados en Proxy, siguiendo el estilo de ScriptRunnerTest ----

    private static final class FakeResultSet {
        final List<String> columns;
        final List<List<Object>> rows;
        int cursor = -1;
        IntConsumer onNext;

        private FakeResultSet(List<String> columns, List<List<Object>> rows) {
            this.columns = columns;
            this.rows = rows;
        }

        static FakeResultSet of(List<String> columns, List<List<Object>> rows) {
            return new FakeResultSet(columns, rows);
        }

        ResultSet asProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "getMetaData":
                        return metadataProxy();
                    case "next":
                        cursor++;
                        boolean hasNext = cursor < rows.size();
                        if (hasNext && onNext != null) onNext.accept(cursor);
                        return hasNext;
                    case "getObject":
                        return rows.get(cursor).get((Integer) args[0] - 1);
                    case "close":
                        return null;
                    default:
                        return null;
                }
            };
            return (ResultSet) Proxy.newProxyInstance(
                    ResultSet.class.getClassLoader(), new Class<?>[]{ResultSet.class}, handler);
        }

        private ResultSetMetaData metadataProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "getColumnCount":
                        return columns.size();
                    case "getColumnLabel":
                        return columns.get((Integer) args[0] - 1);
                    default:
                        return null;
                }
            };
            return (ResultSetMetaData) Proxy.newProxyInstance(
                    ResultSetMetaData.class.getClassLoader(), new Class<?>[]{ResultSetMetaData.class}, handler);
        }
    }

    /** Sentencia simple (sin parámetros), devuelta por {@code Connection.createStatement()}. */
    private static final class FakeStatement {
        FakeResultSet resultSet;
        boolean hasRows = true;
        boolean cancelled;
        boolean closed;
        Integer fetchSize;

        FakeStatement(FakeResultSet resultSet) {
            this.resultSet = resultSet;
        }

        Statement asProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "setFetchSize":
                        fetchSize = (Integer) args[0];
                        return null;
                    case "setQueryTimeout":
                        return null;
                    case "execute":
                        return hasRows;
                    case "getResultSet":
                        return resultSet == null ? null : resultSet.asProxy();
                    case "cancel":
                        cancelled = true;
                        return null;
                    case "close":
                        closed = true;
                        return null;
                    default:
                        return null;
                }
            };
            return (Statement) Proxy.newProxyInstance(
                    Statement.class.getClassLoader(), new Class<?>[]{Statement.class}, handler);
        }
    }

    private static final class FakePreparedStatement {
        final String sql;
        final Map<Integer, Object> boundParameters = new LinkedHashMap<>();
        FakeResultSet resultSet;

        FakePreparedStatement(String sql) {
            this.sql = sql;
        }

        PreparedStatement asProxy() {
            InvocationHandler handler = (proxy, method, args) -> {
                switch (method.getName()) {
                    case "setObject":
                    case "setString":
                        boundParameters.put((Integer) args[0], args[1]);
                        return null;
                    case "setFetchSize":
                    case "setQueryTimeout":
                        return null;
                    case "execute":
                        return !sql.contains("set_config");
                    case "getResultSet":
                        return resultSet == null ? null : resultSet.asProxy();
                    case "cancel":
                    case "close":
                        return null;
                    default:
                        return null;
                }
            };
            return (PreparedStatement) Proxy.newProxyInstance(
                    PreparedStatement.class.getClassLoader(), new Class<?>[]{PreparedStatement.class}, handler);
        }
    }

    private static final class FakeConnection implements InvocationHandler {
        boolean autoCommit = true;
        boolean readOnly;
        final FakeResultSet resultSet;
        final FakeStatement plainStatement;
        final List<FakePreparedStatement> preparedStatements = new ArrayList<>();

        FakeConnection(FakeResultSet resultSet) {
            this.resultSet = resultSet;
            this.plainStatement = new FakeStatement(resultSet);
        }

        Connection proxy() {
            return (Connection) Proxy.newProxyInstance(
                    Connection.class.getClassLoader(), new Class<?>[]{Connection.class}, this);
        }

        @Override
        public Object invoke(Object proxy, Method method, Object[] args) {
            switch (method.getName()) {
                case "setReadOnly":
                    readOnly = (Boolean) args[0];
                    return null;
                case "setAutoCommit":
                    autoCommit = (Boolean) args[0];
                    return null;
                case "createStatement":
                    return plainStatement.asProxy();
                case "prepareStatement":
                    FakePreparedStatement prepared = new FakePreparedStatement((String) args[0]);
                    prepared.resultSet = resultSet;
                    preparedStatements.add(prepared);
                    return prepared.asProxy();
                case "close":
                    return null;
                default:
                    return null;
            }
        }
    }
}
