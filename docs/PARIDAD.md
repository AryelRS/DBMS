# Paridad con Mobile DB Manager

Esta matriz es el contrato de migración. La capacidad original no demuestra que exista su pantalla Flutter. Completar una capacidad exige recorrido funcional y comprobación adecuada; importar clases no basta.

| Capacidad original | Objetivo Flutter | Estado |
| --- | --- | --- |
| Catálogo y CRUD; prueba de conexión | Lista, formulario y pruebas directas | Prueba por fases (DNS, túnel, TCP, TLS, autenticación, base) comprobada en Redmi Note 9S; alta, prueba y guardado por el formulario real con PostgreSQL y MariaDB |
| Favoritos y búsqueda | Organización del catálogo | Favoritos y búsqueda por nombre, servidor y motor implementados |
| Fijado, grupos y búsqueda avanzada | Organización avanzada del catálogo | Pendiente |
| Secretos con Keystore/AES-GCM | Almacén nativo y respuestas sin secretos | Almacén/puente adaptados y pruebas nativas aprobadas; dispositivo pendiente |
| PostgreSQL, MySQL/MariaDB y SQL Server | Consultas y metadatos JDBC | Consultas de lectura comprobadas en el teléfono con PostgreSQL 16.2/16.15, MariaDB 10.6/11.4 y MySQL 8.0.32; metadatos (tablas, vistas, columnas, índices, FK) comprobados con PostgreSQL 16.15, MySQL 8.4.11 y MariaDB 11.4 tras adaptar pgJDBC a Android; esquema de sesión (`search_path`) en PostgreSQL; SQL Server pendiente de integración real |
| Edición de filas transaccional con clave primaria | Revisión y confirmación de cambios | Página de tabla con filtros parametrizados, orden, estructura, edición por celda o fila fusionada por fila y revisión SQL; transacciones (simple, compuesta, reversión íntegra) comprobadas en el teléfono con PostgreSQL 16, MySQL 8.4 y MariaDB 11.4, y recorrido de la interfaz con PostgreSQL |
| Diseño visual de tablas, índices y restricciones | Vista previa SQL y ejecución protegida | «Nueva tabla» (columnas, índices, FK, opciones, vista previa) y pestaña «Estructura» (añadir/renombrar/eliminar columna, índice, FK y tabla) comprobadas en el teléfono con PostgreSQL 16.15 y MySQL 8.4.11: DDL real de cada operación verificado con metadatos y recorrido de «Nueva tabla» en ambos motores; SQL Server sin diseñador hasta validarlo |
| Diagnósticos y cancelación/terminación de sesiones | Vistas y acciones protegidas | Interfaz de sesiones y bloqueos con pruebas Flutter (`cd281be`); validación real pendiente |
| Redis Standalone: claves, tipos y TTL | Exploración y acciones acotadas | UI de listado/detalle implementada; edición y TTL pendientes en UI |
| MongoDB: bases, colecciones y documentos | Exploración y CRUD | UI de exploración implementada; edición pendiente en UI |
| etcd v3: prefijos, detalle, put/delete | Exploración y edición acotada | UI de listado/detalle implementada; put/delete pendientes en UI |
| TLS, SSH y proxy HTTP CONNECT | Transportes y huellas | PostgreSQL: `disable`, `prefer`, `require`, `verify-ca`, `verify-full`; MySQL/MariaDB: los mismos salvo `prefer`; CA PEM opcional. SSH con contraseña y huella, y proxy con autenticación, comprobados en el teléfono contra laboratorio LAN y un salto SSH remoto real; selector Directa/Túnel SSH/Proxy HTTP recorrido en el formulario. SSH con clave privada generada comprobado en el teléfono |
| Saltos SSH, biblioteca de claves e importación | Administración sin exponer claves | Salto con contraseña y salto con clave Ed25519 generada en el teléfono, instalada en el servidor (solo túnel) y retirada después, recorridos desde el formulario; «Probar túnel» (solo SSH y reenvío TCP, sin la base) comprobado en el teléfono con el salto real; importación de archivos pendiente de prueba real |
| SQL y cancelación | Editor, resultados paginados y confirmación de escritura | Scripts de varias sentencias (divisor por motor, transacción, parada en error, cancelación, resultados por sentencia) comprobados en el teléfono con PostgreSQL 16, MySQL 8.4 y MariaDB 11.4, también desde la interfaz; paginación de la consola pendiente de prueba real |
| Parámetros SQL y Explain | Herramientas del editor | Parámetros posicionales en editor y motor con pruebas Flutter y JUnit (`ab3dabe`); validación real pendiente |
| Formato SQL y autocompletado de metadatos | Herramientas del editor | Formateador por motor que conserva cadenas y comentarios, con pruebas Flutter; abrir/guardar `.sql` implementado (selector real pendiente de prueba); autocompletado de palabras clave, tablas y columnas (también por alias) comprobado en el teléfono con PostgreSQL 16.15 (vertical) y MySQL 8.4.11 (horizontal con teclado) |
| Historial y SQL guardado | Persistencia y recuperación | UI y almacenamiento nativo cifrado implementados; dispositivo pendiente |
| Exportación y compartir resultados | Archivos y selector Android | CSV/JSON de la página visible con FileProvider y pruebas Flutter (`ab3dabe`). Exportación completa en streaming a CSV, JSON y XLSX desde la consola y desde la tabla (con filtros y orden): archivos, límite, descarte y rechazo de escrituras comprobados en el teléfono con PostgreSQL 16.15 y MySQL 8.4.11 (2.503 filas); guardado y compartir con el selector real pendientes de prueba manual |
| Actualizaciones GitHub Releases | Evaluar cuando se autorice distribución | Pendiente; sin distribución de releases gestionada |
| Interfaz española móvil/tableta | Rediseño Flutter con shadcn | Oscuro principal, shells compact/medium/expanded a 600/840 dp, árbol persistente/temporal, editor y resultados adaptativos, fila móvil, selector y paleta. Suite de 292 pruebas Flutter aprobada; seis viewports, teclado, texto doble, tablas extensas y navegación con cambios pendientes. Recorrido UI físico aprobado en Redmi Note 9S (Android 12) con datos simulados; tablets/periféricos físicos y rendimiento pendientes |
| Pushwoosh/HMS sin GMS | Capacidad nueva opcional | Integrado; árbol y manifiesto auditados; recepción real pendiente |

## Evidencia

Separar análisis estático, pruebas con dobles, compilación Android e integración real. Las conexiones reales del 25 de septiembre se ejecutaron con `integration_test/conexion_real_test.dart` en un Redmi Note 9S (Android 12); resultados en `ESTADO.md`. Para conexiones reales anotar tipo y versión del servidor, transporte, dispositivo, operación y resultado sin credenciales. Las escrituras se prueban sobre datos desechables.

En esta sesión se compiló el APK y aprobaron 32 pruebas JUnit (puente, compatibilidad y seguridad), 14 pruebas Flutter con `FakeGateway` y el análisis estático Flutter. Se auditó el árbol Android resuelto, el manifiesto fusionado y todos los archivos DEX del APK sin Firebase/GMS. Estas comprobaciones no ejecutan operaciones contra bases de datos reales ni acreditan recepción push.

La compatibilidad Google/Huawei significa que la gestión de bases de datos no requiere Google Play Services. Las notificaciones dependen del transporte configurado: documentar disponibilidad por dispositivo, no inferirla de una compilación satisfactoria.
