/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package dev.aryel.dbms.database;

import com.mongodb.ConnectionString;
import com.mongodb.MongoClientSettings;
import com.mongodb.MongoCredential;
import com.mongodb.ServerAddress;
import com.mongodb.client.MongoClient;
import com.mongodb.client.MongoClients;
import com.mongodb.client.MongoCollection;
import com.mongodb.client.MongoCursor;
import com.mongodb.client.result.DeleteResult;
import com.mongodb.client.result.UpdateResult;

import org.bson.Document;
import org.bson.json.JsonMode;
import org.bson.json.JsonWriterSettings;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.TimeUnit;

import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/**
 * Crea clientes MongoDB de vida corta dentro del proceso Android.
 *
 * <p>Las credenciales y URI no salen hacia Flutter; cada operación cierra el cliente y sus conexiones.
 */
final class DirectMongoConnection {
    private static final JsonWriterSettings EXTENDED_JSON = JsonWriterSettings.builder()
            .outputMode(JsonMode.EXTENDED)
            .build();

    private DirectMongoConnection() {}

    static void test(JSONObject config) throws Exception {
        withClient(config, client -> {
            client.getDatabase(targetDatabase(config, connectionString(config)))
                    .runCommand(new Document("ping", 1));
            return null;
        });
    }

    static List<String> databases(JSONObject config) throws Exception {
        return withClient(config, client -> {
            List<String> names = new ArrayList<>();
            for (String name : client.listDatabaseNames()) names.add(name);
            return names;
        });
    }

    static List<String> collections(JSONObject config, String database) throws Exception {
        return withClient(config, client -> {
            List<String> names = new ArrayList<>();
            for (String name : client.getDatabase(required(database, "Base de datos")).listCollectionNames()) {
                names.add(name);
            }
            return names;
        });
    }

    static Page documents(
            JSONObject config,
            String database,
            String collection,
            String filterJson,
            int offset,
            int limit) throws Exception {
        Document filter = parseDocument(filterJson, "Filtro de consulta");
        int safeOffset = Math.max(0, offset);
        int safeLimit = Math.min(100, Math.max(1, limit));
        return withClient(config, client -> {
            MongoCollection<Document> target = collection(client, database, collection);
            List<String> documents = new ArrayList<>();
            boolean hasMore = false;
            // Leer un documento adicional detecta otra página; no se devuelve a Flutter.
            try (MongoCursor<Document> cursor = target.find(filter)
                    .skip(safeOffset)
                    .limit(safeLimit + 1)
                    .iterator()) {
                while (cursor.hasNext()) {
                    if (documents.size() >= safeLimit) {
                        hasMore = true;
                        break;
                    }
                    documents.add(extendedJson(cursor.next()));
                }
            }
            return new Page(documents, safeOffset, safeLimit, hasMore);
        });
    }

    static String insert(
            JSONObject config,
            String database,
            String collection,
            String documentJson) throws Exception {
        Document document = parseDocument(documentJson, "Documento nuevo");
        return withClient(config, client -> {
            collection(client, database, collection).insertOne(document);
            return extendedJson(document);
        });
    }

    static long replace(
            JSONObject config,
            String database,
            String collection,
            String originalJson,
            String replacementJson) throws Exception {
        Document original = parseDocument(originalJson, "Documento original");
        Document replacement = parseDocument(replacementJson, "Documento modificado");
        Object identity = requiredIdentity(original);
        // El reemplazo fija el _id original para evitar insertar o modificar otro documento.
        if (!replacement.containsKey("_id")) {
            replacement.put("_id", identity);
        } else if (!identity.equals(replacement.get("_id"))) {
            throw new IllegalArgumentException("No se permite modificar el _id del documento MongoDB");
        }
        return withClient(config, client -> {
            UpdateResult result = collection(client, database, collection)
                    .replaceOne(new Document("_id", identity), replacement);
            if (result.getMatchedCount() != 1) {
                throw new IllegalArgumentException("El documento original no existe o cambió su _id; actualiza e inténtalo de nuevo");
            }
            return result.getModifiedCount();
        });
    }

    static long delete(
            JSONObject config,
            String database,
            String collection,
            String originalJson) throws Exception {
        Object identity = requiredIdentity(parseDocument(originalJson, "Documento por eliminar"));
        return withClient(config, client -> {
            DeleteResult result = collection(client, database, collection)
                    .deleteOne(new Document("_id", identity));
            if (result.getDeletedCount() != 1) {
                throw new IllegalArgumentException("El documento original no existe; actualiza e inténtalo de nuevo");
            }
            return result.getDeletedCount();
        });
    }

    private static <T> T withClient(JSONObject config, ClientTask<T> task) throws Exception {
        String uri = config.optString("connectionString").trim();
        boolean routed = config.optBoolean("sshEnabled", false) || config.optBoolean("proxyEnabled", false);
        if (!uri.isEmpty() && routed) {
            throw new IllegalArgumentException("La URI MongoDB no admite túneles SSH/HTTP de Android; indica servidor, puerto y usuario");
        }

        int timeoutMillis = Math.max(1, config.optInt("connectTimeoutSecs", 10)) * 1_000;
        if (!uri.isEmpty()) {
            // El controlador oficial interpreta réplicas, SRV y authSource de la URI.
            ConnectionString connectionString = new ConnectionString(uri);
            MongoClientSettings.Builder builder = MongoClientSettings.builder()
                    .applyConnectionString(connectionString)
                    .applyToClusterSettings(settings ->
                            settings.serverSelectionTimeout(timeoutMillis, TimeUnit.MILLISECONDS))
                    .applyToSocketSettings(settings ->
                            settings.connectTimeout(timeoutMillis, TimeUnit.MILLISECONDS)
                                    .readTimeout(timeoutMillis, TimeUnit.MILLISECONDS));
            applyFormCredentialWhenUriHasNone(builder, connectionString, config);
            try (MongoClient client = MongoClients.create(builder.build())) {
                return task.execute(client);
            }
        }

        String host = config.optString("host");
        int port = config.optInt("port", 27017);
        String sslMode = config.optString("sslMode", "verify-full");
        if (routed && config.optBoolean("ssl", false) && "verify-full".equals(sslMode)) {
            throw new IllegalArgumentException("MongoDB no puede verificar el nombre original del servidor a través del túnel Android; usa verificar certificado o solo cifrar");
        }
        DirectTransport.Route route = DirectTransport.open(config, host, port);
        try {
            // Con formulario, abrir primero el túnel SSH/proxy y conectar MongoDB a su extremo local.
            MongoClientSettings.Builder builder = MongoClientSettings.builder()
                    .applyToClusterSettings(settings ->
                            settings.hosts(Collections.singletonList(new ServerAddress(route.host, route.port)))
                                    .serverSelectionTimeout(timeoutMillis, TimeUnit.MILLISECONDS))
                    .applyToSocketSettings(settings ->
                            settings.connectTimeout(timeoutMillis, TimeUnit.MILLISECONDS)
                                    .readTimeout(timeoutMillis, TimeUnit.MILLISECONDS))
                    .applyToSslSettings(settings -> {
                        settings.enabled(config.optBoolean("ssl", false));
                        settings.invalidHostNameAllowed(!"verify-full".equals(sslMode));
                        if ("required".equals(sslMode)) {
                            settings.context(insecureSslContext());
                        }
                    });
            String username = config.optString("username");
            if (!username.isEmpty()) {
                builder.credential(MongoCredential.createCredential(
                        username,
                        authenticationDatabase(),
                        config.optString("password").toCharArray()));
            }
            try (MongoClient client = MongoClients.create(builder.build())) {
                return task.execute(client);
            }
        } finally {
            route.close();
        }
    }

    private static MongoCollection<Document> collection(
            MongoClient client,
            String database,
            String collection) {
        return client.getDatabase(required(database, "Base de datos"))
                .getCollection(required(collection, "Colección"));
    }

    private static Document parseDocument(String json, String label) {
        try {
            return Document.parse(json == null || json.trim().isEmpty() ? "{}" : json.trim());
        } catch (RuntimeException error) {
            throw new IllegalArgumentException(label + "MongoDB Extended JSON no válido: " + error.getMessage());
        }
    }

    static String extendedJson(Document document) {
        return document.toJson(EXTENDED_JSON);
    }

    private static Object requiredIdentity(Document document) {
        if (!document.containsKey("_id") || document.get("_id") == null) {
            throw new IllegalArgumentException("El documento carece de _id; no se puede identificar el destino de escritura");
        }
        return document.get("_id");
    }

    private static String required(String value, String label) {
        if (value == null || value.trim().isEmpty()) {
            throw new IllegalArgumentException(label + " no puede estar vacío");
        }
        return value.trim();
    }

    private static ConnectionString connectionString(JSONObject config) {
        String uri = config.optString("connectionString").trim();
        return uri.isEmpty() ? null : new ConnectionString(uri);
    }

    private static void applyFormCredentialWhenUriHasNone(
            MongoClientSettings.Builder builder,
            ConnectionString connectionString,
            JSONObject config) {
        if (connectionString.getCredential() != null) return;
        String username = config.optString("username");
        if (username.isEmpty()) return;
        builder.credential(MongoCredential.createCredential(
                username,
                authenticationDatabase(),
                config.optString("password").toCharArray()));
    }

    private static String targetDatabase(JSONObject config, ConnectionString connectionString) {
        if (connectionString != null
                && connectionString.getDatabase() != null
                && !connectionString.getDatabase().trim().isEmpty()) {
            return connectionString.getDatabase().trim();
        }
        String database = config.isNull("database") ? "" : config.optString("database");
        return database.trim().isEmpty() ? "admin" : database.trim();
    }

    private static String authenticationDatabase() {
        // El formulario autentica en admin; otra base de autenticación requiere authSource en una URI.
        return "admin";
    }

    static final class Page {
        final List<String> documents;
        final int offset;
        final int limit;
        final boolean hasMore;

        Page(List<String> documents, int offset, int limit, boolean hasMore) {
            this.documents = documents;
            this.offset = offset;
            this.limit = limit;
            this.hasMore = hasMore;
        }
    }

    private interface ClientTask<T> {
        T execute(MongoClient client) throws Exception;
    }

    /** Solo para la selección explícita de solo cifrar; en producción validar con certificados de confianza. */
    private static SSLContext insecureSslContext() {
        try {
            TrustManager[] managers = new TrustManager[]{new X509TrustManager() {
                @Override public java.security.cert.X509Certificate[] getAcceptedIssuers() {
                    return new java.security.cert.X509Certificate[0];
                }
                @Override public void checkClientTrusted(
                        java.security.cert.X509Certificate[] chain,
                        String authType) {}
                @Override public void checkServerTrusted(
                        java.security.cert.X509Certificate[] chain,
                        String authType) {}
            }};
            SSLContext context = SSLContext.getInstance("TLS");
            context.init(null, managers, new java.security.SecureRandom());
            return context;
        } catch (Exception error) {
            throw new IllegalStateException("No se pudo inicializar el contexto TLS de MongoDB", error);
        }
    }
}
