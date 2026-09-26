package dev.aryel.dbms.database;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * SpreadsheetML mínimo escrito en streaming con {@link ZipOutputStream}, sin
 * dependencias nuevas: una sola hoja «Resultados», celdas de texto como
 * {@code inlineStr} (sin {@code sharedStrings.xml}, para no tener que reunir las
 * cadenas únicas por adelantado). Las cinco partes fijas son el mínimo que Excel,
 * LibreOffice y Google Sheets reconocen como .xlsx válido.
 */
final class DirectXlsxWriter implements DirectJdbcExporter.ExportRowWriter {
    /** Límite de Excel por celda de texto. */
    private static final int MAX_CELL_TEXT = 32767;

    private final ZipOutputStream zip;
    private final long maxBytes;
    private long writtenBytes;
    private int rowNumber;

    DirectXlsxWriter(File file, long maxBytes) throws IOException {
        this.zip = new ZipOutputStream(new FileOutputStream(file));
        this.maxBytes = maxBytes;
        putEntry("[Content_Types].xml", CONTENT_TYPES);
        putEntry("_rels/.rels", RELS);
        putEntry("xl/workbook.xml", WORKBOOK);
        putEntry("xl/_rels/workbook.xml.rels", WORKBOOK_RELS);
        zip.putNextEntry(new ZipEntry("xl/worksheets/sheet1.xml"));
        writeRaw("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
                + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
                + "<sheetData>");
    }

    @Override
    public void writeHeader(List<String> columns) throws IOException {
        rowNumber = 1;
        StringBuilder row = new StringBuilder();
        row.append("<row r=\"1\">");
        for (int i = 0; i < columns.size(); i++) {
            appendTextCell(row, columnRef(i + 1, 1), columns.get(i));
        }
        row.append("</row>");
        writeRaw(row.toString());
    }

    @Override
    public boolean writeRow(List<DirectJdbcExporter.ExportCell> cells) throws IOException {
        int nextRow = rowNumber + 1;
        StringBuilder row = new StringBuilder();
        row.append("<row r=\"").append(nextRow).append("\">");
        for (int i = 0; i < cells.size(); i++) {
            appendCell(row, columnRef(i + 1, nextRow), cells.get(i));
        }
        row.append("</row>");
        byte[] bytes = row.toString().getBytes(StandardCharsets.UTF_8);
        if (writtenBytes + bytes.length > maxBytes) return false;
        zip.write(bytes);
        writtenBytes += bytes.length;
        rowNumber = nextRow;
        return true;
    }

    @Override
    public void close() throws IOException {
        writeRaw("</sheetData></worksheet>");
        zip.closeEntry();
        zip.close();
    }

    private void putEntry(String name, String content) throws IOException {
        zip.putNextEntry(new ZipEntry(name));
        zip.write(content.getBytes(StandardCharsets.UTF_8));
        zip.closeEntry();
    }

    private void writeRaw(String text) throws IOException {
        byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
        zip.write(bytes);
        writtenBytes += bytes.length;
    }

    private static void appendCell(StringBuilder row, String ref, DirectJdbcExporter.ExportCell cell) {
        switch (cell.kind) {
            case NULL:
                return;
            case BOOLEAN:
                row.append("<c r=\"").append(ref).append("\" t=\"b\"><v>")
                        .append(cell.bool ? 1 : 0).append("</v></c>");
                return;
            case NUMBER:
                row.append("<c r=\"").append(ref).append("\"><v>")
                        .append(escapeXmlText(cell.text)).append("</v></c>");
                return;
            default:
                appendTextCell(row, ref, cell.text);
        }
    }

    private static void appendTextCell(StringBuilder row, String ref, String text) {
        String safe = truncate(sanitizeXml(text == null ? "" : text), MAX_CELL_TEXT);
        row.append("<c r=\"").append(ref).append("\" t=\"inlineStr\"><is><t xml:space=\"preserve\">")
                .append(escapeXmlText(safe)).append("</t></is></c>");
    }

    static String columnRef(int columnIndex, int rowIndex) {
        return columnLetters(columnIndex) + rowIndex;
    }

    /** A, B, ..., Z, AA, AB, ... (base 26 sin dígito cero). */
    static String columnLetters(int index) {
        StringBuilder letters = new StringBuilder();
        while (index > 0) {
            int remainder = (index - 1) % 26;
            letters.insert(0, (char) ('A' + remainder));
            index = (index - 1) / 26;
        }
        return letters.toString();
    }

    /**
     * XML 1.0 solo admite #x9, #xA, #xD, [#x20-#xD7FF], [#xE000-#xFFFD] y
     * [#x10000-#x10FFFF] (par subrogado válido); el resto se descarta.
     */
    static String sanitizeXml(String text) {
        StringBuilder out = new StringBuilder(text.length());
        int length = text.length();
        for (int i = 0; i < length; i++) {
            char c = text.charAt(i);
            if (c == 0x9 || c == 0xA || c == 0xD
                    || (c >= 0x20 && c <= 0xD7FF)
                    || (c >= 0xE000 && c <= 0xFFFD)) {
                out.append(c);
            } else if (Character.isHighSurrogate(c) && i + 1 < length && Character.isLowSurrogate(text.charAt(i + 1))) {
                out.append(c).append(text.charAt(i + 1));
                i++;
            }
            // Otros caracteres (incluidos subrogados sueltos) se descartan.
        }
        return out.toString();
    }

    static String truncate(String text, int maxChars) {
        if (text.length() <= maxChars) return text;
        String cut = text.substring(0, maxChars);
        if (Character.isHighSurrogate(cut.charAt(cut.length() - 1))) cut = cut.substring(0, cut.length() - 1);
        return cut;
    }

    static String escapeXmlText(String text) {
        StringBuilder out = new StringBuilder(text.length());
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            switch (c) {
                case '&':
                    out.append("&amp;");
                    break;
                case '<':
                    out.append("&lt;");
                    break;
                case '>':
                    out.append("&gt;");
                    break;
                case '"':
                    out.append("&quot;");
                    break;
                case '\'':
                    out.append("&apos;");
                    break;
                default:
                    out.append(c);
            }
        }
        return out.toString();
    }

    private static final String CONTENT_TYPES =
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
                    + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
                    + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
                    + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
                    + "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
                    + "<Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
                    + "</Types>";
    private static final String RELS =
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
                    + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
                    + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>"
                    + "</Relationships>";
    private static final String WORKBOOK =
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
                    + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" "
                    + "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">"
                    + "<sheets><sheet name=\"Resultados\" sheetId=\"1\" r:id=\"rId1\"/></sheets>"
                    + "</workbook>";
    private static final String WORKBOOK_RELS =
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
                    + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
                    + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>"
                    + "</Relationships>";
}
