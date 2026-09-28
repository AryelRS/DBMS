# Instrucciones para agentes de DBMS

## Retomar y colaborar

Lee primero `docs/ESTADO.md`, después `docs/ARQUITECTURA.md` y `docs/PARIDAD.md`. El código y las pruebas prevalecen sobre una casilla desactualizada. Conserva cambios ajenos y revisa `git status --short` antes de editar.

El usuario ha solicitado trabajo con agentes. Delega tareas delimitadas cuando puedan avanzar en paralelo, asignando archivos distintos. Usa los roles de `docs/AGENTES.md`; el coordinador integra y realiza los commits. Las skills locales están en `.agents/skills/`.

## Decisiones del proyecto

- Flutter para interfaz; Android nativo para conexión directa y secretos. No añadir servidor intermediario propio ni sistema de cuentas.
- Mantener compatibilidad sin Google Play Services: no introducir Firebase, FCM ni dependencias GMS transitivas. Pushwoosh/HMS es opcional y no debe impedir gestionar bases de datos cuando esté desactivado.
- Interfaz y documentación en español. Conservar nombres de APIs y avisos legales originales cuando corresponda. Los mensajes nuevos deben estar en español.
- Móvil y tableta son requisitos: verificar anchuras compactas y amplias, teclado visible y tablas extensas.
- Mantener el puente pequeño; separar motor, almacenamiento, transporte y pantallas.

## Invariantes del motor

Las contraseñas, cadenas de conexión sensibles, claves y frases de paso se cifran con Android Keystore y AES-GCM. No devolver secretos almacenados a Flutter ni escribirlos en registros. Una entrada introducida por el usuario debe abandonar el estado de la interfaz cuando deje de ser necesaria.

La protección de solo lectura se impone en Android, además de la UI. Las escrituras en producción requieren confirmación explícita del nombre completo de la conexión. Mantener transacciones, validación de metadatos y consultas parametrizadas para mutaciones de filas. Redis utiliza acciones acotadas y etcd rutas controladas. Preservar validación TLS y huellas SSH.

## Entrega y verificación

Realiza commits locales pequeños y coherentes, con mensajes en español, por ejemplo `feat: añadir catálogo de conexiones`. No crear remoto ni publicar sin solicitud. No mezclar refactorizaciones ajenas con una función.

Los mensajes siguen el formato convencional (`feat`, `fix`, `docs`, `test`, `refactor`, `chore`; `!` si rompe compatibilidad): `scripts/version.py` calcula la versión a partir de ellos. La versión solo se cambia con `scripts/version.py crear`, nunca editando `pubspec.yaml` a mano. Al cerrar una entrega verificada, crea la versión: actualiza `CHANGELOG.md` y deja la etiqueta local `vX.Y.Z`.

Ejecuta `flutter analyze` y las pruebas relevantes. Cambios del puente, dependencias o configuración Android requieren además compilar un APK y ejecutar las pruebas nativas disponibles. Documenta bloqueos de entorno con el error concreto; no registrarlos como pruebas aprobadas.

Actualiza `docs/ESTADO.md` con cambios, comprobaciones reales, pendientes y siguiente acción reproducible. Actualiza `docs/PARIDAD.md` cuando una capacidad esté accesible y comprobada. Una clase importada o una prueba simulada no demuestra conexión real ni compatibilidad física Google/Huawei.
