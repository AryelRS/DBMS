# Seguridad

Informe de la prueba de seguridad del 25 de septiembre de 2026 y modelo de seguridad vigente. Se actualiza cuando cambian dependencias, permisos, almacenamiento de secretos o transportes.

## Modelo de amenazas

DBMS es una herramienta de administración que conecta **directamente** desde el teléfono con las bases de datos. Por diseño, el dispositivo guarda las credenciales de las bases y de los saltos SSH. Es aceptable para uso personal o de un equipo técnico. No es la arquitectura adecuada para una aplicación de usuarios finales: en ese caso las credenciales de la base no deben salir del servidor. Hace falta una API propia con autenticación por usuario y un usuario de base con privilegios mínimos.

| Amenaza | Control |
| --- | --- |
| Otra app del dispositivo | Datos en el almacenamiento privado; secretos cifrados con Android Keystore; FileProvider no exportado |
| Robo del teléfono sin root | Keystore no exporta la clave AES; copias y transferencias excluidas |
| Red no confiable (Wi-Fi pública) | `verify-full` por defecto; CA propia opcional; SSH con huella fijada; avisos en modos sin verificación |
| Servidor SSH suplantado | Huella SHA256 fijada obligatoria para toda conexión SSH (confianza en el primer uso con confirmación explícita) y para instalar claves |
| Registros y soporte | Sin usuario, contraseñas ni cadenas en logcat; trazas redactadas solo en depuración |
| Interfaz | Contraseñas siempre ofuscadas, sin «mostrar» ni copiar; los secretos guardados nunca vuelven a Flutter |

Fuera de alcance: dispositivos con root o instrumentados, que pueden leer la memoria del proceso mientras se usa una credencial.

## Almacenamiento de secretos

- `SecureVaultStore` cifra cada registro con AES-256-GCM (IV aleatorio de 12 bytes, etiqueta de 128 bits). La clave `dbms_flutter_vault_v1` se genera dentro de Android Keystore y no es exportable.
- Conexiones, saltos SSH, claves privadas, frases de paso, cadenas de conexión e historial se guardan completos en la bóveda.
- Flutter solo recibe indicadores (`hasPassword`, `hasProxyPassword`, `hasPrivateKey`, `hasPassphrase`) y datos públicos: huellas y claves públicas. Un campo vacío al editar conserva el secreto cifrado.
- `SecretField` muestra `••••••••` para un secreto guardado. El texto es siempre ofuscado: Flutter desactiva copiar y cortar, y el menú solo ofrece pegar y seleccionar. El teclado no aprende lo escrito (`enableIMEPersonalizedLearning: false`). No hay botón para mostrar la contraseña.

## Autenticación SSH

**Contraseña.** Se guarda cifrada con el salto y se envía solo al servidor SSH verificado por su huella. En pantalla aparece ofuscada y no puede copiarse.

**Clave generada en el dispositivo.** Pensada para manejarse con cuidado:

1. Android genera el par (Ed25519 recomendado; RSA 3072 para servidores antiguos). La clave privada se escribe en formato OpenSSH, se cifra en la bóveda y **no se puede exportar ni copiar**. Si se desinstala la app o se borran sus datos, se pierde; conviene mantener otro acceso al servidor.
2. La interfaz muestra y copia solo la clave pública y una línea para `authorized_keys` limitada a túneles:
   `restrict,port-forwarding,command="/bin/false" ssh-ed25519 AAAA… dbms-nombre-AAAAMMDD`.
   Con esa línea la clave no abre terminal ni ejecuta órdenes; solo reenvía puertos.
3. «Instalar en servidor» usa **una vez** un salto con contraseña **y huella fijada**, igual que `ssh-copy-id`. La orden es idempotente y solo cita caracteres válidos de una clave OpenSSH. «Retirar del servidor» elimina toda línea con ese material de clave.

También pueden importarse claves OpenSSH o PEM propias desde el selector de archivos; se guardan igual de cifradas.

## Prueba de seguridad del 25 de septiembre de 2026

### Método

| Tipo | Herramienta o procedimiento | Resultado |
| --- | --- | --- |
| Estático | Android Lint `:app:lintDebug` sobre el código actual | 16 avisos de seguridad, todos `TrustAllX509TrustManager`/`CustomX509TrustManager` por diseño (S8) |
| Dependencias | API de OSV sobre `releaseRuntimeClasspath` y `pubspec.lock` | 10 avisos en 3 controladores (S1–S3), corregidos |
| Paquete | `aapt2 dump xmltree` del APK y `strings` sobre los DEX | Sin secretos incrustados; componentes exportados de terceros (S4, S5) |
| Revisión de código | TLS, SSH, SQL, registros, portapapeles, archivos | Hallazgos S6, S7, S10, S11 |
| Dinámico (teléfono) | Búsqueda de contraseñas marcadas en todos los archivos de la app tras guardarlas | 14 archivos revisados, 0 secretos en claro |
| Dinámico (teléfono) | Búsqueda de todas las contraseñas de prueba y de «PRIVATE KEY» en logcat completo | 0 coincidencias en 21.961 líneas |
| Dinámico (teléfono) | `content query` contra los proveedores desde `adb shell` | FileProvider propio rechazado; proveedor de Pushwoosh accesible pero vacío |
| Dinámico (teléfono) | Instalar clave, conectar, retirarla y volver a probar | Tras retirarla, el servidor rechaza la clave; `authorized_keys` sin restos |

Dispositivo: Redmi Note 9S, Android 12 (API 31). Las pruebas funcionales posteriores a los cambios pasaron en el mismo teléfono: 20 intentos de conexión, 19 consultas y 5 recorridos del formulario, incluido SSH con clave privada.

### Hallazgos

| ID | Severidad | Hallazgo | Estado |
| --- | --- | --- | --- |
| S1 | Alta | MariaDB Connector/J 3.5.6: contraseña en claro ante un MITM durante el saludo inicial (CVE-2026-55856, CVE-2026-55857), `allowLocalInfile=false` no se respeta en LOCAL INFILE iniciado por el servidor (CVE-2026-61700) y codificación de salida inadecuada (CVE-2026-55858) | **Corregido**: 3.5.10 |
| S2 | Alta | pgJDBC 42.7.7: iteraciones PBKDF2 de SCRAM sin límite, que permiten agotar la CPU (GHSA-98qh-xjc8-98pq), y degradación silenciosa del *channel binding* (GHSA-j92g-9f8w-j867) | **Corregido**: 42.7.13 |
| S3 | Media | BouncyCastle 1.79 (proveedor de JSch): CVE-2025-14813, CVE-2026-8763, CVE-2026-0636, CVE-2026-13506. La app no usa directamente las partes afectadas | **Corregido**: 1.86 |
| S4 | Media | `HmsMsgService` del SDK de Huawei está exportado sin permiso (proceso `:pushservice`) | **Corregido**: sin la configuración push completa (AppGallery, `appId` y token), el manifiesto fusionado deja `HmsMsgService` desactivado y sin exportar (`tools:replace` con `${pushConfigured}`); con ella conserva los valores de la biblioteca. Comprobado en el manifiesto fusionado, con y sin configuración simulada |
| S5 | Baja | `PushwooshSharedDataProvider` exportado sin permisos; la consulta desde otra app no devuelve datos | **Corregido** igual que S4 para `PushwooshSharedDataProvider` |
| S6 | Media | Un salto SSH **sin huella** acepta cualquier clave de servidor (`StrictHostKeyChecking=no`) | **Corregido**: confianza en el primer uso con confirmación. Sin huella, Android observa la clave del servidor y aborta antes de autenticarse (error `ssh_unknown_host_key`, en `TECNICA.md`). La app pide «Confirma la huella del servidor SSH», la guarda con `pinSshHostKey` y reintenta. Una huella distinta de la fijada falla sin ofrecer reemplazarla. Comprobado en el teléfono con un sshd real (`pruebas_datos.py iniciar --ssh`): la huella mostrada coincide con la de `ssh-keygen -lf` del servidor, la consulta llega por el túnel tras confirmarla y una huella alterada se rechaza |
| S7 | Media | MySQL con TLS desactivado usa `allowPublicKeyRetrieval=true`: un MITM podría obtener la contraseña con `caching_sha2_password` | Aceptado para compatibilidad con MySQL 8; usar TLS o SSH en redes no confiables |
| S8 | Baja | `prefer`/`require` y «Solo cifrado» (Redis, MongoDB, etcd) cifran sin verificar la identidad | Por diseño: elección explícita, aviso en la interfaz y `verify-full` por defecto |
| S9 | Baja | En Android 12+, `allowBackup=false` no excluye la transferencia entre dispositivos | **Corregido**: `dataExtractionRules` y `fullBackupContent` excluyen todo |
| S10 | Baja | Las capturas y la vista de recientes pueden mostrar resultados de consultas | **Corregido**: «Proteger pantalla» en Ajustes, desactivada por defecto, aplica `FLAG_SECURE` antes de dibujar. En el Redmi Note 9S, con la opción activa la ventana lleva `SECURE` en `dumpsys window` y `screencap` no obtiene imagen; desactivada, la captura es normal |
| S11 | Baja | La bóveda no vincula el nombre del registro al cifrado (sin AAD); con acceso de escritura a los datos de la app podrían intercambiarse registros | **Corregido**: cada registro se cifra con AAD igual a su nombre (prefijo de formato `v2:`); un registro movido a otro nombre no se descifra. Los registros anteriores se leen sin AAD y se reescriben con AAD en la primera lectura. Comprobado en el teléfono actualizando sobre datos de la v0.4.0: los 4 registros heredados pasaron a `v2:` al abrir la app y las conexiones siguieron disponibles |
| S12 | Info | R8 desactivado en release porque los controladores cargan clases por nombre | Documentado; requiere reglas `keep` antes de activarlo |
| S13 | Info | logcat registra host, puerto y modo de cada prueba de conexión | Aceptado: sin credenciales; útil para soporte |
| S14 | Media | `SELECT ... INTO` pasaba por lectura: en una conexión de solo lectura creaba tablas (PostgreSQL, SQL Server) o escribía archivos en el servidor (MySQL `INTO OUTFILE`). Encontrado el 29 de septiembre | **Corregido**: `INTO` cuenta como escritura; prueba en el teléfono con los cuatro motores. Límite conocido: el clasificador es léxico y no detecta funciones con efectos dentro de un SELECT (`nextval`, `pg_terminate_backend`). Pendiente: imponer también solo lectura en el servidor (`readOnlyMode=always` en pgJDBC, `SET SESSION TRANSACTION READ ONLY` en MySQL/MariaDB) |

Controles comprobados sin hallazgos:
- mutaciones de filas con `PreparedStatement` e identificadores validados contra los metadatos;
- acciones cerradas en Redis, MongoDB y etcd;
- modo de solo lectura y confirmación de producción impuestos en Android;
- sin WebView, `Runtime.exec` ni portapapeles con secretos (solo se copia la clave pública);
- exportaciones con nombre validado, límite de 4 MB y URI de lectura de un único archivo.

## Credenciales de prueba en el equipo de desarrollo

`scripts/secretos_pruebas.py` cifra los destinos de prueba con AES-256-GCM y una clave aleatoria única del equipo guardada en el llavero de la sesión. Los entrega a la app por `adb run-as`, sin `--dart-define`, para que no queden compilados en el APK ni en `build/`. Detalle en [ESTADO.md](ESTADO.md#pruebas-en-dispositivo). No se guardan credenciales reales en el repositorio.

**Conexiones precargadas.** `scripts/pruebas_datos.py` deja en la app de depuración las conexiones de sus bases desechables en Docker. Sus contraseñas son aleatorias y efímeras. El flujo:

1. El script escribe `files/conexiones_precargadas.json` con `run-as` y `umask 077`, sin pasar por el disco del equipo.
2. `DirectDebugSeed` lo importa en el primer listado de conexiones, solo si la app es depurable. El archivo se borra siempre al leerlo: también si no es válido o si la compilación no es depurable, y en ese caso ni siquiera se lee.
3. Las contraseñas se guardan con la bóveda normal. Los errores de formato no citan el contenido y el registro `DBMS-Precarga` solo indica cuántas conexiones se importaron.
4. Si la app no consume el archivo en 30 s, el script lo borra.

Una app de publicación no es depurable: `run-as` no puede escribir en su almacenamiento y el importador no actúa.

## Cómo repetir la prueba

```bash
cd android && ./gradlew :app:lintDebug          # informe en build/app/reports/lint-results-debug.html
./gradlew :app:dependencies --configuration releaseRuntimeClasspath   # consultar versiones en https://osv.dev
cd .. && scripts/secretos_pruebas.py ejecutar -d <id>   # incluye «seguridad: secretos cifrados en reposo»
adb logcat -d | grep -c "<contraseña de prueba>"        # debe ser 0
```
