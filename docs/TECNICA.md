# Documentación técnica

Referencia para desarrollar y mantener DBMS. Las decisiones de diseño están en [ARQUITECTURA.md](ARQUITECTURA.md), el modelo de seguridad en [SEGURIDAD.md](SEGURIDAD.md) y el estado del proyecto en [ESTADO.md](ESTADO.md).

## Pila

| Componente | Versión |
| --- | --- |
| Flutter / Dart | 3.44.8 / 3.12.2 |
| JDK para compilar | 17 |
| Android | `minSdk` 26, `compileSdk`/`targetSdk` de Flutter (36) |
| pgJDBC | 42.7.13 (reempaquetado) |
| MariaDB Connector/J | 3.5.10 (reempaquetado; también para MySQL) |
| jTDS (SQL Server) | 1.3.1 |
| MongoDB Java Driver | 5.5.1 |
| JSch (fork mwiede) + BouncyCastle | 2.28.2 + bcprov-jdk18on 1.86 |
| Notificaciones opcionales | Pushwoosh 6.14 + Huawei HMS Push; sin Firebase ni Google Play Services |

## Estructura

```
lib/
  app.dart                      navegación adaptable y localización
  core/database_gateway.dart    contrato del canal nativo
  core/workspace.dart           favoritos, historial y fragmentos
  core/widgets.dart             confirmaciones, SecretField
  features/connections/         catálogo, formulario, modos TLS, informe de prueba
  core/full_export.dart         exportación completa (CSV, JSON, XLSX)
  features/query/               editor SQL, scripts, autocompletado, parámetros, exportación
  features/browse/              exploración relacional y NoSQL, edición, diseñador de tablas, diagnósticos
  features/settings/            ajustes, saltos y claves SSH
android/app/src/main/java/dev/aryel/dbms/
  database/                     puente, conexiones, transportes, almacenes
  files/ResultFilesBridge.java  exportaciones con FileProvider privado
  notifications/                Pushwoosh/HMS opcional
android/app/src/main/java/{org,com}/...   adaptaciones Android de controladores
android/db-drivers.gradle       reempaquetado de controladores
integration_test/               pruebas reales en dispositivo
scripts/                        verificación, versionado, bases y destinos de prueba
CHANGELOG.md                    registro de cambios por versión (scripts/version.py)
```

## Flujo de una conexión

1. Flutter envía un borrador por el canal `dev.aryel.dbms/database` (`NativeDatabaseGateway`).
2. `DatabaseBridge` normaliza `connectionMode`, recupera los secretos guardados (`withStoredSecrets`) y aplica el salto SSH (`DirectSshProfileStore.applyToConnection`). Todo ocurre en Android, fuera del hilo de interfaz.
3. `DirectTransport.open` devuelve una ruta:
   - directa: host y puerto originales;
   - SSH: JSch con reenvío `127.0.0.1:<efímero>`;
   - proxy HTTP CONNECT: escucha local propia.
4. `DirectJdbcConnectionFactory` construye la URL y las propiedades del controlador (TLS, tiempo de espera, verificación de nombre en túneles) y ata el cierre de la ruta al de la conexión.
5. Las consultas usan `DirectJdbcQueryRunner`: pool para solo lectura y conexión dedicada para escritura, con tiempo de espera, límite de filas y cancelación por `executionId`.

## Contrato del canal

Todas las respuestas llegan como `{data: …}`; los errores, como `PlatformException(database_error, mensaje)`. Las contraseñas y claves privadas guardadas nunca se devuelven.

**Huella SSH sin fijar (`ssh_unknown_host_key`).** Cuando un salto SSH sin huella guardada llega a negociar con el servidor, Android observa la clave que presenta pero aborta antes de autenticarse (confianza en el primer uso): el error llega con código `ssh_unknown_host_key` y `details {fingerprint, profileId, profileName}` en vez de `database_error`, porque la huella y el nombre del salto no son secretos. `NativeDatabaseGateway.call` (`lib/core/database_gateway.dart`) es el único punto que lo intercepta, para no repetir el diálogo por pantalla: muestra «Confirma la huella del servidor SSH» (`confirmSshHostKey` en `lib/core/widgets.dart`) y, si se acepta, guarda la huella y reintenta la misma llamada una vez.
- Con `profileId` (salto ya guardado): llama a `pinSshHostKey {profileId, fingerprint}` y repite el método original sin cambios; Android relee la huella del perfil actualizado.
- Sin `profileId` (borrador de salto probado desde su propio formulario, argumento `profile`): la huella confirmada se añade al mismo borrador (`profile.hostKeyFingerprint`) y se reintenta con ese borrador.
- Si se rechaza, o no hay dónde guardar la huella (ni `profileId` ni `profile`), se lanza el `DatabaseException` con el mensaje original: la conexión no se usa.
- Una huella ya fijada que no coincide sigue fallando como antes (JSch la rechaza con `StrictHostKeyChecking=yes`); `pinSshHostKey` tampoco la sobrescribe si ya hay una guardada distinta.

| Método | Argumentos | Resultado |
| --- | --- | --- |
| `listConnections` | — | Resúmenes sin secretos |
| `getConnection` | `id` | Datos editables; `has*` para cada secreto; `sslRootCert` |
| `saveConnection` | `connection` | Resumen; los secretos vacíos conservan los guardados |
| `deleteConnection` | `id` | `{ok}` |
| `testConnection` | `connection` | `{ok, message, phase, steps[], elapsedMs, serverVersion?, database?, tls?}` |
| `query` | `connectionId, sql, readOnly, confirmedWrite, productionConfirmation, parameters?, database?, schema?, offset, pageSize, executionId` | Columnas, filas, filas afectadas, tiempo, `has_more`, `offset` y `limit_reached` (las páginas llegan hasta 10.000 filas; más allá, exportación completa). En SQL Server el límite de filas solo se aplica a lecturas: jTDS lo traduce en `SET ROWCOUNT`, que también recortaría escrituras |
| `script` | `connectionId, statements[], readOnly, confirmedWrite, productionConfirmation, stopOnError, transaction, database?, schema?, pageSize, executionId` | Resultado por sentencia, `failedIndex`, `committed`, `rolledBack`, `cancelled` |
| `exportQuery` | `connectionId, sql, format` (`csv`, `json`, `xlsx`), `parameters?, database?, schema?, maxRows, executionId` | `{exportId, rows, truncated}`; archivo en la caché privada, guardado o compartido después por `dev.aryel.dbms/files` (`saveExport`, `shareExport`, `discardExport`) |
| `cancel` | `executionId` | Cancela la consulta, el script o la exportación en curso |
| `metadata` | `connectionId, kind, database?, schema?, table?, filter?, limit, offset` | Bases, esquemas, tablas, columnas, índices (`indexes`) o claves foráneas (`foreign-keys`, una fila por columna con `seq`, `on_update` y `on_delete`). Las columnas de PostgreSQL añaden `column_type` e `identity`, y las de MySQL/MariaDB `column_type`, `default_sql`, `collation`, `on_update` e `invisible`. Ambos motores añaden `generated`: son campos complementarios que el diseñador necesita para modificar columnas |
| `tableTransaction` | `connectionId, table, changes[], confirmedWrite, productionConfirmation` | Cambios en una transacción con reversión íntegra |
| `diagnostics` | `connectionId, action, sessionId?, confirmedAction, productionConfirmation` | Sesiones, bloqueos o interrupción. Sin permisos para ver bloqueos (MySQL: SELECT sobre `performance_schema`; MariaDB: PROCESS) o con `performance_schema` desactivado, responde con una explicación en vez de una lista vacía |
| `redis` / `mongo` / `etcd` | `connectionId, action, …` | Acciones acotadas por motor |
| `listSshProfiles` / `getSshProfile` / `saveSshProfile` / `deleteSshProfile` | perfil o `id` | Saltos sin contraseña |
| `pinSshHostKey` | `profileId, fingerprint` | Fija la huella observada (TOFU); no sobrescribe una distinta ya fijada |
| `listSshKeys` / `saveSshKey` / `deleteSshKey` | clave o `id` | Tipo, huella, `publicKey`, `authorizedKeysLine` |
| `importSshKeyFile` | `name, passphrase, id?` | Importa desde el selector de Android |
| `generateSshKey` | `name, algorithm` (`ed25519` o `rsa`) | Resumen con la clave pública |
| `installSshPublicKey` | `keyId, profileId, remove` | Instala o retira la clave en `authorized_keys` |
| `loadWorkspace` / `saveWorkspace` | `workspace` | Favoritos, historial y fragmentos cifrados |

### Configuración de conexión

| Campo | Uso |
| --- | --- |
| `name`, `note`, `color` | Presentación |
| `dbType` | `postgres`, `mysql`, `sqlserver`, `redis`, `mongodb`, `etcd` |
| `host`, `port`, `database`, `username`, `password` | Destino; el host y el puerto son los que ve el salto SSH o el proxy |
| `connectionString` | URI/JDBC propia, cifrada; no se combina con túneles |
| `ssl`, `sslMode`, `sslRootCert` | TLS; para PostgreSQL/MySQL `ssl=false` equivale a `disable` |
| `connectionMode` | `direct`, `ssh` o `proxy`; se traduce a `sshEnabled`/`proxyEnabled` |
| `sshProfileId` | Salto guardado; en modo `ssh`, `proxyEnabled` alcanza el salto mediante proxy |
| `proxyHost`, `proxyPort`, `proxyUsername`, `proxyPassword` | Proxy HTTP CONNECT |
| `connectTimeoutSecs` (1–300), `queryTimeoutSecs`, `keepaliveIntervalSecs` | Tiempos |
| `readOnly`, `isProduction` | Protección impuesta en Android |

## TLS por motor

| Modo | PostgreSQL | MySQL/MariaDB |
| --- | --- | --- |
| `disable` | `sslmode=disable` | `sslMode=disable` y `allowPublicKeyRetrieval=true` |
| `prefer` | TLS si el servidor lo admite, sin verificar | No existe en Connector/J; no se ofrece |
| `require` | Cifra sin verificar | `sslMode=trust` |
| `verify-ca` | Cadena con CA de Android o `sslRootCert` | Igual, mediante `serverSslCert` |
| `verify-full` | Además, nombre del servidor | Además, nombre con `DirectMariaDbTlsPlugin` |

Con túneles, `verify-full` comprueba el host configurado, no `127.0.0.1`:
- PostgreSQL: `DirectTunnelHostnameVerifier`;
- MariaDB: la propiedad `dbmsTlsHost`, que lee el plugin.

## SSH

- **Saltos** (`DirectSshProfileStore`): host, puerto, usuario, huella SHA256 y autenticación `password` o `private-key` (`keyId`). Las conexiones referencian el salto y no copian sus credenciales.
- **Claves** (`DirectSshKeyStore`):
  - se importan (OpenSSH o PEM, con frase opcional) o se generan con `KeyPair.genKeyPair` y se escriben en formato OpenSSH v1;
  - la pública y la línea restringida se derivan de la privada guardada;
  - en Android, Ed25519 usa las clases BouncyCastle de JSch, porque los JAR multiversión de Java 15+ no se aplican en ART.
- **Instalación** (`DirectSshKeyInstaller`):
  - abre una sesión con la contraseña del salto y exige su huella;
  - ejecuta una orden POSIX idempotente y valida que el servidor responda `DBMS_OK`.
- **Huellas (confianza en el primer uso, S6):**
  - la huella se calcula como SHA256 del blob de la clave del servidor;
  - `DirectTransport.connectSsh` exige una huella fijada para **toda** conexión SSH (prueba de conexión, prueba de túnel y uso normal), sin distinguir producción: ya no existe `StrictHostKeyChecking=no`;
  - sin huella fijada, `DiscoveringHostKeyRepository` deja recibir la clave del servidor (para poder mostrarla) pero siempre la rechaza antes de autenticarse; `connectSsh` traduce ese rechazo en `DirectSshUnknownHostKeyException` (huella observada, `sshProfileId`, `sshProfileName`), que `DatabaseBridge` convierte en el error `ssh_unknown_host_key` descrito arriba;
  - con huella fijada, `PinnedHostKeyRepository` solo acepta esa huella exacta; una que no coincide sigue fallando, sin ofrecer sobrescribirla.

## Diagnóstico de conexión

`DirectConnectionProbe`:
1. Resuelve el DNS del primer salto.
2. Abre **una** conexión del controlador y observa su socket con `DirectTraceSocketFactory` (propiedad `socketFactory` de pgJDBC y MariaDB). La traza se hereda porque pgJDBC conecta en otro hilo.
3. Clasifica el error por su cadena de causas: `config`, `dns`, `ssh`, `proxy`, `tcp`, `tls`, `auth`, `database`, `protocol`, `driver`, `android`.
4. Tras conectar, consulta `pg_stat_ssl` o `Ssl_version`/`Ssl_cipher` para informar el cifrado real.

No se abren sondas adicionales: en MySQL cuentan para `max_connect_errors`.

Registros: `adb logcat -s DBMS-Conexion`. Cada intento termina con una línea `Resumen:` que incluye:
- motor, host, puerto y DNS;
- transporte, TLS y modo;
- horas de inicio y fin, y tiempo de espera;
- si se abrió el socket, se inició TLS, se autenticó y se seleccionó la base;
- la excepción y su causa.

## Adaptaciones de controladores a Android

`android/db-drivers.gradle` reempaqueta los JAR sin firmas y sustituye clases que dependen de APIs ausentes en Android:

| Controlador | Adaptación |
| --- | --- |
| pgJDBC | `PGPropertyMaxResultBufferParser` usa `Runtime.maxMemory()` en lugar de `java.lang.management` |
| MariaDB | `Pool` sin JMX; `DirectMariaDbTlsPlugin` evita el `LdapName` (JNDI) de su verificador de nombres |
| MongoDB | `JMXMBeanServer` sin JMX |

Al actualizar un controlador:
1. Compara con `javap` las firmas de las clases sustituidas entre versiones.
2. Busca nuevas llamadas a APIs de escritorio.
3. Ejecuta las pruebas nativas y la prueba de dispositivo.

R8 está desactivado porque los controladores cargan clases por nombre.

## Compilación y verificación

```bash
flutter pub get
flutter analyze
flutter test                                   # pruebas de interfaz con dobles
(cd android && ./gradlew :app:testDebugUnitTest)   # JUnit del motor
flutter build apk --debug
./scripts/verificar.sh                         # todo lo anterior + auditoría sin Google (requiere rg)
```

### Versionado

La única fuente es `version: X.Y.Z+N` de `pubspec.yaml`. Gradle la convierte en `versionName` X.Y.Z y `versionCode` N, que crece en cada versión.

- Versionado semántico según los commits convencionales desde la última etiqueta `vX.Y.Z`:
  - `feat` sube la versión menor;
  - `fix` y el resto suben el parche;
  - un cambio incompatible (`!` o `BREAKING CHANGE`) sube la mayor, o la menor antes de 1.0.0.
- Las compilaciones de depuración añaden el commit al `versionName`: `0.2.0-dev+1a2b3c4d`, más `.cambios` si había cambios sin confirmar. Ajustes muestra la versión real del paquete (canal `dev.aryel.dbms/app`).

```bash
scripts/version.py actual [-d <id-adb>]   # pubspec, etiqueta, pendiente, APK compilado e instalado
scripts/version.py crear --simular        # muestra la versión siguiente y su registro
scripts/version.py crear [auto|mayor|menor|parche]
```

`crear` exige un árbol sin cambios y hace tres cosas:
1. actualiza `pubspec.yaml` y `CHANGELOG.md`;
2. confirma `chore: versión X.Y.Z`;
3. crea la etiqueta anotada local `vX.Y.Z`.

No ejecuta `git push`. Con `--trailer` se añaden líneas finales al commit.

Release: `flutter build apk --release`. La firma se configura con `DBMS_ANDROID_KEYSTORE`, `DBMS_ANDROID_STORE_PASSWORD`, `DBMS_ANDROID_KEY_ALIAS` y `DBMS_ANDROID_KEY_PASSWORD`; sin ellas el APK queda sin firmar.

## Pruebas en dispositivo

`integration_test/conexion_real_test.dart` ejecuta:
- la matriz de modos TLS;
- los recorridos del formulario: directo, SSH con contraseña y SSH con clave generada e instalada;
- los túneles SSH y proxy;
- la búsqueda de secretos en reposo.

Los destinos se entregan cifrados:

```bash
scripts/secretos_pruebas.py guardar < destinos.json && shred -u destinos.json
scripts/secretos_pruebas.py ejecutar -d <id-adb> [--solo TEXTO]
```

`integration_test/datos_real_test.dart` prueba la manipulación de datos contra bases desechables en Docker: metadatos, filtros, scripts, transacciones de filas, exportación completa, DDL del diseñador, diagnósticos, paginación, el salto SSH y recorridos de interfaz.

```bash
scripts/pruebas_datos.py iniciar [--mariadb] [--sqlserver] [--ssh]   # PostgreSQL 16 y MySQL 8.4; MariaDB 11.4, SQL Server 2022 y un salto SSH, opcionales
scripts/pruebas_datos.py ejecutar -d <id-adb> [-- --plain-name "texto"]
scripts/pruebas_datos.py precargar -d <id-adb> [--reinstalar]
scripts/pruebas_datos.py detener
```

Cada motor tiene dos usuarios: `dbms_app`, con permisos para ver y terminar sesiones, y `dbms_lectura`, que solo lee y sirve para probar la falta de permisos. MySQL arranca con `performance_schema` activo. El salto SSH es un sshd de Alpine que reenvía hacia la IP del contenedor de PostgreSQL; el script guarda las huellas reales de sus claves.

`ejecutar` precarga una conexión «Pruebas …» por motor en marcha antes de las pruebas; `flutter test` instala encima y conserva los datos, y la prueba «precarga:» consulta cada base con la conexión guardada. Al terminar reinstala la app de depuración con ambas conexiones guardadas y deja `adb reverse` activo para probar a mano. `precargar` hace solo esa parte, por ejemplo tras recrear los contenedores, que cambian de contraseña. Las conexiones con el mismo nombre se actualizan. `detener` retira los `adb reverse` de estos puertos.

Las contraseñas son aleatorias y solo viven en `$XDG_RUNTIME_DIR` mientras existen los contenedores. Las pruebas fijan la orientación vertical; la de autocompletado en MySQL gira a horizontal a propósito.

Formato y detalles en [ESTADO.md](ESTADO.md#pruebas-en-dispositivo). Particularidades:
- `flutter test` desinstala la app al terminar; el script la vuelve a instalar.
- En MIUI, `adb shell input` necesita «Depuración USB (ajustes de seguridad)»; por eso la interfaz se recorre desde `integration_test`.

## Solución de problemas

| Mensaje | Causa probable | Acción |
| --- | --- | --- |
| `ERROR TLS: el servidor no admite TLS` | El servidor responde `N` a TLS | `Desactivado` o `prefer` en redes de confianza, o túnel SSH |
| `ERROR TLS: certificate_unknown` | CA no reconocida por Android | Pegar la CA en «Certificado CA» o usar un certificado público |
| `el nombre del servidor no coincide` | SAN distinto del host | Usar el nombre del certificado o `verify-ca` |
| `ERROR TCP … connection timed out` | Firewall, IP o puerto incorrectos, servidor caído | Comprobar desde otra red; revisar el puerto |
| `ERROR AUTH` / `Access denied … (using password: YES)` | Credenciales o host no permitido | Revisar usuario, contraseña y `pg_hba.conf`/grants |
| `ERROR SSH: La huella … no coincide` | Servidor SSH distinto del esperado | Confirmar la huella con el administrador antes de cambiarla |
| `ERROR TÚNEL: … reenvío TCP` | `AllowTcpForwarding no` o destino inaccesible desde el salto | Revisar `sshd_config` y el host/puerto vistos desde el servidor |
| `MariaDB Connector/J no admite «prefer»` | Modo inexistente en ese controlador | Elegir otro modo |
