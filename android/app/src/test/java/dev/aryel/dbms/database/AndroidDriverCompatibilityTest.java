/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;

import com.mongodb.management.JMXMBeanServer;

import org.bson.Document;
import org.postgresql.jdbc.PgDatabaseMetaData;
import org.postgresql.util.PGPropertyMaxResultBufferParser;
import org.junit.Test;

public class AndroidDriverCompatibilityTest {
    @Test
    public void postgresResultBufferParserUsesAndroidRuntimeMemory() throws Exception {
        assertEquals(-1L, PGPropertyMaxResultBufferParser.parseProperty(null));
        assertEquals(1_000L, PGPropertyMaxResultBufferParser.parseProperty("1K"));
        assertEquals(
                (long) (Runtime.getRuntime().maxMemory() * 0.1),
                PGPropertyMaxResultBufferParser.parseProperty("10percent"));
    }

    /**
     * Android no incluye closeOnCompletion() en las interfaces java.sql (JDBC 4.1).
     * El JAR adaptado debe llamar al método de PgStatement, no al de la interfaz.
     */
    @Test
    public void postgresMetadataAvoidsJdbc41InterfaceMethods() throws Exception {
        byte[] bytes;
        try (java.io.InputStream input = PgDatabaseMetaData.class.getResourceAsStream(
                "PgDatabaseMetaData.class")) {
            bytes = readAll(input);
        }
        java.util.List<String> references = methodReferences(bytes);
        org.junit.Assert.assertFalse(references.toString(),
                references.contains("I java/sql/Statement.closeOnCompletion()V"));
        org.junit.Assert.assertFalse(references.toString(),
                references.contains("I java/sql/PreparedStatement.closeOnCompletion()V"));
        org.junit.Assert.assertTrue(references.toString(),
                references.contains("M org/postgresql/jdbc/PgStatement.closeOnCompletion()V"));
    }

    private static byte[] readAll(java.io.InputStream input) throws java.io.IOException {
        java.io.ByteArrayOutputStream output = new java.io.ByteArrayOutputStream();
        byte[] buffer = new byte[8192];
        for (int read; (read = input.read(buffer)) > 0; ) output.write(buffer, 0, read);
        return output.toByteArray();
    }

    /** Referencias a métodos del pool de constantes: «I|M propietario.nombreDescriptor». */
    private static java.util.List<String> methodReferences(byte[] bytes) throws java.io.IOException {
        java.io.DataInputStream data = new java.io.DataInputStream(new java.io.ByteArrayInputStream(bytes));
        data.skipBytes(8);
        int count = data.readUnsignedShort();
        Object[] pool = new Object[count];
        int[][] refs = new int[count][];
        for (int index = 1; index < count; index++) {
            int tag = data.readUnsignedByte();
            switch (tag) {
                case 1: pool[index] = data.readUTF(); break;
                case 7: case 8: case 16: case 19: case 20: refs[index] = new int[]{tag, data.readUnsignedShort()}; break;
                case 3: case 4: data.skipBytes(4); break;
                case 5: case 6: data.skipBytes(8); index++; break;
                case 9: case 10: case 11: case 12:
                    refs[index] = new int[]{tag, data.readUnsignedShort(), data.readUnsignedShort()}; break;
                case 15: data.skipBytes(3); break;
                case 17: case 18: data.skipBytes(4); break;
                default: throw new java.io.IOException("Etiqueta desconocida " + tag);
            }
        }
        java.util.List<String> result = new java.util.ArrayList<>();
        for (int[] ref : refs) {
            if (ref == null || (ref[0] != 10 && ref[0] != 11)) continue;
            String owner = (String) pool[refs[ref[1]][1]];
            int[] nameAndType = refs[ref[2]];
            result.add((ref[0] == 11 ? "I " : "M ") + owner + "." + pool[nameAndType[1]] + pool[nameAndType[2]]);
        }
        return result;
    }

    @Test
    public void mongoJmxReplacementIsSafeWithoutJavaManagementModule() {
        JMXMBeanServer server = new JMXMBeanServer();
        server.registerMBean(new Object(), "dbx:type=Android");
        server.unregisterMBean("dbx:type=Android");
    }

    @Test
    public void mongoDocumentsUseCanonicalExtendedJsonForLosslessEditing() {
        String json = DirectMongoConnection.extendedJson(
                new Document("_id", 7L).append("count", 5L));

        org.junit.Assert.assertTrue(json.contains("\"$numberLong\""));
        Document roundTrip = Document.parse(json);
        org.junit.Assert.assertTrue(roundTrip.get("_id") instanceof Long);
        org.junit.Assert.assertTrue(roundTrip.get("count") instanceof Long);
    }

    @Test
    public void mongoScramAuthenticatorCanResolveItsSaslBaseClass() throws Exception {
        Class<?> saslClient = Class.forName("javax.security.sasl.SaslClient");
        Class<?> base = Class.forName(
                "com.mongodb.internal.connection.SaslAuthenticator$SaslClientImpl");
        Class<?> scram = Class.forName(
                "com.mongodb.internal.connection.ScramShaAuthenticator$ScramShaSaslClient");

        org.junit.Assert.assertTrue(saslClient.isAssignableFrom(base));
        org.junit.Assert.assertTrue(base.isAssignableFrom(scram));
    }
}
