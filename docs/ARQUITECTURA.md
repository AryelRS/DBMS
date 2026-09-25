# Arquitectura

## Capas y plataforma

La interfaz se reescribe en Flutter. El motor Java Android reutiliza controladores del proyecto base para conectar directamente con PostgreSQL, MySQL/MariaDB, SQL Server, Redis, MongoDB y etcd. Un canal de plataforma traduce solicitudes y respuestas entre Dart y Android. El catálogo y los secretos permanecen en almacenamiento nativo; Flutter recibe los datos de presentación, nunca secretos persistidos.

Android es la plataforma inicial. Reutilizar este motor no proporciona automáticamente conectividad en iOS, web o escritorio. No existe un servidor propio que intermedie las conexiones.

| Responsabilidad | Ubicación |
| --- | --- |
| Navegación adaptable y localización española | `lib/app.dart` |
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

Preservar TLS y huellas SSH. MongoDB incluye en su URI el enrutamiento y no se combina con los túneles SSH/HTTP del original. Redis Cluster y Sentinel no forman parte de la paridad original. etcd necesita JSON Gateway v3.

Para PostgreSQL, el contrato compartido `sslMode: required` se traduce al valor `sslmode=require` que reconoce pgJDBC. Los modos `verify-ca` y `verify-full` usan `org.postgresql.ssl.DefaultJavaSSLFactory` para el almacén de confianza de la plataforma, evitando depender de un archivo de escritorio `~/.postgresql/root.crt`. `require` cifra sin validar el certificado; `verify-full` añade verificación de identidad del servidor. Esta distinción está cubierta por una prueba que consulta el `SslMode` del controlador real y sigue la [documentación oficial de pgJDBC](https://jdbc.postgresql.org/documentation/ssl/). La conexión TLS efectiva todavía debe probarse en Android con un servidor.

## Presentación adaptable

Decidir navegación y composición por el espacio disponible, sin depender del modelo del dispositivo. En pantallas amplias se pueden mostrar listas y detalles simultáneamente. Contener el desplazamiento tabular en resultados y mantener acciones esenciales accesibles con teclado abierto.

## Notificaciones y dependencias

El proveedor push está aislado del motor. La aplicación debe funcionar sin credenciales, permisos push ni HMS. Ver `NOTIFICACIONES.md` para configuración y límites. Verificar dependencias resueltas, incluidas transitivas: quitar llamadas directas a Firebase no acredita ausencia de GMS.

## Procedencia

Se importan partes del motor Mobile DB Manager bajo Apache 2.0; atribución en `NOTICE` y licencia en `LICENSE`. Sus controladores contienen adaptaciones para APIs Java ausentes en Android; al actualizar dependencias se deben reevaluar esos ajustes y compilar en Android.
