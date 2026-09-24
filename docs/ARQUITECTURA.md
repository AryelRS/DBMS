# Arquitectura

## Capas y plataforma

La interfaz se reescribe en Flutter. El motor Java Android reutiliza controladores del proyecto base para conectar directamente con PostgreSQL, MySQL/MariaDB, SQL Server, Redis, MongoDB y etcd. Un canal de plataforma traduce solicitudes y respuestas entre Dart y Android. El catálogo y los secretos permanecen en almacenamiento nativo; Flutter recibe los datos de presentación, nunca secretos persistidos.

Android es la plataforma inicial. Reutilizar este motor no proporciona automáticamente conectividad en iOS, web o escritorio. No existe un servidor propio que intermedie las conexiones.

| Responsabilidad | Ubicación |
| --- | --- |
| Interfaz, navegación y modelos Flutter | `lib/` |
| Puente y entrada Android | `android/app/src/main/` |
| Motor, clientes, transporte y almacenes | Clases Java Android `Direct*` y `SecureVaultStore` |
| Pruebas Flutter | `test/` |
| Dependencias y compilación | `pubspec.yaml`, `android/` |
| Continuidad y decisiones | `docs/` |
| Procedimientos de agentes | `AGENTS.md`, `.agents/skills/` |

## Motor y seguridad

Separar creación de conexiones JDBC, metadatos, consultas, transacciones y diagnósticos. Redis, MongoDB y etcd mantienen clientes y acciones propios. La red se ejecuta fuera del hilo de interfaz; cancelación, cierre y liberación de túneles pertenecen al ciclo de vida nativo.

Los almacenes usan Keystore/AES-GCM para contraseñas, claves y cadenas sensibles. Android verifica permisos de escritura y producción. Las mutaciones de filas utilizan metadatos actuales, parámetros y transacciones con reversión íntegra. La UI presenta confirmaciones, pero el motor conserva la autoridad para rechazar solicitudes inseguras.

Preservar TLS y huellas SSH. MongoDB incluye en su URI el enrutamiento y no se combina con los túneles SSH/HTTP del original. Redis Cluster y Sentinel no forman parte de la paridad original. etcd necesita JSON Gateway v3.

## Presentación adaptable

Decidir navegación y composición por el espacio disponible, sin depender del modelo del dispositivo. En pantallas amplias se pueden mostrar listas y detalles simultáneamente. Contener el desplazamiento tabular en resultados y mantener acciones esenciales accesibles con teclado abierto.

## Notificaciones y dependencias

El proveedor push está aislado del motor. La aplicación debe funcionar sin credenciales, permisos push ni HMS. Ver `NOTIFICACIONES.md` para configuración y límites. Verificar dependencias resueltas, incluidas transitivas: quitar llamadas directas a Firebase no acredita ausencia de GMS.

## Procedencia

Se importan partes del motor Mobile DB Manager bajo Apache 2.0; atribución en `NOTICE` y licencia en `LICENSE`. Sus controladores contienen adaptaciones para APIs Java ausentes en Android; al actualizar dependencias se deben reevaluar esos ajustes y compilar en Android.
