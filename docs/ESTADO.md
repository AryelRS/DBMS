# Estado y continuidad

Última actualización: **24 de septiembre de 2026**.

## Objetivo y decisiones

Crear una versión Flutter de Mobile DB Manager, con conexión directa Android, interfaz y documentación españolas, adaptación móvil/tableta y sin Google Play Services. Repositorio local: `/home/aryel-rs/Documentos/Proyectos Personales/DBMS`. Original de consulta: `/home/aryel-rs/Documentos/Github/mobile-db-manager-main`. El original es una copia sin historial Git verificable; no modificarlo.

Se reutiliza el motor Android mediante un puente Flutter, conservando almacenamiento cifrado y controles de escritura. Pushwoosh/HMS es la opción de notificaciones, condicionada a configuración del proveedor y transporte compatible. No introducir un servidor intermediario para bases de datos.

## Fases

| Fase | Criterio de cierre | Estado |
| --- | --- | --- |
| 0. Base y continuidad | Repositorio, procedencia, arquitectura, roles, skills y plan versionados | En curso |
| 1. Motor Android | Puente, motor, cifrado y seguridad integrados; APK compilado | En curso |
| 2. Interfaz Flutter | Catálogo, formulario, consultas y exploración en móvil/tableta | En curso |
| 3. Notificaciones | Pushwoosh/HMS opcional; verificar ausencia GMS/FCM | En curso |
| 4. Paridad | Completar matriz, edición transaccional, SSH, diagnósticos y exportaciones | Pendiente |
| 5. Validación y distribución | Integraciones reales, dispositivos Google/Huawei, accesibilidad y firma | Pendiente |

## Registro de esta sesión

- Revisados README, AGENTS y mapa de código del proyecto original.
- Creado proyecto Flutter Android y Git local: commit inicial `566f680`.
- Trabajo repartido entre motor, interfaz y documentación; el coordinador integra notificaciones y compilación.
- Escritos documentos españoles, atribución y skills. Apache 2.0 se conserva sin traducción sustitutiva.

## Comprobaciones

Entorno de referencia: Flutter 3.44.8, Dart 3.12.2, Java 17, SDK Android 36 y mínimo API 26. `flutter doctor` comprobado por el coordinador. No hay dispositivo Android ni emulador instalado en esta sesión.

Pendiente consolidar evidencia de análisis, pruebas y compilación tras integrar los cambios. «En curso» no significa validado.

## Pendientes priorizados

1. Integrar motor, puente, interfaz y notificaciones; ejecutar análisis, pruebas y compilación Android.
2. Revisar cada capacidad de `PARIDAD.md` con bases de datos desechables; registrar versión del servidor y dispositivo.
3. Validar solo lectura, protección de producción, transacciones y cancelación con conexiones reales.
4. Completar administración avanzada y traducir mensajes heredados visibles al usuario.
5. Configurar Pushwoosh/HMS fuera de Git y probar recepción con app activa, en segundo plano y cerrada.
6. Probar móvil/tableta físicos, teclado, orientación, texto ampliado y retorno.
7. Preparar firma y distribución cuando el usuario lo solicite; no publicar ni crear remoto todavía.

## Cómo retomar

1. Leer `AGENTS.md`, este documento y `PARIDAD.md`; revisar `git status --short` y `git log -8 --oneline`.
2. Consultar arquitectura y skill correspondiente. Elegir una capacidad pendiente verificable y asignar archivos sin solapamiento.
3. Ejecutar comprobaciones para reproducir el estado; registrar versiones o bloqueos relevantes.
4. Implementar, probar y actualizar resultados y siguiente acción. Mantener commits por unidad funcional.

## Bitácora de entregas

Los commits locales conservan el detalle de cambios. Al cerrar la sesión registrar aquí su secuencia y verificaciones; no inventar identificadores antes de crearlos.
