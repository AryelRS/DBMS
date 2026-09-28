package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertThrows;

import org.json.JSONObject;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

public class DebugSeedTest {
    @Rule public TemporaryFolder folder = new TemporaryFolder();

    private static final String SEED = "{\"conexiones\":["
            + "{\"id\":\"ajeno\",\"name\":\"Pruebas PostgreSQL\",\"dbType\":\"postgres\",\"host\":\"127.0.0.1\","
            + "\"port\":55432,\"database\":\"dbms_datos\",\"username\":\"dbms_app\",\"password\":\"secreto-1\","
            + "\"ssl\":false,\"sslMode\":\"disable\",\"connectionMode\":\"direct\"},"
            + "{\"name\":\"Pruebas MySQL\",\"dbType\":\"mysql\",\"host\":\"127.0.0.1\",\"port\":53307,"
            + "\"database\":\"dbms_datos\",\"username\":\"dbms_app\",\"password\":\"secreto-2\","
            + "\"ssl\":false,\"sslMode\":\"disable\",\"connectionMode\":\"direct\"}]}";

    private File write(String content) throws Exception {
        File file = new File(folder.getRoot(), DirectDebugSeed.FILE_NAME);
        Files.write(file.toPath(), content.getBytes(StandardCharsets.UTF_8));
        return file;
    }

    @Test
    public void prepareReusesIdOfConnectionWithSameName() throws Exception {
        List<JSONObject> existing = Collections.singletonList(
                new JSONObject().put("id", "guardada").put("name", "Pruebas MySQL"));
        List<JSONObject> drafts = DirectDebugSeed.prepare(SEED, existing);
        assertEquals(2, drafts.size());
        // El id del archivo nunca se usa: evitaría sobrescribir otra conexión.
        assertFalse(drafts.get(0).has("id"));
        assertEquals("guardada", drafts.get(1).getString("id"));
        assertEquals("secreto-2", drafts.get(1).getString("password"));
        assertFalse(drafts.get(0).getBoolean("sshEnabled"));
    }

    @Test
    public void prepareRejectsInvalidContentWithoutQuotingIt() {
        IllegalArgumentException notJson = assertThrows(IllegalArgumentException.class,
                () -> DirectDebugSeed.prepare("contraseña-filtrada", Collections.emptyList()));
        assertFalse(notJson.getMessage().contains("contraseña-filtrada"));
        IllegalArgumentException notObject = assertThrows(IllegalArgumentException.class,
                () -> DirectDebugSeed.prepare("{\"conexiones\":[\"secreto\"]}", Collections.emptyList()));
        assertFalse(notObject.getMessage().contains("secreto"));
        assertThrows(IllegalArgumentException.class,
                () -> DirectDebugSeed.prepare("{\"otra\":[]}", Collections.emptyList()));
        assertThrows(IllegalArgumentException.class, () -> DirectDebugSeed.prepare(
                SEED.replace("55432", "0"), Collections.emptyList()));
        String many = "{\"conexiones\":[" + String.join(",", Collections.nCopies(11, "{}")) + "]}";
        assertThrows(IllegalArgumentException.class,
                () -> DirectDebugSeed.prepare(many, Collections.emptyList()));
    }

    @Test
    public void consumeReadsOnlyDebuggableBuildsAndAlwaysDeletes() throws Exception {
        File file = write(SEED);
        assertEquals(SEED, DirectDebugSeed.consume(file, true));
        assertFalse(file.exists());
        assertNull(DirectDebugSeed.consume(file, true));

        File release = write(SEED);
        assertNull(DirectDebugSeed.consume(release, false));
        assertFalse(release.exists());
    }

    @Test
    public void consumeDeletesOversizedFileWithoutReading() throws Exception {
        char[] big = new char[70 * 1024];
        Arrays.fill(big, 'x');
        File file = write(new String(big));
        assertThrows(IllegalArgumentException.class, () -> DirectDebugSeed.consume(file, true));
        assertFalse(file.exists());
    }
}
