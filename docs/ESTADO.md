# Estado y continuidad

Última actualización: **29 de septiembre de 2026**.

## README para GitHub (29 de septiembre)

- Reorganizada la portada con resumen visual, insignias informativas, navegación, secciones de funciones y seguridad, compilación, documentación y límites conocidos.
- Los comandos, versiones y pendientes se contrastaron con `scripts/build.sh`, `docs/PARIDAD.md` y la documentación técnica. No se añadieron capturas ni afirmaciones de CI inexistentes.
- Alcance documental: no se ejecutaron pruebas ni compilaciones; no hay cambios funcionales.
- Siguiente acción reproducible: revisar el renderizado de `README.md` en GitHub y corregir cualquier diferencia de Markdown detectada.

## Script de compilación (29 de septiembre)

- Añadido `scripts/build.sh`, ejecutable desde cualquier directorio: APK debug por defecto, `release` para APK firmado y `release appbundle` para AAB firmado. Resuelve dependencias y muestra la ruta del artefacto. No instala ni publica, ejecuta pruebas ni cambia la versión.
- Release exige las cuatro variables `DBMS_ANDROID_*` de firma y un almacén existente con ruta absoluta; no muestra contraseñas. Uso documentado en README.
- Comprobaciones: `bash -n`, ayuda desde `/tmp`, rechazo de argumentos inválidos y de release sin firma, `git diff --check`, `flutter analyze` sin incidencias, **314 pruebas Flutter aprobadas** y APK debug compilado mediante el nuevo script.
- APK/AAB de distribución pendientes de compilación con firma configurada; esta entrega no valida instalación ni dispositivos. No se modifica el motor ni la configuración Android.
- Siguiente acción reproducible: `./scripts/build.sh`; para distribución, configurar la firma descrita en README y ejecutar `./scripts/build.sh release`.

## Objetivo y decisiones

Crear una versión Flutter de Mobile DB Manager, con conexión directa Android, interfaz y documentación españolas, adaptación móvil/tableta y sin Google Play Services. Repositorio local: `/home/aryel-rs/Documentos/Proyectos Personales/DBMS`. Original de consulta: `/home/aryel-rs/Documentos/Github/mobile-db-manager-main`. El original es una copia sin historial Git verificable; no modificarlo.

Se reutiliza el motor Android mediante un puente Flutter, conservando almacenamiento cifrado y controles de escritura. Pushwoosh/HMS es la opción de notificaciones, condicionada a configuración del proveedor y transporte compatible. No introducir un servidor intermediario para bases de datos.

## Fases

| Fase | Criterio de cierre | Estado |
| --- | --- | --- |
| 0. Base y continuidad | Repositorio, procedencia, arquitectura, roles, skills y plan versionados | Completada |
| 1. Motor Android | Puente, motor, cifrado y seguridad integrados; APK compilado | Completada; integración con servidores reales en fase 5 |
| 2. Interfaz Flutter | Catálogo, formulario, consultas y exploración en móvil/tableta | Implementada; 14 pruebas Flutter aprobadas; dispositivo físico pendiente |
| 3. Notificaciones | Pushwoosh/HMS opcional; verificar ausencia GMS/FCM | Integración y auditoría completadas; recepción real pendiente |
| 4. Paridad | Completar matriz, edición transaccional, SSH, diagnósticos y exportaciones | En curso: SSH (con confianza en el primer uso), scripts SQL, edición de filas, autocompletado, diagnósticos, paginación, diseñador de tablas y exportación completa comprobados en el teléfono con PostgreSQL, MySQL, MariaDB y, salvo el diseñador, SQL Server 2022 |
| 5. Validación y distribución | Integraciones reales, dispositivos Google/Huawei, accesibilidad y firma | Pendiente |

## Registro de las sesiones del 24 y 25 de septiembre

- Revisados README, AGENTS y mapa de código del proyecto original.
- Creado proyecto Flutter Android y Git local: commit inicial `566f680`.
- Trabajo repartido entre motor, interfaz y documentación; el coordinador integra notificaciones y compilación.
- Escritos documentos españoles, atribución y skills. Apache 2.0 se conserva sin traducción sustitutiva.
- Las tres skills pasaron `quick_validate.py`; `cmp` confirmó que `LICENSE` coincide íntegramente con el original.
- Adaptado el motor Android con puente para conexiones, consultas, metadatos, transacciones, diagnósticos, motores no relacionales y SSH. Añadido almacenamiento cifrado del espacio de trabajo y migradas las pruebas nativas.
- Traducidos 136 mensajes nativos heredados; los errores proporcionados directamente por controladores o servidores pueden conservar su idioma.
- Incluidos avisos de modificación en los archivos Java adaptados, conservando la licencia y atribución original.
- Integrados Pushwoosh/HMS opcionales, bloqueo de dependencias Firebase/GMS y configuración externa ignorada por Git.
- Añadidos `scripts/verificar.sh` y `scripts/verificar_sin_google.sh`; Gradle Wrapper incluido en Git. La firma de distribución requiere variables `DBMS_ANDROID_*`, sin firma de depuración automática.
- Implementados catálogo, favoritos, búsqueda, formulario, editor SQL con paginación/cancelación, historial, consultas guardadas, exploración por motor y ajustes. La matriz de paridad identifica edición avanzada, SSH y otras herramientas que aún necesitan interfaz.

## Conexión directa en dispositivo (25 de septiembre, tarde)

**Causa raíz.** El formulario creaba conexiones PostgreSQL/MySQL con `ssl=true` y `verify-full` y no ofrecía `disable` explícito ni `prefer`. Los dos servidores de prueba no admiten TLS: `samples.mindsdb.com` responde `N` a `SSLRequest` y el saludo de `relational.fel.cvut.cz` no anuncia `CLIENT_SSL`. DBeaver usa el valor predeterminado del controlador (`prefer`/`PREFERRED`) y cae a texto plano. Además, `db.relational-data.org:3306` no abre TCP ni desde el PC ni desde el teléfono (DNS 35.195.45.191, 80/443/3306 filtrados), y la contraseña entregada es rechazada. La [página oficial del conjunto Sakila](https://relational.fel.cvut.cz/dataset/Sakila) publica otro servidor (`relational.fel.cvut.cz:3306`) y otra contraseña para `guest`; ese servidor es el de la conexión guardada en DBeaver. Los controladores sí funcionan en Android; `DirectErrors` ocultaba «using password: YES» y el puente no registraba la causa.

**Cambios.** Modos TLS explícitos por motor, CA PEM opcional, método de conexión explícito, tiempo de espera editable y prueba por fases con registro `DBMS-Conexion` (detalle en `ARQUITECTURA.md`). Las pruebas en el teléfono revelaron dos defectos adicionales, ya corregidos: MariaDB Connector/J lanza `NoClassDefFoundError: javax/naming/ldap/LdapName` en `verify-full` cuando el SAN falta o no coincide, y con túnel `verify-full` comprobaba `127.0.0.1` en lugar del servidor.

**Dispositivo.** Redmi Note 9S (`curtana_global`), Android 12 / API 31, MIUI `SKQ1.211019.001`, Wi-Fi IPv4 192.168.3.92. MIUI bloquea `adb shell input` sin «Depuración USB (ajustes de seguridad)»; por eso la interfaz se recorre con `integration_test` dentro de la app.

| Destino (desde el teléfono) | Resultado real |
| --- | --- |
| PostgreSQL 16.2 `samples.mindsdb.com:5432/demo` | `disable` y `prefer` OK (sin TLS); `require`, `verify-ca`, `verify-full`: el servidor no admite TLS |
| MariaDB 10.6.27 `relational.fel.cvut.cz:3306/sakila`, clave publicada | `disable` OK; modos con TLS: servidor sin TLS; clave entregada: ERROR AUTH 1045 |
| `db.relational-data.org:3306` (datos entregados) | DNS OK; ERROR TCP por tiempo agotado (15 s), igual que en el PC |
| MySQL 8.0.32 Rfam `mysql-rfam-public.ebi.ac.uk:4497` | `require` OK con TLSv1.3; `verify-ca` OK con su CA; `verify-full`: nombre no coincide (certificado sin SAN) |
| Laboratorio LAN: PostgreSQL 16.15 y MariaDB 11.4 con CA propia | Sin CA: `certificate_unknown` en PostgreSQL; con CA: `verify-ca`/`verify-full` OK; nombre nip.io: error de nombre en `verify-full` |
| SSH (OpenSSH 9.7) y proxy tinyproxy con autenticación | SSH→PostgreSQL/MariaDB con `verify-full` OK; SSH→demo públicos OK; huella fijada OK/rechazada; clave SSH o proxy errónea: fase `ssh`/`proxy` |

Mediante el formulario real se probó, guardó y consultó PostgreSQL con `prefer` (`version()`, `current_database()`, `current_user`, 10 filas de `demo_data.house_sales`) y MySQL con `Desactivado` (`VERSION()`, `DATABASE()`, `CURRENT_USER()`, `SHOW TABLES`, 10 filas de `actor`). Los registros de las ejecuciones no contienen ninguna de las contraseñas usadas.

Comprobaciones del estado commiteado: `scripts/verificar.sh` aprobó dependencias, formato, `flutter analyze`, 19 pruebas Flutter, APK de depuración y 42 JUnit (10 nuevas de conexión). Su último paso se detuvo porque `rg` no está en el `PATH` del shell no interactivo de esta sesión; la misma auditoría con `grep` sobre `debugRuntimeClasspath` y `releaseRuntimeClasspath` no encontró Firebase ni GMS, e `integration_test` no entra en release. El APK fusiona `META-INF/services/org.mariadb.jdbc.plugin.TlsSocketPlugin` con el plugin propio y el del controlador. La prueba de integración se repitió desde ese estado en el teléfono: 49 intentos, 24 consultas y el recorrido del formulario, sin discrepancias. El formulario commiteado pasa de `ListView` a `Column`: con la lista perezosa, los campos obligatorios fuera de pantalla no se validaban y se podía enviar un borrador vacío.

### Segunda ronda en dispositivo

El destino MySQL se sustituyó por la base `pubs` de `relational.fel.cvut.cz:3306`; `db.relational-data.org` deja de usarse. Se añadió un salto SSH de pruebas del usuario (OpenSSH 8.9, clave ED25519): la huella que vio el teléfono coincide con `ssh-keyscan` desde el PC y quedó fijada. Tras el salto hay PostgreSQL 16.4 en un puerto local del servidor, sin TLS. Sus datos de acceso solo existen en el almacén cifrado.

| Destino (desde el teléfono) | Resultado real |
| --- | --- |
| MariaDB 10.6.27 `relational.fel.cvut.cz:3306/pubs` | `disable` OK; modos con TLS: servidor sin TLS; formulario y consultas `VERSION()`, `DATABASE()`, `CURRENT_USER()`, `SHOW TABLES`, 10 filas de `authors` |
| PostgreSQL 16.4 por el salto SSH | `disable`/`prefer` OK con huella verificada; modos con TLS: servidor sin TLS; huella distinta: fase `ssh`; contraseña de base errónea: fase `auth`; por el formulario («Túnel SSH» y salto guardado): prueba, guardado y consultas (`version()`, base, usuario, 77 tablas, esquemas) |
| PostgreSQL demo y MySQL Rfam | Sin cambios respecto a la primera ronda |

Ejecución final: 19 intentos, 14 consultas y 3 recorridos del formulario, sin discrepancias; ninguna contraseña en 12.613 líneas de logcat (todas las etiquetas), en la salida de las pruebas ni en `build/`/`.dart_tool`. La app quedó reinstalada y sin el archivo de destinos.

### Claves SSH, secretos y prueba de seguridad

Se añadieron dos métodos para los saltos SSH:
- **Contraseña:** cifrada; en pantalla solo `••••••••`, sin mostrar ni copiar.
- **Clave generada en el teléfono:** la privada queda en la bóveda y no se exporta; la pública se instala en el servidor con la línea solo túnel.

Prueba real en el teléfono contra el salto del usuario:
1. Se generó una clave Ed25519.
2. Se instaló mediante el salto con contraseña y huella.
3. Desde el formulario se creó un salto «Clave privada», se probó, se guardó y se consultó (PostgreSQL 16.4, 77 tablas).
4. Se retiró la clave y la reconexión fue rechazada. Una lectura posterior de `authorized_keys` en el servidor no mostró líneas de prueba.

La prueba de seguridad (ver `SEGURIDAD.md`):
- elevó pgJDBC a 42.7.13, MariaDB Connector/J a 3.5.10 y BouncyCastle a 1.86 por CVE confirmados en OSV;
- excluyó los datos de copias de seguridad y transferencias;
- verificó en el teléfono 0 secretos en claro en los archivos de la app y en logcat.

Con esas versiones, la batería completa pasó en el teléfono: 20 intentos, 19 consultas y 5 recorridos del formulario.

### Pruebas en dispositivo

Los destinos y credenciales de prueba nunca se guardan en el repositorio. `scripts/secretos_pruebas.py` los cifra con AES-256-GCM en `~/.config/dbms-pruebas/destinos.enc` (0600, directorio 0700) usando una clave aleatoria de 256 bits única del equipo, guardada en el llavero de la sesión (Secret Service/GNOME Keyring). Solo sin llavero usa `~/.local/share/dbms-pruebas/clave` (0600) y lo avisa.

- `scripts/secretos_pruebas.py guardar < destinos.json`: cifra y reemplaza; después borrar el JSON en claro (`shred -u`).
- `scripts/secretos_pruebas.py editar`: descifra en un tmpfs privado (`$XDG_RUNTIME_DIR`), abre `$EDITOR`, vuelve a cifrar y sobrescribe el temporal.
- `scripts/secretos_pruebas.py nombres`: lista destinos sin secretos.
- `scripts/secretos_pruebas.py ejecutar -d <id> [--solo TEXTO] [-- args]`: descifra en memoria, entrega el JSON con `adb exec-in` + `run-as` al almacenamiento privado de la app depurable y ejecuta `integration_test/conexion_real_test.dart`, que lo borra al leerlo. No usa `--dart-define`: las credenciales no se compilan en el APK ni quedan en `build/`. `flutter test` desinstala la app al terminar; el script vuelve a instalar la versión normal (`--sin-reinstalar` lo evita).

Formato: `{"destinos":[{"nombre","motor","host","puerto","base","usuario","contrasena","modos":[…],"esperado":{"modo":"ok|dns|tcp|tls|auth|database"},"ca":"PEM","ui":"etiqueta del modo","ssh":{…},"consultas":[…]}],"tuneles":[{…,"metodo":"ssh|proxy","modo","ssh":{"host","puerto","usuario","contrasena","huella"},"proxyHost","proxyPort","proxyUsuario","proxyContrasena","esperado"}]}`. Un destino con `ssh` y `ui` recorre el formulario eligiendo «Túnel SSH» y el salto guardado. Filtrar registros: `adb logcat -s DBMS-Conexion`.

## Comprobaciones

Entorno de referencia: Flutter 3.44.8, Dart 3.12.2, Java 17, SDK Android 36 y mínimo API 26. `flutter doctor` comprobado por el coordinador. No hay dispositivo Android ni emulador instalado en esta sesión.

| Comprobación | Resultado de esta sesión |
| --- | --- |
| Compilación de Java y Kotlin Android | Aprobada |
| JUnit nativo | 32 pruebas aprobadas: 23 del puente, 4 de compatibilidad y 5 de seguridad |
| `scripts/verificar_sin_google.sh` | Aprobado: árbol de dependencias resuelto sin Firebase/GMS |
| Manifiesto Android fusionado | Revisado: sin componentes Google/Firebase/C2DM |
| `flutter analyze` | Aprobado: sin problemas |
| `flutter test` | 14 pruebas aprobadas con `FakeGateway`, sin conexiones reales |
| Formato Dart | 14 archivos revisados, sin cambios necesarios |
| APK completo de depuración | Reconstrucción final aprobada tras cambios TLS e interfaz; salida `build/app/outputs/flutter-apk/app-debug.apk` |
| Firma del APK de depuración | `apksigner verify` aprobado; certificado Android Debug |
| Clases del APK | Revisados todos los archivos DEX: sin descriptores Firebase ni Google Play Services |
| Sintaxis de scripts | `bash -n` aprobado |
| Servidores y dispositivos reales | No ejecutado en la primera etapa; ver «Conexión directa en dispositivo» |

`scripts/verificar.sh` reúne dependencias, formato, análisis, pruebas Flutter, APK, JUnit y auditoría sin Google. El 25 de septiembre se ejecutó el script completo sobre la entrega integrada y terminó con código 0. La firma Android Debug solo corresponde al APK de desarrollo y no es una firma de distribución.

Las pruebas Flutter cubren catálogo y teclado a 390×844, navegación lateral y SQL a 1280×800/1000, respuestas asíncronas y paginación a 1100×1100, texto ampliado al doble a 320×800, teclado de 300 píxeles lógicos, ajustes en horizontal a 800×360 y una tabla con 30 columnas y valores nulos a 360×800. También verifican campos obligatorios, TLS/solo lectura predeterminados, confirmación exacta de producción, ausencia de contraseña en solicitudes SQL, historial de la consulta ejecutada y descarte de respuestas tardías. El límite de exploración etcd se informa cuando hay más de 200 resultados.

## Incidencias de compilación resueltas y avisos

- El plugin Huawei AGCP arrastraba una dependencia antigua de Android Gradle Plugin 4. Se excluyó esa dependencia de compilación para conservar la versión AGP del proyecto.
- Flutter emite avisos de deprecación relacionados con AGP 9. Se registran para una actualización posterior; no justifican cambiar el SDK durante esta migración.
- Las credenciales Pushwoosh/HMS no están configuradas; es un estado previsto. La app conserva gestión de bases de datos y muestra las notificaciones pendientes.
- Corregida la traducción PostgreSQL de `sslMode: required` a `sslmode=require` y seleccionada la fábrica SSL de la plataforma para modos con validación. La prueba con `SslMode` del controlador real y las 32 pruebas nativas aprobaron; APK final regenerado con el cierre de interfaz.

### Prueba solo del túnel SSH

Botón «Probar túnel» en el formulario del salto (valores sin guardar) y «Probar túnel SSH» en la sección SSH del formulario de conexión. El método del puente `testSshTunnel` (`DirectSshTunnelProbe`) resuelve el primer salto, autentica con huella fijada y, desde la conexión, abre un canal `direct-tcpip` hacia servidor y puerto de la base. La contraseña y la URI de la base no se transmiten. No sustituye a «Probar conexión»: TLS y autenticación de la base quedan fuera.

**Saludo y cierre ordenado.** El canal ya no se abre y corta sin datos: `DirectProtocolGreeting` completa un saludo mínimo y espera a que el servidor cierre. PostgreSQL recibe `SSLRequest` (con «S» se negocia TLS y se cierra con `close_notify`); MySQL/MariaDB completa la autenticación con el usuario inexistente `dbms_prueba_tunel` y recibe el rechazo 1045, que no cuenta para `max_connect_errors` (sí puede quedar en el registro del servidor). Otros motores siguen sin saludo. Detalle en `ARQUITECTURA.md`.

**TLS desactivado con SSH.** El informe y la ayuda del formulario decían «el tráfico viaja sin cifrar». Con túnel, SSH cifra el tramo hasta el salto; solo el tramo salto→base va en claro, y no sale del servidor SSH si el destino es `localhost`. Ahora ambos lo indican.

Prueba real en el teléfono (`secretos_pruebas.py ejecutar -d 1ea64fa8 -- --plain-name "prueba solo del túnel SSH"`, desde un worktree con solo estos cambios), salto OpenSSH 8.9p1:

| Caso | Resultado real |
| --- | --- |
| Salto con huella, sin destino | `dns`/`ssh` OK; `forward` omitido |
| Reenvío hacia PostgreSQL 16.4 del salto (`localhost`) | Canal OK; `SSLRequest` → «N», cierre ordenado |
| Mismo salto → PostgreSQL demo, MariaDB 10.6.27 pubs y MySQL 8.0.32 Rfam | Canal OK; PostgreSQL «N»; MariaDB y MySQL completan el saludo con rechazo 1045 |
| Puerto 1 en el salto | `forward` ERROR «no pudo conectar con el destino» |
| Sin huella fijada | OK con advertencia y huella mostrada |
| Huella distinta | ERROR `ssh` («HostKey has been changed») |
| Contraseña de base errónea | Túnel OK: la base no interviene |
| «Probar conexión» sin TLS por el salto | Paso TLS: «SSH cifra el tramo hasta …; de allí a localhost:1201 el tráfico no sale del servidor SSH» |
| Botón «Probar túnel» en el formulario real | Diálogo «Túnel SSH establecido» en los tres saltos válidos |

La rama TLS de PostgreSQL («S») no pudo probarse con un servidor real: ningún destino disponible la ofrece. Está cubierta por JUnit con un servidor TLS local (certificado de `keytool`), que comprueba el `close_notify`. Ninguna contraseña de los destinos aparece en la salida ni en 66.121 líneas de logcat. Comprobaciones en el worktree: `flutter analyze` sin avisos, formato Dart, 72 pruebas Flutter, 59 JUnit (11 del túnel) y APK de depuración compilado por el script.

## Manipulación de datos (25 de septiembre, noche)

Se revisó cómo lo resolvía el original (`TableDataBrowser.vue`, `MetadataBrowser.vue`, `CreateTableEditor.vue`, `QueryWorkbench.vue`) y se mejoraron sus fallos: allí los filtros concatenaban literales, el orden no desempataba por clave, los scripts dependían del controlador (MariaDB los rechaza sin `allowMultiQueries`), el esquema elegido no se aplicaba y buena parte de la estructura de tablas era código inalcanzable.

**Entregado.**
- **Motor:** método de puente `script` (`DirectJdbcScriptRunner`): sentencias en una conexión dedicada, con parada en error, transacción opcional con reversión, cancelación y resultados por sentencia. La seguridad se valida antes de abrir la conexión. `query` aplica `search_path` en PostgreSQL con `set_config('search_path', quote_ident(?), false)` y lo restaura antes de devolver la conexión al grupo (`Connection.setSchema` no existe en el `android.jar`). Además, abrir/guardar/compartir `.sql` en `ResultFilesBridge`.
- **Consola:** divisor por motor (cadenas, `E'...'`, comentarios, dollar-quoting, `DELIMITER`, `GO`), «Ejecutar» sobre selección o sentencia bajo el cursor, «Ejecutar script», formateador que conserva cadenas y comentarios, tarjetas por sentencia con línea y botón para ubicar el error.
- **Tablas:** página con «Datos» y «Estructura» (columnas, índices, claves foráneas); vistas de solo consulta.
  - Filtros por columna siempre parametrizados (LIKE con `ESCAPE '!'`; en PostgreSQL, números y booleanos tipados y `CAST(... AS TEXT)` solo para tipos no textuales).
  - Orden con desempate por clave primaria y página de 20 a 100 filas.
  - Edición desde la hoja de celda o el formulario, con cambios fusionados por fila.
  - Barra fija de cambios pendientes y revisión con el SQL parametrizado.
- **Pruebas reales:** `scripts/pruebas_datos.py` (Docker + `adb reverse`, contraseñas aleatorias fuera del repositorio) e `integration_test/datos_real_test.dart`.

**Defectos que solo aparecieron en el teléfono**, ya corregidos:
- pgJDBC 42.7.13 llama a `closeOnCompletion()` (JDBC 4.1) por las interfaces `java.sql` desde `PgDatabaseMetaData`. En Android fallaban **todos los metadatos de PostgreSQL y las transacciones de filas** («No interface method closeOnCompletion()»). `android/db-drivers.gradle` reescribe con ASM las dos llamadas hacia `PgStatement` y un JUnit comprueba el bytecode empaquetado. Un análisis del pool de constantes de los tres controladores contra el `android.jar` 36 no encontró otras llamadas ausentes en las rutas usadas; quedan sin uso `BatchUpdateException` con `long[]` y `Time.toLocalTime` (pgJDBC) y `SQLType` (MariaDB).
- Las tarjetas de resultado del script trataban `extra_results` como lista (el motor envía un entero) y no se dibujaban.
- «Revisar y confirmar» quedaba al final de 30 filas, fuera de pantalla; ahora está en una barra fija.

**Prueba real**: Redmi Note 9S (Android 12). PostgreSQL 16 y MariaDB 11.4.13 en Docker, expuestos al teléfono con `adb reverse`. Comando: `scripts/pruebas_datos.py iniciar` y luego `ejecutar -d 1ea64fa8`. Resultado: 11/11 pruebas.

| Caso | Resultado real (PostgreSQL y MariaDB) |
| --- | --- |
| Metadatos | Tablas/vistas, `id` PK autoincremental, índice y FK de `pedidos`, PK compuesta de `lineas` |
| SQL de tabla (`buildTableQuery`) | LIKE con `%_` literal, `saldo > 600`, fecha exacta y por prefijo, booleano + NULL, orden descendente con página, nombres con comillas; en PostgreSQL también uuid y jsonb |
| Esquema | Consulta sin calificar con esquema `ventas`; tres consultas posteriores del grupo vuelven a `public` |
| Scripts | 4 sentencias con `;` dentro de cadenas; transacción revertida por clave duplicada (sin rastro de la primera inserción); continuar tras error; confirmación; lectura; rechazos de solo lectura, conexión de lectura y producción sin nombre; cancelación de `pg_sleep(20)`/`SLEEP(20)` en unos 2 s |
| Transacción de filas | Insertar, actualizar, reversión íntegra si un cambio afecta 0 filas, PK compuesta, nombres `"Productos Especiales"`/`"Código"` |
| Interfaz (PostgreSQL) | Explorar → `ventas.clientes` → editar celda → revisar → confirmar (verificado en la base); «Abrir en consola» → script de 2 sentencias en modo escritura con confirmación (verificado en la base) |

Ninguna de las dos contraseñas aparece en la salida de las pruebas ni en 83.684 líneas de logcat.

**Comprobaciones:**
- Flutter: formato Dart, `flutter analyze` sin avisos y 142 pruebas.
- JUnit: 84 (19 del ejecutor de scripts y 1 del bytecode de pgJDBC).
- Auditoría de `debugRuntimeClasspath` y `releaseRuntimeClasspath` sin Firebase/GMS (ASM solo está en el classpath de compilación).
- APK de depuración compilado e instalado por la prueba de integración.

**Memoria**: el equipo tiene 14 GB. Durante esta sesión se agotó la memoria y VS Code se reinició dos veces. El usuario aclaró que la causa fueron otros proyectos y pestañas abiertas, no el proyecto, así que no hace falta limitar Gradle.

## Autocompletado, diseñador de tablas y exportación completa (28 de septiembre)

A petición del usuario, toda capacidad relacional nueva se prueba en el teléfono contra **MySQL real y PostgreSQL**. MariaDB queda como opcional (`iniciar --mariadb`). `scripts/pruebas_datos.py` levanta PostgreSQL 16.15 y MySQL 8.4.11 desde `605f34f`. El semillado de MySQL fuerza `--default-character-set=utf8mb4`: sin locale, el cliente de la imagen usaba latin1 y codificaba dos veces «Código».

**Entregado.**
- **Exportación completa** (`38f4869`): método `exportQuery` en streaming a CSV, JSON y XLSX (detalle en `ARQUITECTURA.md`). Está en «Exportar todo el resultado» de la consola, que exporta solo la sentencia de lectura ya ejecutada, y en «Exportar todo…» de la tabla, con los filtros y el orden activos. Diálogo con formato, guardar o compartir, progreso y cancelación.
- **Autocompletado SQL** (`cac1855`):
  - palabras clave por motor, tablas y columnas desde metadatos;
  - columnas por alias o calificador y tablas del esquema de la sesión;
  - sin sugerencias dentro de cadenas ni comentarios.
- **Diseñador visual de tablas** (`5b8a5e5`):
  - «Nueva tabla» en el explorador, con pestañas de columnas, índices, claves foráneas, opciones y vista previa SQL;
  - la pestaña «Estructura» añade, renombra y elimina columnas, índices, claves foráneas y la tabla;
  - eliminar una tabla exige escribir su nombre completo, además de la confirmación de producción.

  Solo para PostgreSQL y MySQL/MariaDB y nunca en conexiones de solo lectura.

**Defectos encontrados y corregidos:**
- MySQL 8.4 rechaza un predeterminado literal en `TEXT`, `BLOB` y `JSON` («can't have a default value»), y el generador lo emitía sin paréntesis. Ahora usa `DEFAULT ('…')`.
- Con el teléfono en horizontal y el teclado abierto:
  - el `NavigationRail` desbordaba 197 píxeles; ahora se desplaza (`e5bc1a7`);
  - la barra de sugerencias bajo el editor quedaba tapada; ahora se fija encima del teclado mientras el editor tiene foco.
- El mensaje de confirmación del diseñador mostraba «dbms_datos / .» en MySQL, que no tiene esquema.
- La primera ronda falló por la autorrotación del teléfono, que estaba de lado. Las pruebas ahora fijan la orientación vertical, y el autocompletado de MySQL gira a horizontal a propósito. `_tap` comprueba si el toque llega de verdad al objetivo, no solo si el centro cae en pantalla: un botón tapado por la barra de navegación inferior hacía fallar el recorrido.

**Prueba real**: Redmi Note 9S (Android 12) con PostgreSQL 16.15 y MySQL 8.4.11 en Docker. Comando: `scripts/pruebas_datos.py iniciar` y luego `ejecutar -d 1ea64fa8`. Resultado: **19/19 pruebas**; las 7 omitidas son las de MariaDB, que no se inició.

| Caso | Resultado real (PostgreSQL y MySQL) |
| --- | --- |
| Exportación completa | CSV/JSON/XLSX de 2.503 filas (más que el lote de 1.000); BOM, protección `=SUMA`, número de 23 dígitos exacto, NULL distinto de texto vacío; límite con `truncated`; descarte del archivo; rechazo de `DELETE` |
| Exportar tabla con filtros | `buildTableExportQuery` con `saldo > 600` y orden descendente: 3 filas en orden 60, 59, 58 |
| DDL del diseñador | `CREATE TABLE "Diseño Prueba"`: identidad/`AUTO_INCREMENT`, `VARCHAR(80)` con predeterminado `O'Brien \ camino`, `NUMERIC/DECIMAL(10, 2)`, `BOOLEAN`, `TEXT` con predeterminado, `UNIQUE`, índice compuesto, FK con `ON DELETE SET NULL` y comentarios. Fila insertada solo con la FK: todos los predeterminados correctos. Columnas, índices y FK verificados con `metadata` |
| Estructura | Añadir columna (`CURRENT_TIMESTAMP` y comentario), renombrar a `observación`, eliminarla; añadir y eliminar índice único; eliminar y volver a añadir FK; renombrar y eliminar la tabla. Todo verificado con metadatos. El DDL en modo lectura se rechaza en Android |
| Interfaz «Nueva tabla» | Explorar → «Nueva tabla» → nombre → «Añadir columna» → vista previa → «Crear tabla» → confirmar. La tabla aparece en el explorador con `id` PK y `cantidad` |
| Interfaz autocompletado | `SELECT * FROM cli` → chip `clientes`; `SELECT c.no FROM clientes c` → chips `nota` y `nombre` → `c.nota`. PostgreSQL en vertical (esquema `ventas`); MySQL en horizontal con teclado |
| Anteriores | Metadatos, filtros, esquema de sesión, scripts, transacciones de filas y recorrido de edición de PostgreSQL siguen aprobados |

Ninguna de las dos contraseñas aparece en la salida de las pruebas ni en 128.092 líneas de logcat.

**Comprobaciones:**
- Flutter: formato Dart, `flutter analyze` sin avisos y **248 pruebas**, entre ellas 41 de autocompletado, 7 de la consola con sugerencias, 30 del DDL, 9 del diseñador y la del riel en horizontal con teclado.
- Esta fase no cambia código Android. Siguen vigentes los 111 JUnit de `38f4869` y la auditoría sin Google tras el parche ASM. El APK de depuración lo compila e instala la prueba de integración.

## Conexiones precargadas y versionado (28 de septiembre)

**Conexiones precargadas.** Tras `scripts/pruebas_datos.py ejecutar`, el teléfono queda con la app de depuración instalada, «Pruebas PostgreSQL» y «Pruebas MySQL» guardadas y `adb reverse` activo. No hace falta volver a registrarlas para probar a mano. `precargar -d <id>` repite solo ese paso, por ejemplo tras `iniciar`, que genera contraseñas nuevas; las conexiones se actualizan por nombre. Seguridad del mecanismo en `SEGURIDAD.md`.

**Versionado.** `scripts/version.py` identifica y crea versiones; las reglas están en `TECNICA.md`, «Versionado».
- La versión de `pubspec.yaml` era `0.1.0+1` desde el primer commit, sin etiquetas ni registro de cambios.
- Las compilaciones de depuración llevan el commit en el `versionName`.
- Ajustes muestra la versión real del paquete, antes «versión Flutter inicial».

**Defecto encontrado**: el script filtraba logcat por hora con `adb shell date "+%m-%d %H:%M:%S"`, pero `adb shell` une los argumentos con espacios y partía el formato. `adb logcat`, en cambio, escapa sus argumentos por su cuenta.

**Prueba real** (Redmi Note 9S, PostgreSQL 16.15 y MySQL 8.4.11): **21/21**; las 7 omitidas son de MariaDB.
- La prueba «precarga:» consulta cada base con la conexión guardada, cuya contraseña está cifrada en Android: `COUNT(*)` = 60 en ambas.
- Ajustes muestra `Versión 0.1.0-dev+67843bdd (1) · depuración`.
- Tras la ronda, el catálogo muestra «2 configuradas» (captura de pantalla). Repetir `precargar` mantiene 2 conexiones y borra el archivo.
- Ninguna contraseña aparece en la salida ni en 131.625 líneas de logcat.

**Comprobaciones:**
- Flutter: `flutter analyze` sin avisos y 251 pruebas (3 nuevas de la versión).
- JUnit: 115 (4 nuevas del importador).
- APK de depuración compilado con `versionName` `0.1.0-dev+<commit>`.
- Auditoría de `debugRuntimeClasspath` y `releaseRuntimeClasspath` sin Firebase/GMS.

Este equipo no tiene `rg` en el `PATH`, que exige `verificar_sin_google.sh`. Se usó un binario `rg` ya presente en el equipo, añadido al `PATH` solo para esa orden.

### Inserción en tablas con clave sin autoincremento (28 de septiembre)

**Defecto informado por el usuario.** Al insertar en `public.notas` (`id int PRIMARY KEY`, sin autoincremento ni predeterminado), el formulario permitía «Omitir (predeterminado)» para `id`. Al confirmar, PostgreSQL rechazaba la fila con su mensaje en inglés: «null value in column "id" … violates not-null constraint».

**Corrección** (`6771cd6`):
- Una columna NOT NULL sin predeterminado ni autoincremento no ofrece «Omitir» y se marca como obligatoria.
- Un valor vacío en una columna no textual (número, fecha, booleano, uuid, JSON) se señala en el propio campo antes de añadirlo a pendientes.
- `DirectErrors` antepone una explicación en español a las violaciones de NOT NULL, unicidad, clave foránea y CHECK, según el SQLSTATE de PostgreSQL y el código de MySQL/MariaDB (1048, 1364, 1062, 1451, 1452, 3819), y conserva el detalle del servidor.

**Prueba real**: **24/24** en el teléfono con PostgreSQL 16.15 y MySQL 8.4.11.
- Recorrido de la interfaz sobre `public.notas`:
  1. «Añadir a pendientes» con `id` vacío se rechaza sin enviar nada.
  2. Con `id` = 2 y `texto` = «prueba» se confirma la transacción, verificada en la base.
- En ambos motores, `lineas` sin `producto` devuelve «Falta un valor obligatorio…» y una clave primaria repetida devuelve «Ya existe una fila…».
- Sin contraseñas en 135.052 líneas de logcat.

**Comprobaciones:** Flutter 254 pruebas y JUnit 118.

## Rediseño shadcn para tablet y móvil (28 de septiembre)

Implementado sobre la aplicación existente, sin cambios en el puente, networking, modelos del motor ni almacenamiento:

- `shadcn_flutter` 0.0.53, tokens centralizados y oscuro predeterminado; Claro/Sistema conservados. Formularios especializados existentes comparten el tema. Traducción española de componentes y menús del paquete.
- Tres shells por ancho disponible: compacto `<600`, intermedio `600–839` y amplio `>=840`. Riel/explorador ajustable persistente en amplio, explorador temporal en intermedio y navegación secuencial en compacto. El navegador interno conserva editor, resultados y rutas al redimensionar y al abrir tablas.
- Catálogo sin cards por conexión; árbol de metadatos real bajo demanda con tablas/vistas, paginación, búsqueda, selección y estados de carga/error/desconexión. La selección de una conexión no se presenta como prueba de conectividad.
- Editor SQL plano, toolbar, paneles simultáneos en amplio y pestañas Consulta/Resultados/Estructura en anchos menores o altura reducida. Se conservan scripts, parámetros, seguridad, autocompletado, historial, biblioteca y exportaciones.
- Resultados densos, NULL distinguible, desplazamiento horizontal y detalle de fila. La tabla editable tiene cabecera fija, construcción perezosa de filas, controles accesibles y formulario de fila compatible con teclado. Reabrir una edición conserva los valores pendientes.
- Selector rápido y paleta con smoked glass acotado, `Ctrl+K`, flechas, Intro/Escape; `Ctrl+Enter` ejecuta SQL. Editor, grid, árbol y listas permanecen opacos.
- La prueba de navegación detectó un permiso de salida calculado con una cola de cambios desactualizada. Retorno, cambio de sección/conexión y abrir en consola comprueban ahora el estado actual y respetan cancelar/confirmar el descarte.
- Corregidos desbordamientos con texto doble, explorador a 248×116 dp y overlays con teclado horizontal. `DrawerOverlay` permite abrir los selectores shadcn en Android.

**Comprobaciones reales de esta entrega:**

| Comprobación | Resultado |
| --- | --- |
| `flutter analyze` | Sin incidencias |
| Suite Flutter completa | **292 pruebas aprobadas**; gateways simulados |
| Ajuste final de ancho máximo de sheets | **17 pruebas de consultas/scripts aprobadas** |
| JUnit Android | **118 pruebas**, 0 fallos/errores/omitidas; tarea Gradle satisfactoria |
| Auditoría de dependencias resueltas | Sin Firebase ni Google Play Services en `debugRuntimeClasspath` |
| Widgets de tamaños solicitados | 360×800, 800×360, 600×960, 800×1280, 840×1180 y 1280×800 sin desbordamientos; también 320 dp con texto doble |
| Datos extensos y navegación | 30 columnas, scroll, NULL, detalle y edición con teclado; resize conserva SQL/resultados/ruta; descarte pendiente protegido |
| Teclado físico simulado | Ctrl+K, flechas, Intro, Escape y Ctrl+Enter comprobados en pruebas de widgets |
| Android físico | Recorrido de presentación aprobado en Redmi Note 9S / Android 12: consulta, detalle de fila, selector con teclado, paleta y orientación portrait/landscape; datos simulados, sin acceso al motor ni bóveda |
| Capturas | Seis tamaños en `build/ui-review/workspace-*.png` y tres capturas físicas `android-*.png`, revisadas visualmente |

Las capturas y registros están en `build/ui-review/` y `build/verification/` (ignorados por Git). El recorrido físico usa `flutter drive --keep-app-running` para evitar la desinstalación automática y conservar los datos; al cierre se reinstala con `adb install -r` el APK normal. La compilación incluye los avisos previos de Kotlin/AGP, sin convertirlos en errores.

**Límites:** las tablets se validaron por viewport en widgets, no en hardware de 7–11 pulgadas. Falta evaluar fluidez/GPU, stylus y ratón físicos en tablets; la simulación de teclado no acredita un periférico real. No se repitieron las conexiones a bases reales de sesiones anteriores ni se reclama nueva paridad del motor. Diseño, organización y reproducción en [DISENO_INTERFAZ.md](DISENO_INTERFAZ.md).

**Siguiente acción reproducible:** instalar el APK normal en una tablet y recorrer consultas, cambio de conexión, tabla extensa, edición pendiente, teclado y selección con ratón/stylus; registrar modelo, ancho lógico y resultado. Para repetir automáticamente la presentación en Android usar el comando de `DISENO_INTERFAZ.md` y restaurar después el APK normal.

## Modificar columnas y claves foráneas compuestas (29 de septiembre)

Parte de la pregunta del usuario sobre `notas.id`: el autoincremento es una propiedad de la columna, y ahora se puede cambiar desde la app.

**Cambios:**
- «Estructura» → menú de la columna → «Modificar columna», en `dfe9af1`. Cambia tipo, longitud o escala, NULL, autoincremento, valor predeterminado y comentario, con vista previa del SQL. Detalle en `ARQUITECTURA.md`.
  - PostgreSQL: un `ALTER COLUMN` por atributo, en una transacción. Hacer autoincremental añade una identidad y `setval` continúa tras el máximo.
  - MySQL/MariaDB: `MODIFY COLUMN` con la definición completa, conservando lo que no se cambia.
  - Las columnas generadas no ofrecen la acción.
- Android completa los metadatos de columnas y de FK (contrato en `TECNICA.md`).
  - Formatos comprobados antes de programar: MySQL publica el predeterminado sin comillas, o como expresión con `\'` si es `DEFAULT_GENERATED`. MariaDB lo publica ya como SQL.
  - `default_sql` unifica ambos. Lo prueban cuatro pruebas JUnit nuevas.
- Claves foráneas compuestas en «Nueva tabla» y «Estructura» («Añadir columna a la clave»). La lista agrupa las filas del puente por nombre y muestra las reglas.

**Defecto del rediseño encontrado en el teléfono** (`8aafb0e`). En horizontal con el teclado, en la consola:
- el teclado deja unos 123 dp y la columna desbordaba 86 px;
- la barra de sugerencias quedaba bajo el teclado, así que la prueba no podía tocar ninguna sugerencia.

Las pruebas de widgets no lo veían: no simulaban la barra de estado ni la cabecera del shell. Se midió con una sonda temporal en el teléfono, que no se versiona: 2168×1080 px, dpr 2,75, teclado de 639 px y barra de estado de 102 px. Solución descrita en `DISENO_INTERFAZ.md`. Tras corregirlo, el editor mide 75 dp y las sugerencias y «Ejecutar» se pueden tocar. Una prueba de widgets reproduce esas medidas.

**Pruebas reales adaptadas al rediseño** (`05816e2`). Las pruebas de interfaz con bases reales seguían buscando las tarjetas «Explorar», la pestaña «Consultas» y los botones Material anteriores, y fallaban por eso. La línea base, antes de adaptarlas, confirmó que todas las pruebas sin interfaz pasaban.

**Prueba real**: **35/35** en el Redmi Note 9S (Android 12) con PostgreSQL 16.15, MySQL 8.4.11 y MariaDB 11.4.13.
- En la ronda completa quedó un único fallo: «Permitir escritura» se había movido a «Opciones de consulta». Se corrigió la prueba y se repitió sola: **1/1**.
- Modificar columnas en los tres motores:
  - Una clave `int` sin autoincremento pasa a autoincremental, y la fila siguiente recibe `id` 6 tras los valores 1 y 5. Después se quita.
  - PostgreSQL: `text` pasa a `varchar(40)` NOT NULL con el predeterminado `'it''s'`, y `int` pasa a `boolean` mediante `USING`.
  - MySQL/MariaDB conservan colación `utf8mb4_bin`, predeterminado, `ON UPDATE CURRENT_TIMESTAMP(3)`, comentario y la expresión `(_utf8mb4'hola')`, comprobado con los metadatos antes y después.
- FK compuesta `(pa, pb) → (a, b) ON DELETE CASCADE`:
  - una fila huérfana se rechaza con «La operación rompe una clave foránea…»;
  - el borrado en cascada funciona.
- Interfaz sobre `public.notas.id`: «Modificar columna» → «Autoincremento» → «Aplicar» → «Confirmar». Después, «Insertar fila» omite `id` («La base genera el valor.») y la base asigna 2. Al terminar se restaura la tabla.
- Autocompletado en horizontal con teclado (MySQL), «Nueva tabla», inserción, edición de fila y script: aprobados con el rediseño.
- Sin contraseñas en la salida ni en logcat, 9.325 líneas tras limpiarlo.

**Comprobaciones:** `flutter analyze` sin avisos; Flutter **305** pruebas; JUnit **122**, 0 fallos; APK de depuración compilado. No se cambiaron dependencias.

**Siguiente acción reproducible:** `scripts/pruebas_datos.py iniciar --mariadb` y `ejecutar -d <id>`. Para probar a mano, abrir «Pruebas PostgreSQL» → `public` → `notas` → «Estructura» → menú de `id` → «Modificar columna».

## Pendientes resueltos: diagnósticos, paginación, SQL Server y seguridad (29 de septiembre)

El usuario pidió resolver lo pendiente. Un agente en un worktree aislado trabajó los hallazgos de seguridad sin usar el teléfono. El coordinador revisó su diff, lo integró por hallazgo y lo comprobó en el dispositivo. El resto lo hizo el coordinador.

**Defectos reales encontrados por las pruebas en el teléfono:**

| Defecto | Efecto | Commit |
| --- | --- | --- |
| `pg_cancel_backend`/`pg_terminate_backend` recibían el PID como `bigint` | Cancelar o terminar sesiones en PostgreSQL nunca funcionó | `c1d5d89` |
| El motor limitaba la consola a 500 de desplazamiento y 501 filas | La página 11 mostraba una fila y no había más, sin aviso | `d7cd7b5` |
| El grupo solo comprobaba `isClosed()`; jTDS no implementa `isValid` | Tras terminar una sesión ociosa, la consulta siguiente fallaba | `047e55d`, `71c977b` |
| jTDS traduce `setMaxRows` en `SET ROWCOUNT` | En SQL Server, un script que insertaba 2.500 filas insertaba 51 y lo daba por bueno | `774926a` |
| `SELECT ... INTO` se clasificaba como lectura (S14) | Creaba tablas en conexiones de solo lectura | `774926a` y el cambio de solo lectura en el servidor |
| Bloqueos en MySQL sin `performance_schema` o sin permisos | Lista vacía o error crudo | `c1d5d89` |

**Cambios:**
- Consola: «Página anterior», pie con el rango de filas y aviso para exportar más allá de 10.000 filas.
- Explicaciones en español para la falta de permisos y para los errores de SQL Server: 515, 2627/2601, 547, 229… y 6102.
- Diagnósticos avisan de que MySQL sin PROCESS solo muestra sesiones propias y ocultan el prefijo `SET STATEMENT ... FOR` de MariaDB.
- Solo lectura impuesta también por el servidor. En PostgreSQL, `readOnlyMode=always` hace que `nextval` se rechace; en MySQL/MariaDB se usa `assureReadOnly`. El grupo conserva el modo de solo lectura.
- `pruebas_datos.py` ahora ofrece:
  - `performance_schema` activo en MySQL;
  - `dbms_app` con permisos de monitorización y `dbms_lectura` sin ellos;
  - `--sqlserver`: SQL Server 2022 con los mismos datos; la contraseña de sa no sale del contenedor;
  - `--ssh`: un sshd desechable que salta hacia PostgreSQL y guarda las huellas reales.

**Seguridad S4, S5, S6, S10 y S11** (`4700876`, `31cb1c4`, `724979b`, `8415caf`, `4d73bf4`). Detalle y evidencia en `SEGURIDAD.md`.
- S6: confianza en el primer uso, con un sshd real.
- S10: `FLAG_SECURE`. `dumpsys window` muestra `SECURE` y `screencap` no obtiene imagen.
- S11: AAD, con migración real desde la v0.4.0.
- S4/S5: manifiesto fusionado sin componentes push exportados.

El agente partió de la v0.3.0. Su parche se aplicó con fusión a tres vías sin conflictos.

**Bloqueo de entorno.** Al automatizar el selector de documentos, MIUI rechazó `adb shell input` con:
`java.lang.SecurityException: Injecting to another application requires INJECT_EVENTS permission`.
Guardar, compartir e importar con el selector siguen como prueba manual; ver pendiente 1.

**Prueba real:** **53/53** en el Redmi Note 9S (Android 12), sin omitidas, con:
- PostgreSQL 16.15, MySQL 8.4.11, MariaDB 11.4.13 y SQL Server 2022 CU27 (16.0.4295.3);
- un salto SSH (OpenSSH de Alpine 3.20).

Evidencia en el teléfono:
- `nextval` en solo lectura: el servidor lo rechaza («cannot execute nextval() in a read-only transaction»).
- `SELECT ... INTO`: la app lo rechaza en los cuatro motores.
- Sin contraseñas (9 secretos) en la salida ni en 8.752 líneas de logcat.

**Comprobaciones:** `flutter analyze` sin avisos; Flutter **314** pruebas; JUnit **137**; APK de depuración; auditoría sin Firebase/GMS.

**Siguiente acción reproducible:**
```
scripts/pruebas_datos.py iniciar --mariadb --sqlserver --ssh
scripts/pruebas_datos.py ejecutar -d <id>
```
Para probar a mano:
- Diagnósticos: Explorar → «Diagnósticos» con una consulta larga en otra sesión.
- «Proteger pantalla»: en Ajustes.
- Selector: exportar y «Guardar página CSV».

## Pendientes priorizados

0. Seguridad (ver `SEGURIDAD.md`). Pendientes:
   - S14 en SQL Server, donde jTDS no permite imponer la lectura en el servidor y solo queda el clasificador léxico;
   - S12: reglas `keep` para activar R8.
1. Selector real de Android: guardar y compartir la exportación y `.sql`, e importar un archivo de clave SSH. En el Redmi, adb no puede pulsar en otra app: `SecurityException: Injecting to another application requires INJECT_EVENTS permission`. Hay dos salidas:
   - prueba manual;
   - activar «Depuración USB (ajustes de seguridad)» en las opciones de desarrollador de MIUI y automatizarla con uiautomator. El selector es DocumentsUI de Google: carpeta Descargas y botón `android:id/button1` («GUARDAR»).
2. Diseñador para SQL Server: tipos T-SQL, `IDENTITY`, `sp_rename` y restricciones DEFAULT con nombre. Las demás funciones de datos ya están comprobadas con SQL Server 2022.
3. Diseñador: editar restricciones CHECK, reordenar columnas (MySQL `AFTER`) y cambiar la clave primaria de una tabla existente.
4. Edición en la interfaz de Redis (valores y TTL), MongoDB (documentos) y etcd (put/delete). Validar en el teléfono el historial, el SQL guardado, los parámetros y Explain.
5. Configurar Pushwoosh/HMS fuera de Git y probar la recepción con la app activa, en segundo plano y cerrada, en un dispositivo Huawei.
6. Probar tabletas físicas, ratón y stylus; texto ampliado y retorno en el teléfono.
7. Preparar firma y distribución cuando el usuario lo solicite; no ejecutar `git push` ni publicar releases sin petición explícita.

## Integración del trabajo de otra sesión

Al comenzar la sesión de conexión directa había cambios sin commit de una sesión anterior. A petición del usuario se integraron en commits separados por función (`ab3dabe`, `cd281be`, `48f0ba1`), cada uno verificado con formato, `flutter analyze` sin avisos, pruebas Flutter y JUnit; las 13 advertencias de estilo (llaves en `if`) se corrigieron con `dart fix`. El selector de método de conexión va aparte (`c4c4cc1`).

## Cómo retomar

1. Leer `AGENTS.md`, este documento y `PARIDAD.md`; revisar `git status --short` y `git log -8 --oneline`.
2. Consultar arquitectura y skill correspondiente. Elegir una capacidad pendiente verificable y asignar archivos sin solapamiento.
3. Ejecutar comprobaciones para reproducir el estado; registrar versiones o bloqueos relevantes.
4. Implementar, probar y actualizar resultados y siguiente acción. Mantener commits por unidad funcional.
5. Al cerrar una entrega, `scripts/version.py actual` y, si procede, `crear` para registrar la versión.

La configuración `.vscode/settings.json` fue añadida desde el entorno del usuario en el commit `56dbc28`. Se conserva sin modificarla. También se detectó `origin` apuntando a `https://github.com/AryelRS/DBMS.git`, con la referencia local `origin/main` en ese commit al retomar. El agente no creó ese remoto ni ejecutó `push`; el cierre de documentación se registra localmente.

## Bitácora de entregas

Los commits locales conservan el detalle de cambios. Esta primera etapa deja una aplicación compilable y verificada mediante pruebas automáticas; la paridad completa y la validación física siguen pendientes.

- `566f680`: proyecto Flutter Android inicial en español.
- `8465cc0`: fases, arquitectura, agentes, skills y procedencia.
- `4714389`: adaptación del motor Android y puente Flutter.
- `ef196cd`: integración Android y notificaciones Pushwoosh/HMS sin GMS.
- `d06e37c`: corrección de modos TLS PostgreSQL y prueba de seguridad adicional.
- `8526edb`: herramientas reproducibles de verificación y ajustes del repositorio.

- `462de7a`: interfaz Flutter adaptable y 14 pruebas de comportamiento.
- `56dbc28`: configuración Java del editor, añadida desde el entorno del usuario.
- `5d45bef`: modos TLS explícitos, CA propia, verificación de nombres compatible con Android y prueba de conexión por fases.
- `11e5c2b`: prueba de integración de conexiones reales en dispositivo.
- `ab3dabe`, `cd281be`, `48f0ba1`: trabajo pendiente de otra sesión (parámetros y exportación; edición, diagnósticos y NoSQL; saltos SSH y proxy).
- `c4c4cc1`: selector del método de conexión en el formulario.
- `ae0ec8a`: método `script` y `search_path` en el motor; archivos `.sql`.
- `03c7f94`: metadatos de pgJDBC compatibles con el `java.sql` de Android.
- `73b6c2e`: scripts SQL en la consola.
- `228bade`: estructura de tablas, filtros, orden y edición de filas.
- `431f5bb`: pruebas de datos en el teléfono con bases desechables.
- `605f34f`: pruebas de datos con MySQL 8.4 además de PostgreSQL.
- `38f4869`, `e2351dd`: exportación completa en CSV, JSON y XLSX, y su prueba en el teléfono.
- `e5bc1a7`: riel de navegación desplazable en horizontal con teclado.
- `cac1855`: autocompletado SQL y exportación completa desde la consola.
- `5b8a5e5`: diseñador visual de tablas y edición de estructura.
- `3b7a3cd`: pruebas en el teléfono del autocompletado, el diseñador y la exportación de tablas.
- `43dfbde`, `67843bd`: conexiones de prueba precargadas en la app de depuración, y su prueba.
- `023f076`: versionado con `scripts/version.py` y versión instalada visible en Ajustes.

Desde aquí, cada versión y sus cambios quedan en `CHANGELOG.md` y en las etiquetas `vX.Y.Z`.

## Artefacto comprobado al cierre

APK de depuración: `build/app/outputs/flutter-apk/app-debug.apk` (ignorado por Git).
SHA-256 de la compilación verificada el 25 de septiembre:
`b2483e942a97a53137eb7d1d8fafaa8b91db3c43ed7b4d4bca533bcdda5ed56c`.
La firma fue verificada con `apksigner`; el APK no se ha instalado en un dispositivo.

El commit de cierre documenta estos resultados; consultar `git log -1` para su identificador, evitando una referencia circular al propio commit.
