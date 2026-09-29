/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.net.Uri;
import android.util.Log;

import android.content.Context;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodCall;


import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Properties;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Puente Flutter para conexiones directas; las credenciales permanecen en Android. */
public final class DatabaseBridge implements MethodChannel.MethodCallHandler {
    private static final int SSH_KEY_REQUEST = 4701;
    private final Activity activity;
    private final MethodChannel channel;
    private DatabaseCall pendingKeyImport;

    public DatabaseBridge(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        this.channel = new MethodChannel(messenger, "dev.aryel.dbms/database");
        channel.setMethodCallHandler(this);
    }

    private Context getContext() { return activity.getApplicationContext(); }

    @Override
    public void onMethodCall(MethodCall method, MethodChannel.Result result) {
        DatabaseCall call = new DatabaseCall(method.method, method.arguments, result);
        switch (method.method) {
            case "loadWorkspace": loadWorkspace(call); break;
            case "saveWorkspace": saveWorkspace(call); break;
            case "listSshProfiles": listSshProfiles(call); break;
            case "getSshProfile": getSshProfile(call); break;
            case "saveSshProfile": saveSshProfile(call); break;
            case "pinSshHostKey": pinSshHostKey(call); break;
            case "deleteSshProfile": deleteSshProfile(call); break;
            case "listSshKeys": listSshKeys(call); break;
            case "saveSshKey": saveSshKey(call); break;
            case "deleteSshKey": deleteSshKey(call); break;
            case "generateSshKey": generateSshKey(call); break;
            case "installSshPublicKey": installSshPublicKey(call); break;
            case "importSshKeyFile": importSshKeyFile(call); break;
            case "listConnections": listConnections(call); break;
            case "getConnection": getConnection(call); break;
            case "saveConnection": saveConnection(call); break;
            case "deleteConnection": deleteConnection(call); break;
            case "testConnection": testConnection(call); break;
            case "testSshTunnel": testSshTunnel(call); break;
            case "metadata": metadata(call); break;
            case "diagnostics": diagnostics(call); break;
            case "tableTransaction": tableTransaction(call); break;
            case "query": query(call); break;
            case "script": script(call); break;
            case "exportQuery": exportQuery(call); break;
            case "redis": redis(call); break;
            case "mongo": mongo(call); break;
            case "etcd": etcd(call); break;
            case "cancel": cancel(call); break;
            default: result.notImplemented();
        }
    }

    public void loadWorkspace(DatabaseCall call) {
        run(call, () -> {
            String saved = new SecureVaultStore(getContext()).get("workspace.v1");
            return saved == null ? new BridgeObject()
                    .put("favorites", new BridgeArray())
                    .put("history", new BridgeArray())
                    .put("snippets", new BridgeArray()) : new JSONObject(saved);
        });
    }

    public void saveWorkspace(DatabaseCall call) {
        run(call, () -> {
            JSONObject workspace = DirectJson.requiredObject(call, "workspace");
            if (workspace.toString().length() > 4 * 1024 * 1024)
                throw new IllegalArgumentException("El espacio de trabajo supera 4 MB; reduce el historial.");
            new SecureVaultStore(getContext()).put("workspace.v1", workspace.toString());
            return new BridgeObject().put("ok", true);
        });
    }
    private final ExecutorService executor = Executors.newCachedThreadPool();
    // La cola única evita perder índices al guardar perfiles simultáneamente.
    private final ExecutorService storageExecutor = Executors.newSingleThreadExecutor();
    private final DirectJdbcConnectionPool jdbcPool = new DirectJdbcConnectionPool();
    private final DirectJdbcQueryRunner queryRunner = new DirectJdbcQueryRunner(jdbcPool);
    // Los scripts usan una conexión dedicada (nunca el grupo): su estado de sesión
    // (search_path, transacciones) no debe filtrarse a otra petición.
    private final DirectJdbcScriptRunner scriptRunner = new DirectJdbcScriptRunner();
    // También una conexión dedicada: una exportación completa puede tardar y no debe
    // ocupar una conexión del grupo de solo lectura.
    private final DirectJdbcExporter exporter = new DirectJdbcExporter();

    private DirectConnectionStore store() {
        return new DirectConnectionStore(getContext());
    }

    private DirectSshProfileStore sshProfiles() {
        return new DirectSshProfileStore(getContext());
    }

    private DirectSshKeyStore sshKeys() {
        return new DirectSshKeyStore(getContext());
    }

    public void listSshProfiles(DatabaseCall call) {
        run(call, () -> {
            BridgeArray result = new BridgeArray();
            DirectSshProfileStore profiles = sshProfiles();
            for (JSONObject profile : profiles.all()) result.put(profiles.summary(profile));
            return result;
        });
    }

    public void getSshProfile(DatabaseCall call) {
        run(call, () -> {
            JSONObject profile = sshProfiles().get(DirectJson.required(call.getString("id"), "id"));
            if (profile == null) throw new IllegalArgumentException("El perfil SSH no existe");
            return sshProfiles().summary(profile);
        });
    }

    public void saveSshProfile(DatabaseCall call) {
        run(call, () -> {
            DirectSshProfileStore profiles = sshProfiles();
            return profiles.summary(profiles.save(DirectJson.requiredObject(call, "profile")));
        });
    }

    /** Confirma la huella SHA256 observada en un salto sin huella fijada (S6, TOFU). */
    public void pinSshHostKey(DatabaseCall call) {
        run(call, () -> {
            String id = DirectJson.required(call.getString("profileId"), "profileId");
            String fingerprint = DirectJson.required(call.getString("fingerprint"), "fingerprint");
            DirectSshProfileStore profiles = sshProfiles();
            return profiles.summary(profiles.pinHostKey(id, fingerprint));
        });
    }

    public void deleteSshProfile(DatabaseCall call) {
        run(call, () -> {
            String id = DirectJson.required(call.getString("id"), "id");
            for (JSONObject connection : store().all()) {
                if (id.equals(connection.optString("sshProfileId"))) {
                    throw new IllegalArgumentException("El perfil SSH está en uso por la conexión «" + connection.optString("name") + "»");
                }
            }
            if (!sshProfiles().remove(id)) throw new IllegalArgumentException("El perfil SSH no existe");
            return new BridgeObject().put("ok", true);
        });
    }

    public void listSshKeys(DatabaseCall call) {
        run(call, () -> {
            BridgeArray result = new BridgeArray();
            DirectSshProfileStore profiles = sshProfiles();
            for (JSONObject key : sshKeys().all()) {
                BridgeObject summary = DirectSshKeyStore.summary(key);
                summary.put("usageCount", profiles.countProfilesUsingKey(key.optString("id")));
                result.put(summary);
            }
            return result;
        });
    }

    public void saveSshKey(DatabaseCall call) {
        run(call, () -> DirectSshKeyStore.summary(
                sshKeys().save(DirectJson.requiredObject(call, "key"))));
    }

    /** Genera el par en Android; Flutter solo recibe la clave pública y su huella. */
    public void generateSshKey(DatabaseCall call) {
        run(call, () -> DirectSshKeyStore.summary(sshKeys().generate(
                call.getString("name", ""), call.getString("algorithm", "ed25519"))));
    }

    /** Instala o retira la clave pública usando un salto con contraseña y huella fijada. */
    public void installSshPublicKey(DatabaseCall call) {
        run(call, () -> {
            JSONObject key = sshKeys().get(DirectJson.required(call.getString("keyId"), "keyId"));
            if (key == null) throw new IllegalArgumentException("La clave SSH no existe");
            JSONObject profile = sshProfiles().get(DirectJson.required(call.getString("profileId"), "profileId"));
            if (profile == null) throw new IllegalArgumentException("El salto SSH no existe");
            String line = DirectSshKeyStore.restrictedLine(DirectSshKeyStore.publicKeyLine(key));
            return DirectSshKeyInstaller.apply(profile, line, call.getBoolean("remove", false), 15_000);
        });
    }

    /**
     * Prueba solo el salto SSH, sin abrir la base. Acepta un borrador de salto
     * ({@code profile}) o de conexión ({@code connection}); los secretos vacíos
     * se completan con los guardados y nunca vuelven a Flutter.
     */
    public void testSshTunnel(DatabaseCall call) {
        run(call, () -> {
            BridgeObject profile = call.getObject("profile");
            if (profile != null) return DirectSshTunnelProbe.test(sshProfiles().tunnelConfig(profile));
            JSONObject draft = DirectConnectionValidator.normalizeTransport(
                    DirectJson.requiredObject(call, "connection"));
            return DirectSshTunnelProbe.test(effectiveConnection(draft));
        });
    }

    public void deleteSshKey(DatabaseCall call) {
        run(call, () -> {
            String id = DirectJson.required(call.getString("id"), "id");
            String profileName = sshProfiles().firstProfileUsingKey(id);
            if (profileName != null) {
                throw new IllegalArgumentException("La clave SSH está en uso por el salto «" + profileName + "»");
            }
            if (!sshKeys().remove(id)) throw new IllegalArgumentException("La clave SSH no existe");
            return new BridgeObject().put("ok", true);
        });
    }

    /** Abre el selector Android; los bytes de la clave privada permanecen en el proceso nativo. */
    public void importSshKeyFile(DatabaseCall call) {
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        if (pendingKeyImport != null) {
            call.reject("Ya hay una importación de clave SSH abierta.");
            return;
        }
        pendingKeyImport = call;
        try {
            activity.startActivityForResult(intent, SSH_KEY_REQUEST);
        } catch (Exception error) {
            pendingKeyImport = null;
            call.reject("No se pudo abrir el selector de documentos.");
        }
    }

    public boolean onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != SSH_KEY_REQUEST) return false;
        DatabaseCall call = pendingKeyImport;
        pendingKeyImport = null;
        if (call != null) handleSshKeyFile(call, resultCode, data);
        return true;
    }

    private void handleSshKeyFile(DatabaseCall call, int resultCode, Intent data) {
        if (resultCode != Activity.RESULT_OK
                || data == null
                || data.getData() == null) {
            call.reject("No se seleccionó un archivo de clave privada SSH");
            return;
        }
        Uri uri = data.getData();
        run(call, () -> {
            String privateKey = readPrivateKey(uri);
            JSONObject incoming = new JSONObject()
                    .put("name", DirectJson.required(call.getString("name"), "Nombre de la clave SSH"))
                    .put("privateKey", privateKey)
                    .put("privateKeyPassphrase", call.getString("passphrase", ""));
            String id = call.getString("id", "").trim();
            if (!id.isEmpty()) incoming.put("id", id);
            return DirectSshKeyStore.summary(sshKeys().save(incoming));
        });
    }

    private String readPrivateKey(Uri uri) throws Exception {
        try (InputStream input = getContext().getContentResolver().openInputStream(uri);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            if (input == null) throw new IllegalArgumentException("No se pudo leer el archivo de clave privada SSH");
            byte[] buffer = new byte[8192];
            int total = 0;
            int read;
            while ((read = input.read(buffer)) != -1) {
                total += read;
                if (total > 256 * 1024) throw new IllegalArgumentException("El archivo de clave privada SSH no puede superar 256 KB");
                output.write(buffer, 0, read);
            }
            return new String(output.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    public void listConnections(DatabaseCall call) {
        run(call, () -> {
            importDebugSeed();
            BridgeArray result = new BridgeArray();
            for (JSONObject config : store().all()) result.put(DirectConnectionValidator.summary(config));
            return result;
        });
    }

    public void getConnection(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("id"));
            BridgeObject result = DirectConnectionValidator.summary(config);
            result.put("username", config.optString("username"));
            result.put("hasPassword", !config.optString("password").isEmpty());
            // Certificado público de la CA: no es secreto y se edita en el formulario.
            result.put("sslRootCert", config.optString("sslRootCert"));
            result.put("keepaliveIntervalSecs", config.optInt("keepaliveIntervalSecs", 30));
            result.put("proxyEnabled", config.optBoolean("proxyEnabled", false));
            result.put("proxyHost", config.optString("proxyHost"));
            result.put("proxyPort", config.optInt("proxyPort", 8080));
            result.put("proxyUsername", config.optString("proxyUsername"));
            result.put("hasProxyPassword", !config.optString("proxyPassword").isEmpty());
            result.put("sshEnabled", config.optBoolean("sshEnabled", false));
            result.put("sshProfileId", config.optString("sshProfileId"));
            result.put("sshHost", config.optString("sshHost"));
            result.put("sshPort", config.optInt("sshPort", 22));
            result.put("sshUsername", config.optString("sshUsername"));
            result.put("sshHostKeyFingerprint", config.optString("sshHostKeyFingerprint"));
            result.put("hasSshPassword", !config.optString("sshPassword").isEmpty());
            result.put("sshAuthMethod", config.optString("sshAuthMethod", "password"));
            result.put("hasSshPrivateKey", !config.optString("sshPrivateKey").isEmpty());
            result.put("hasSshPrivateKeyPassphrase", !config.optString("sshPrivateKeyPassphrase").isEmpty());
            result.put("connectionString", "");
            result.put("hasConnectionString", !config.optString("connectionString").isEmpty());
            result.put("tunnelLayerCount",
                    (config.optBoolean("sshEnabled", false) ? 1 : 0)
                            + (config.optBoolean("proxyEnabled", false) ? 1 : 0));
            return result;
        });
    }

    public void saveConnection(DatabaseCall call) {
        run(call, () -> {
            JSONObject draft = DirectConnectionValidator.normalizeTransport(
                    DirectJson.requiredObject(call, "connection"));
            DirectConnectionValidator.validateDraft(effectiveConnection(draft));
            return DirectConnectionValidator.summary(store().save(draft));
        });
    }

    public void deleteConnection(DatabaseCall call) {
        run(call, () -> {
            if (!store().remove(DirectJson.required(call.getString("id"), "id"))) {
                throw new IllegalArgumentException("La conexión no existe");
            }
            return new BridgeObject().put("ok", true);
        });
    }

    public void testConnection(DatabaseCall call) {
        run(call, () -> {
            JSONObject draft = DirectConnectionValidator.normalizeTransport(
                    DirectJson.requiredObject(call, "connection"));
            // Diagnóstico por fases; los errores se devuelven como pasos, no como excepción.
            return DirectConnectionProbe.test(effectiveConnection(draft), isDebuggable());
        });
    }

    private boolean isDebuggable() {
        return (getContext().getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0;
    }

    /**
     * Conexiones de las bases desechables de {@code scripts/pruebas_datos.py}. Un error
     * no impide listar las conexiones ya guardadas; el mensaje nunca incluye secretos.
     */
    private void importDebugSeed() {
        try {
            int imported = DirectDebugSeed.importIfPresent(
                    getContext().getFilesDir(), isDebuggable(), store());
            if (imported > 0) Log.i("DBMS-Precarga", "Conexiones de prueba precargadas: " + imported);
        } catch (Exception error) {
            Log.w("DBMS-Precarga", "Precarga descartada: " + DirectErrors.friendlyMessage(error));
        }
    }

    public void metadata(DatabaseCall call) {
        run(call, () -> DirectJdbcMetadata.load(
                jdbcPool,
                requiredConfig(call.getString("connectionId")),
                DirectJson.required(call.getString("kind"), "kind"),
                call.getString("database", ""),
                call.getString("schema", ""),
                call.getString("table", ""),
                call.getString("filter", ""),
                call.getInt("limit", 100),
                call.getInt("offset", 0)));
    }

    public void diagnostics(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            String action = DirectJson.required(call.getString("action"), "action");
            String database = call.getString("database", DirectJson.optionalDatabase(config));
            if ("sessions".equals(action) || "locks".equals(action)) {
                return DirectJdbcDiagnostics.list(config, database, action);
            }
            if (config.optBoolean("readOnly", false)) {
                throw new IllegalArgumentException("La conexión es de solo lectura; no permite cancelar ni terminar sesiones");
            }
            if (!call.getBoolean("confirmedAction", false)) {
                throw new IllegalArgumentException("Confirma explícitamente la operación sobre la sesión");
            }
            if (config.optBoolean("isProduction", false)
                    && !config.optString("name").equals(call.getString("productionConfirmation", ""))) {
                throw new IllegalArgumentException("Escribe el nombre completo de la conexión de producción antes de continuar");
            }
            return DirectJdbcDiagnostics.interrupt(
                    config,
                    database,
                    action,
                    DirectJson.required(call.getString("sessionId"), "sessionId"));
        });
    }

    public void tableTransaction(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            if (config.optBoolean("readOnly", false)) {
                throw new IllegalArgumentException("La conexión es de solo lectura; no permite enviar transacciones de edición");
            }
            if (!call.getBoolean("confirmedWrite", false)) {
                throw new IllegalArgumentException("Confirma todos los cambios antes de enviar la transacción");
            }
            if (config.optBoolean("isProduction", false)
                    && !config.optString("name").equals(call.getString("productionConfirmation", ""))) {
                throw new IllegalArgumentException("Escribe el nombre completo de la conexión de producción antes de enviar cambios");
            }
            BridgeArray changes = call.getArray("changes");
            if (changes == null) throw new IllegalArgumentException("La lista de cambios no puede estar vacía");
            return DirectJdbcTableTransaction.execute(
                    config,
                    call.getString("database", DirectJson.optionalDatabase(config)),
                    call.getString("schema", ""),
                    DirectJson.required(call.getString("table"), "table"),
                    changes);
        });
    }

    public void query(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            String sql = DirectJson.required(call.getString("sql"), "sql").trim();
            boolean readOnly = call.getBoolean("readOnly", true);
            boolean readOnlySql = DirectSqlSafety.isReadOnlySql(sql);
            assertQueryAllowed(
                    config.optBoolean("readOnly", false),
                    config.optBoolean("isProduction", false),
                    config.optString("name"),
                    readOnly,
                    readOnlySql,
                    call.getBoolean("confirmedWrite", false),
                    call.getString("productionConfirmation", ""));
            return queryRunner.execute(
                    config,
                    call.getString("database", ""),
                    call.getString("schema", ""),
                    sql,
                    call.getString("executionId", ""),
                    call.getInt("offset", 0),
                    call.getInt("pageSize", 50),
                    readOnly, call.getArray("parameters"));
        });
    }

    /**
     * Ejecuta un script de varias sentencias con una conexión dedicada. La seguridad
     * se evalúa por completo antes de abrir la conexión: en modo de solo lectura
     * cualquier sentencia de escritura rechaza el script entero.
     */
    public void script(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            List<String> statements = DirectJdbcScriptRunner.parseStatements(call.getArray("statements"));
            boolean readOnly = call.getBoolean("readOnly", true);
            boolean transaction = call.getBoolean("transaction", false);
            DirectJdbcScriptRunner.assertScriptAllowed(
                    config.optBoolean("readOnly", false),
                    config.optBoolean("isProduction", false),
                    config.optString("name"),
                    readOnly,
                    transaction,
                    statements,
                    call.getBoolean("confirmedWrite", false),
                    call.getString("productionConfirmation", ""));
            return scriptRunner.execute(
                    config,
                    call.getString("database", ""),
                    call.getString("schema", ""),
                    statements,
                    call.getString("executionId", ""),
                    readOnly,
                    transaction,
                    call.getBoolean("stopOnError", true),
                    call.getInt("pageSize", 100));
        });
    }

    /**
     * Exporta el resultado COMPLETO de una consulta de lectura (no solo la página) a
     * un archivo de la caché privada, sin pasarlo por Flutter. Reutiliza la conexión
     * guardada como {@code query}/{@code script}; la seguridad de solo lectura se
     * valida dentro de {@link DirectJdbcExporter} antes de abrir la conexión.
     */
    public void exportQuery(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            String sql = DirectJson.required(call.getString("sql"), "sql").trim();
            return exporter.execute(
                    getContext(),
                    config,
                    call.getString("database", ""),
                    call.getString("schema", ""),
                    sql,
                    call.getArray("parameters"),
                    DirectJson.required(call.getString("format"), "format"),
                    call.getString("executionId", ""),
                    call.getInt("maxRows", DirectJdbcExporter.DEFAULT_MAX_ROWS));
        });
    }

    public void redis(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            if (!"redis".equals(config.optString("dbType"))) {
                throw new IllegalArgumentException("La conexión no es Redis");
            }
            String action = DirectJson.required(call.getString("action"), "action");
            String database = call.getString("database", DirectJson.optionalDatabase(config));
            if (DirectRedisActions.isWriteAction(action)) DirectRedisActions.assertWriteAllowed(config, call);
            return DirectRedisActions.execute(config, database, action, call);
        });
    }

    public void mongo(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            if (!"mongodb".equals(config.optString("dbType"))) {
                throw new IllegalArgumentException("La conexión no es MongoDB");
            }
            String action = DirectJson.required(call.getString("action"), "action");
            if (DirectMongoActions.isWriteAction(action)) DirectMongoActions.assertWriteAllowed(config, call);
            return DirectMongoActions.execute(config, action, call);
        });
    }

    public void etcd(DatabaseCall call) {
        run(call, () -> {
            JSONObject config = requiredConfig(call.getString("connectionId"));
            if (!"etcd".equals(config.optString("dbType"))) {
                throw new IllegalArgumentException("La conexión no es etcd");
            }
            String action = DirectJson.required(call.getString("action"), "action");
            if (DirectEtcdActions.isWriteAction(action)) DirectEtcdActions.assertWriteAllowed(config, call);
            return DirectEtcdActions.execute(config, action, call);
        });
    }

    public void cancel(DatabaseCall call) {
        run(call, () -> {
            boolean queryCancelled = queryRunner.cancel(call.getString("executionId")).optBoolean("cancelled", false);
            boolean scriptCancelled = scriptRunner.cancel(call.getString("executionId"));
            boolean exportCancelled = exporter.cancel(call.getString("executionId"));
            return new BridgeObject().put("cancelled", queryCancelled || scriptCancelled || exportCancelled);
        });
    }

    public void close() {
        channel.setMethodCallHandler(null);
        if (pendingKeyImport != null) {
            pendingKeyImport.reject("Se cerró la actividad durante la importación.");
            pendingKeyImport = null;
        }
        jdbcPool.closeAll();
        executor.shutdownNow();
        storageExecutor.shutdown();
    }

    static boolean isReadOnlySql(String sql) {
        return DirectSqlSafety.isReadOnlySql(sql);
    }

    /**
     * Toda solicitud avanzada puede escribir. La clasificación SQL añade un filtro
     * al modo seguro, pero nunca sustituye las restricciones de solo lectura
     * ni las confirmaciones de producción.
     */
    static void assertQueryAllowed(
            boolean connectionReadOnly,
            boolean production,
            String connectionName,
            boolean requestedReadOnly,
            boolean classifiedReadOnly,
            boolean confirmedWrite,
            String productionConfirmation) {
        if (requestedReadOnly) {
            if (!classifiedReadOnly) {
                throw new IllegalArgumentException("El modo de solo lectura bloqueó una sentencia que podría modificar datos");
            }
            return;
        }
        if (connectionReadOnly) {
            throw new IllegalArgumentException("La conexión es de solo lectura; no permite ejecutar SQL avanzado");
        }
        if (!confirmedWrite) {
            throw new IllegalArgumentException("Confirma la ejecución antes de ejecutar SQL avanzado");
        }
        if (production
                && !connectionName.equals(productionConfirmation == null ? "" : productionConfirmation)) {
            throw new IllegalArgumentException("Escribe el nombre completo de la conexión de producción antes de ejecutar SQL avanzado");
        }
    }

    static void applySecurityProperties(Properties properties, String type, boolean ssl, String sslMode) {
        DirectJdbcConnectionFactory.applySecurityProperties(properties, type, ssl, sslMode);
    }

    private JSONObject requiredConfig(String id) throws Exception {
        JSONObject config = store().get(DirectJson.required(id, "connectionId"));
        if (config == null) throw new IllegalArgumentException("La conexión no existe");
        return sshProfiles().applyToConnection(config);
    }

    private JSONObject effectiveConnection(JSONObject incoming) throws Exception {
        return sshProfiles().applyToConnection(withStoredSecrets(incoming));
    }

    private JSONObject withStoredSecrets(JSONObject incoming) throws Exception {
        String id = incoming.optString("id", "").trim();
        if (id.isEmpty()) return incoming;
        JSONObject existing = store().get(id);
        if (existing == null) return incoming;
        JSONObject effective = new JSONObject(incoming.toString());
        for (String name : new String[]{
                "password", "proxyPassword", "sshPassword", "sshPrivateKey",
                "sshPrivateKeyPassphrase", "connectionString"}) {
            if (effective.optString(name, "").isEmpty() && !existing.optString(name, "").isEmpty()) {
                effective.put(name, existing.get(name));
            }
        }
        return effective;
    }

    private interface Task {
        Object execute() throws Exception;
    }

    private void run(DatabaseCall call, Task task) {
        (call.usesStorageQueue() ? storageExecutor : executor).execute(() -> {
            try {
                Object value = task.execute();
                BridgeObject result = new BridgeObject();
                result.put("data", value);
                call.resolve(result);
            } catch (DirectSshUnknownHostKeyException unknown) {
                // Código propio con campo estructurado: huella y salto no son secretos,
                // a diferencia del resto de causas que nunca se detallan a Flutter.
                call.rejectSshUnknownHostKey(unknown);
            } catch (Throwable error) {
                String message = DirectErrors.friendlyMessage(error);
                Exception reportable = error instanceof Exception
                        ? (Exception) error : new RuntimeException(message, error);
                call.reject(message, reportable);
            }
        });
    }
}
