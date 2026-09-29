# Arquitectura

## Capas y plataforma

La interfaz se reescribe en Flutter. El motor Java Android reutiliza controladores del proyecto base para conectar directamente con PostgreSQL, MySQL/MariaDB, SQL Server, Redis, MongoDB y etcd. Un canal de plataforma traduce solicitudes y respuestas entre Dart y Android. El catálogo y los secretos permanecen en almacenamiento nativo; Flutter recibe los datos de presentación, nunca secretos persistidos.

Android es la plataforma inicial. Reutilizar este motor no proporciona automáticamente conectividad en iOS, web o escritorio. No existe un servidor propio que intermedie las conexiones.

| Responsabilidad | Ubicación |
| --- | --- |
| Navegación adaptable y localización española | `lib/app.dart`, `lib/features/workspace/`, `lib/core/workspace_navigation.dart` |
| Tokens y componentes compartidos de UI | `lib/core/app_theme.dart`, `lib/core/ui.dart`, `lib/core/adaptive.dart` |
| Contrato Flutter y estado local | `lib/core/database_gateway.dart`, `lib/core/workspace.dart` |
| Pantallas de conexiones, exploración, consultas y ajustes | `lib/features/` |
| Entrada Android | `android/app/src/main/kotlin/dev/aryel/dbms/MainActivity.kt` |
| Puente, motor, clientes, transporte y almacenes | `android/app/src/main/java/dev/aryel/dbms/database/` |
| Adaptación de controladores a Android | `android/db-drivers.gradle` |
| Configuración Pushwoosh/HMS y bloqueo de GMS | `android/notifications.gradle`, `lib/notifications/` |
| Pruebas Flutter | `test/` |
| Dependencias y compilación | `pubspec.yaml`, `android/` |
| Continuidad y decisiones | `docs/` |
| Procedimientos de agentes | `AGENTS.md`, `.agents/skills/` |

## Motor y seguridad

Separar creación de conexiones JDBC, metadatos, consultas, transacciones y diagnósticos. Redis, MongoDB y etcd mantienen clientes y acciones propios. La red se ejecuta fuera del hilo de interfaz; cancelación, cierre y liberación de túneles pertenecen al ciclo de vida nativo.

`NativeDatabaseGateway` utiliza el canal `dev.aryel.dbms/database`; `DatabaseBridge` distribuye las operaciones Android. El estado de favoritos, historial y fragmentos SQL se maneja mediante `Workspace` y se persiste por el puente en almacenamiento nativo. No migrar automáticamente datos del paquete original sin diseñar un flujo explícito de exportación/importación: son aplicaciones distintas.

Los almacenes usan Keystore/AES-GCM para contraseñas, claves y cadenas sensibles. Android verifica permisos de escritura y producción. Las mutaciones de filas utilizan metadatos actuales, parámetros y transacciones con reversión íntegra. La UI presenta confirmaciones, pero el motor conserva la autoridad para rechazar solicitudes inseguras.

### Datos relacionales

- **Consultas y scripts.** `query` ejecuta una sentencia paginada. `script` (`DirectJdbcScriptRunner`) recibe las sentencias ya divididas por Flutter (`lib/features/query/sql_script.dart`) y las ejecuta en una conexión dedicada, nunca del grupo. Clasifica todas con `DirectSqlSafety` antes de conectar. En solo lectura, una sola sentencia de escritura rechaza el script completo. Devuelve un resultado por sentencia y respeta `stopOnError`, `transaction` y `cancel`.
- **Esquema.** En PostgreSQL, el esquema se aplica con `set_config('search_path', quote_ident(?), false)`: el `android.jar` no expone `Connection.setSchema`. En el grupo se restaura con `RESET search_path`; si falla, la conexión se descarta.
- **Tablas.** `lib/features/browse/relational/table_sql.dart` construye el SQL con identificadores delimitados y valores siempre como parámetros JDBC. La edición envía cambios estructurados a `tableTransaction`, que vuelve a leer los metadatos y exige exactamente una fila por cambio.
- **Exportación completa.** `exportQuery` (`DirectJdbcExporter`) vuelve a ejecutar una sola sentencia en modo lectura y escribe las filas en streaming en la caché privada (`cacheDir/exports`) sin pasarlas por Flutter. PostgreSQL usa cursor (`autocommit` desactivado y `fetchSize` 1.000) y MariaDB Connector/J lee en lotes de 1.000. Formatos:
  - CSV con BOM, CRLF y protección de fórmulas; NULL es un campo vacío sin comillas.
  - JSON `{columns, rows}` con números exactos.
  - XLSX mínimo con `ZipOutputStream` (`DirectXlsxWriter`).

  Límites: 1.000.000 de filas (1.048.575 en XLSX) y 256 MiB. `ResultFilesBridge` guarda o comparte el archivo por su identificador validado y lo borra.
- **Autocompletado.** Lógica pura en `lib/features/query/sql_completion.dart` (token bajo el cursor, sentencia actual, alias y calificadores de `FROM`/`JOIN`). `SqlMetadataCache` pide tablas (hasta 500, con búsqueda por prefijo si hay más) y columnas bajo demanda, y descarta respuestas de un contexto anterior. La barra queda fija encima del teclado mientras el editor tiene foco.
- **Diseñador de tablas.** `table_ddl.dart` genera el DDL desde borradores con tipos de una lista cerrada por motor e identificadores delimitados, y valida antes de generar. La página «Nueva tabla» y la pestaña «Estructura» lo envían con `script`: en una transacción en PostgreSQL y sentencia a sentencia en MySQL, cuyo DDL no es transaccional. Solo PostgreSQL y MySQL/MariaDB; SQL Server queda sin diseñador hasta validarlo con un servidor real.
- **Modificar columnas.** `buildModifyColumnStatements` compara la columna actual (`ExistingColumn`, leída de los metadatos que completa `DirectJdbcColumnDetails`) con el borrador.
  - PostgreSQL emite un `ALTER COLUMN` por atributo, en una transacción. El autoincremento es una identidad, y `setval` sitúa la secuencia tras el máximo existente.
  - MySQL/MariaDB exige `MODIFY COLUMN` con la definición completa. Se conservan el tipo exacto, la colación, el predeterminado (`default_sql`, normalizado en Android porque MySQL y MariaDB lo publican distinto), `ON UPDATE`, la invisibilidad y el comentario que no se cambien.
  - Las columnas generadas no se modifican desde el diseñador.
- **Claves foráneas compuestas.** `ForeignKeyDraft` guarda pares de columnas. Los metadatos, que llegan como una fila por columna, se agrupan con `groupForeignKeys`.
- **pgJDBC en Android.** `android/db-drivers.gradle` reescribe con ASM, al preparar el JAR, las llamadas a `closeOnCompletion()` de `PgDatabaseMetaData` hacia `PgStatement`: la interfaz `java.sql` de Android no tiene ese método (JDBC 4.1). Al actualizar controladores hay que repetir el análisis de métodos `java.sql` ausentes.

Preservar TLS y huellas SSH. MongoDB incluye en su URI el enrutamiento y no se combina con los túneles SSH/HTTP del original. Redis Cluster y Sentinel no forman parte de la paridad original. etcd necesita JSON Gateway v3.

### Métodos de conexión, TLS y diagnóstico

La conexión se abre desde el dispositivo con pgJDBC 42.7.13 y MariaDB Connector/J 3.5.10, reempaquetados en `android/db-drivers.gradle` (versiones elevadas por los CVE descritos en `SEGURIDAD.md`). El borrador admite `connectionMode` explícito (`direct`, `ssh`, `proxy`), que `DirectConnectionValidator.normalizeTransport` traduce a `sshEnabled`/`proxyEnabled`; `ssh` puede alcanzar el salto mediante proxy HTTP. El puerto local del túnel lo asigna el sistema (`127.0.0.1:0`).

| Modo de la interfaz | PostgreSQL (pgJDBC) | MySQL/MariaDB (Connector/J 3.x) |
| --- | --- | --- |
| `disable` | `sslmode=disable` | `sslMode=disable` y `allowPublicKeyRetrieval=true` |
| `prefer` | `sslmode=prefer`: TLS si existe, sin verificar | No existe en el controlador; no se ofrece |
| `require` | `sslmode=require`: cifra sin verificar | `sslMode=trust` |
| `verify-ca` | Cadena validada con las CA de Android o la CA PEM configurada | Igual, mediante `serverSslCert` |
| `verify-full` | Además nombre del servidor | Además nombre, con `DirectMariaDbTlsPlugin` |

El contrato anterior se conserva: `ssl=false` equivale a `disable` y `required` a `require`. Redis, MongoDB, etcd y SQL Server mantienen su interruptor TLS y sus tres modos. El valor predeterminado sigue siendo `verify-full`; los modos menos estrictos son una elección explícita y la interfaz explica su riesgo.

- `sslRootCert` (PEM, opcional) sustituye el almacén de Android como única autoridad en `verify-ca`/`verify-full`: `DirectPemSslFactory` para pgJDBC y `serverSslCert` para MariaDB. Es un certificado público y se devuelve en `getConnection`.
- El verificador de nombres de MariaDB usa `javax.naming.ldap.LdapName`, ausente en Android: con SAN inexistente o distinto terminaba en `NoClassDefFoundError`. `DirectMariaDbTlsPlugin` (registrado en `META-INF/services`) conserva la validación de confianza del controlador y comprueba el nombre con el verificador estándar de Android.
- Con SSH o proxy el controlador conecta a `127.0.0.1`. En `verify-full`, `DirectTunnelHostnameVerifier` (pgJDBC) y el plugin anterior (MariaDB) verifican el servidor configurado, no el extremo local.
- `verify-ca`/`verify-full` de PostgreSQL usan `DefaultJavaSSLFactory` cuando no hay CA propia, evitando `~/.postgresql/root.crt`.

Los saltos SSH se autentican con contraseña cifrada o con clave. Las claves se importan o se generan en Android (`generateSshKey`, Ed25519 o RSA 3072) y la privada no se exporta; `installSshPublicKey` añade o retira en `authorized_keys` la línea `restrict,port-forwarding,command="/bin/false"` usando una vez un salto con contraseña y huella fijada. En Flutter, `SecretField` mantiene ofuscados los secretos, sin «mostrar» ni copiar, y los guardados solo aparecen como puntos.

`testConnection` ejecuta `DirectConnectionProbe`: resuelve DNS del primer salto, abre una única conexión del controlador y la observa con `DirectTraceSocketFactory` (propiedad `socketFactory` de ambos controladores). No abre sondas adicionales: en MySQL, una conexión interrumpida antes del saludo cuenta para `max_connect_errors`. Devuelve `{ok, message, phase, steps[]}` con fases `config`, `dns`, `ssh`/`proxy`, `tcp`, `tls`, `auth`, `database`, `server`, `protocol`, `driver` o `android`. Tras conectar consulta `pg_stat_ssl` o `Ssl_version/Ssl_cipher` para informar el cifrado real. Registra en logcat con la etiqueta `DBMS-Conexion` sin usuario, contraseña ni cadenas; las trazas completas con mensajes redactados solo se escriben en compilaciones depurables.

`testSshTunnel` ejecuta `DirectSshTunnelProbe` con un borrador de salto (`profile`, secretos vacíos completados con los guardados por `DirectSshProfileStore.tunnelConfig`) o de conexión (`connection`). Reutiliza `DirectTransport.connectSsh` y devuelve el mismo formato de pasos con fases `config`, `dns`, `ssh`/`proxy` y `forward`. Con destino abre un canal `direct-tcpip`; el motivo de rechazo SSH distingue reenvío prohibido de destino inalcanzable. Después, `DirectProtocolGreeting` completa un saludo mínimo por el canal (unido a un socket local para tener tiempos de espera y TLS estándar) y espera a que el servidor cierre su lado:
- PostgreSQL: `SSLRequest`. Con «N» cierra sin más datos; con «S» negocia TLS validando con la CA configurada o las de Android y cierra con `close_notify`. PostgreSQL no registra una conexión que termina antes del paquete de inicio.
- MySQL/MariaDB: el servidor habla primero y un cierre tras su saludo cuenta como error de protocolo para `max_connect_errors`. Se completa la autenticación con el usuario inexistente `dbms_prueba_tunel` sin contraseña (atendiendo cambios de método) y se espera el rechazo 1045; si el servidor lo aceptara, cierra con `COM_QUIT` y advierte de una cuenta anónima. Un acceso denegado no bloquea el equipo, pero el servidor puede registrarlo.
- Otros motores: se abre y cierra el canal sin enviar datos.

Sin TLS, el informe de `testConnection` indica que SSH cifra el tramo hasta el salto y que el tramo del salto a la base viaja en claro, o que no sale del servidor SSH si el destino es `localhost`.

## Presentación adaptable

Decidir navegación y composición por el espacio disponible, sin depender del modelo del dispositivo. En pantallas amplias se pueden mostrar listas y detalles simultáneamente. Contener el desplazamiento tabular en resultados y mantener acciones esenciales accesibles con teclado abierto.

La presentación usa `shadcn_flutter`, oscuro predeterminado y límites centralizados de 600/840 dp. Los shells compacto/intermedio/amplio distribuyen los mismos componentes. El navegador del contenido conserva las rutas al redimensionar y deja visible el explorador persistente al abrir tablas. `WorkspaceNavigation` permite registrar confirmaciones de salida sin acoplar el shell a la lógica de edición. Detalle, tokens y comandos reproducibles en [DISENO_INTERFAZ.md](DISENO_INTERFAZ.md).

## Notificaciones y dependencias

El proveedor push está aislado del motor. La aplicación debe funcionar sin credenciales, permisos push ni HMS. Ver `NOTIFICACIONES.md` para configuración y límites. Verificar dependencias resueltas, incluidas transitivas: quitar llamadas directas a Firebase no acredita ausencia de GMS.

## Procedencia

Se importan partes del motor Mobile DB Manager bajo Apache 2.0; atribución en `NOTICE` y licencia en `LICENSE`. Sus controladores contienen adaptaciones para APIs Java ausentes en Android; al actualizar dependencias se deben reevaluar esos ajustes y compilar en Android.
