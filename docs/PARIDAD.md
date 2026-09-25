# Paridad con Mobile DB Manager

Esta matriz es el contrato de migración. La capacidad original no demuestra que exista su pantalla Flutter. Completar una capacidad exige recorrido funcional y comprobación adecuada; importar clases no basta.

| Capacidad original | Objetivo Flutter | Estado |
| --- | --- | --- |
| Catálogo y CRUD; prueba de conexión | Lista, formulario y pruebas directas | Pantallas implementadas y pruebas Flutter aprobadas; conexión real pendiente |
| Favoritos y búsqueda | Organización del catálogo | Favoritos y búsqueda por nombre, servidor y motor implementados |
| Fijado, grupos y búsqueda avanzada | Organización avanzada del catálogo | Pendiente |
| Secretos con Keystore/AES-GCM | Almacén nativo y respuestas sin secretos | Almacén/puente adaptados y pruebas nativas aprobadas; dispositivo pendiente |
| PostgreSQL, MySQL/MariaDB y SQL Server | Consultas y metadatos JDBC | Editor y exploración de bases, esquemas, tablas y columnas implementados; integración real pendiente |
| Edición de filas transaccional con clave primaria | Revisión y confirmación de cambios | Puente disponible; pendiente de interfaz y validación |
| Diseño visual de tablas, índices y restricciones | Vista previa SQL y ejecución protegida | Pendiente |
| Diagnósticos y cancelación/terminación de sesiones | Vistas y acciones protegidas | Puente disponible; pendiente de interfaz y validación |
| Redis Standalone: claves, tipos y TTL | Exploración y acciones acotadas | UI de listado/detalle implementada; edición y TTL pendientes en UI |
| MongoDB: bases, colecciones y documentos | Exploración y CRUD | UI de exploración implementada; edición pendiente en UI |
| etcd v3: prefijos, detalle, put/delete | Exploración y edición acotada | UI de listado/detalle implementada; put/delete pendientes en UI |
| TLS, SSH y proxy HTTP CONNECT | Transportes y huellas | UI TLS implementada; SSH/proxy disponibles en motor y pendientes en UI |
| Saltos SSH, biblioteca de claves e importación | Administración sin exponer claves | Puente disponible; pendiente de interfaz y validación |
| SQL y cancelación | Editor, resultados paginados y confirmación de escritura | Implementado; integración real pendiente |
| Parámetros SQL y Explain | Herramientas del editor | Pendiente en UI |
| Formato SQL y autocompletado de metadatos | Herramientas del editor | Pendiente |
| Historial y SQL guardado | Persistencia y recuperación | UI y almacenamiento nativo cifrado implementados; dispositivo pendiente |
| Exportación y compartir resultados | Archivos y selector Android | Pendiente |
| Actualizaciones GitHub Releases | Evaluar cuando se autorice distribución | Pendiente; sin distribución de releases gestionada |
| Interfaz española móvil/tableta | Reescritura Flutter | Navegación inferior/lateral implementada; 14 pruebas Flutter aprobadas; dispositivo físico pendiente |
| Pushwoosh/HMS sin GMS | Capacidad nueva opcional | Integrado; árbol y manifiesto auditados; recepción real pendiente |

## Evidencia

Separar análisis estático, pruebas con dobles, compilación Android e integración real. Para conexiones reales anotar tipo y versión del servidor, transporte, dispositivo, operación y resultado sin credenciales. Las escrituras se prueban sobre datos desechables.

En esta sesión se compiló el APK y aprobaron 32 pruebas JUnit (puente, compatibilidad y seguridad), 14 pruebas Flutter con `FakeGateway` y el análisis estático Flutter. Se auditó el árbol Android resuelto, el manifiesto fusionado y todos los archivos DEX del APK sin Firebase/GMS. Estas comprobaciones no ejecutan operaciones contra bases de datos reales ni acreditan recepción push.

La compatibilidad Google/Huawei significa que la gestión de bases de datos no requiere Google Play Services. Las notificaciones dependen del transporte configurado: documentar disponibilidad por dispositivo, no inferirla de una compilación satisfactoria.
