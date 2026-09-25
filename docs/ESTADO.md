# Estado y continuidad

Última actualización: **25 de septiembre de 2026**.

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
| 4. Paridad | Completar matriz, edición transaccional, SSH, diagnósticos y exportaciones | Pendiente |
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
| Servidores y dispositivos reales | No ejecutado: sin dispositivo/emulador ni integración configurada |

`scripts/verificar.sh` reúne dependencias, formato, análisis, pruebas Flutter, APK, JUnit y auditoría sin Google. El 25 de septiembre se ejecutó el script completo sobre la entrega integrada y terminó con código 0. La firma Android Debug solo corresponde al APK de desarrollo y no es una firma de distribución.

Las pruebas Flutter cubren catálogo y teclado a 390×844, navegación lateral y SQL a 1280×800/1000, respuestas asíncronas y paginación a 1100×1100, texto ampliado al doble a 320×800, teclado de 300 píxeles lógicos, ajustes en horizontal a 800×360 y una tabla con 30 columnas y valores nulos a 360×800. También verifican campos obligatorios, TLS/solo lectura predeterminados, confirmación exacta de producción, ausencia de contraseña en solicitudes SQL, historial de la consulta ejecutada y descarte de respuestas tardías. El límite de exploración etcd se informa cuando hay más de 200 resultados.

## Incidencias de compilación resueltas y avisos

- El plugin Huawei AGCP arrastraba una dependencia antigua de Android Gradle Plugin 4. Se excluyó esa dependencia de compilación para conservar la versión AGP del proyecto.
- Flutter emite avisos de deprecación relacionados con AGP 9. Se registran para una actualización posterior; no justifican cambiar el SDK durante esta migración.
- Las credenciales Pushwoosh/HMS no están configuradas; es un estado previsto. La app conserva gestión de bases de datos y muestra las notificaciones pendientes.
- Corregida la traducción PostgreSQL de `sslMode: required` a `sslmode=require` y seleccionada la fábrica SSL de la plataforma para modos con validación. La prueba con `SslMode` del controlador real y las 32 pruebas nativas aprobaron; APK final regenerado con el cierre de interfaz.

## Pendientes priorizados

1. Próxima entrega de interfaz: administrar saltos SSH y claves, importar archivos mediante el selector nativo y seleccionar el salto desde el formulario. Reutilizar los métodos del puente existentes, sin devolver claves a Flutter; añadir pruebas de selección y conservación de credenciales. La integración inicial está terminada; no repetir su creación.
2. Revisar cada capacidad de `PARIDAD.md` con bases de datos desechables; registrar versión del servidor y dispositivo.
3. Validar solo lectura, protección de producción, transacciones y cancelación con conexiones reales.
4. Completar administración avanzada y traducir mensajes heredados visibles al usuario.
5. Configurar Pushwoosh/HMS fuera de Git y probar recepción con app activa, en segundo plano y cerrada.
6. Probar móvil/tableta físicos, teclado, orientación, texto ampliado y retorno.
7. Preparar firma y distribución cuando el usuario lo solicite; no ejecutar `git push` ni publicar releases sin petición explícita.

## Cómo retomar

1. Leer `AGENTS.md`, este documento y `PARIDAD.md`; revisar `git status --short` y `git log -8 --oneline`.
2. Consultar arquitectura y skill correspondiente. Elegir una capacidad pendiente verificable y asignar archivos sin solapamiento.
3. Ejecutar comprobaciones para reproducir el estado; registrar versiones o bloqueos relevantes.
4. Implementar, probar y actualizar resultados y siguiente acción. Mantener commits por unidad funcional.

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

## Artefacto comprobado al cierre

APK de depuración: `build/app/outputs/flutter-apk/app-debug.apk` (ignorado por Git).
SHA-256 de la compilación verificada el 25 de septiembre:
`b2483e942a97a53137eb7d1d8fafaa8b91db3c43ed7b4d4bca533bcdda5ed56c`.
La firma fue verificada con `apksigner`; el APK no se ha instalado en un dispositivo.

El commit de cierre documenta estos resultados; consultar `git log -1` para su identificador, evitando una referencia circular al propio commit.
