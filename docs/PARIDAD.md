# Paridad con Mobile DB Manager

Esta matriz es el contrato de migración. La capacidad original no demuestra que exista su pantalla Flutter. Completar una capacidad exige recorrido funcional y comprobación adecuada; importar clases no basta.

| Capacidad original | Objetivo Flutter | Estado |
| --- | --- | --- |
| Catálogo y CRUD; prueba de conexión | Lista, formulario y pruebas directas | En implementación |
| Favoritos, fijado, grupos y búsqueda avanzada | Organización del catálogo | Pendiente de verificación |
| Secretos con Keystore/AES-GCM | Almacén nativo y respuestas sin secretos | Motor en adaptación |
| PostgreSQL, MySQL/MariaDB y SQL Server | Consultas y metadatos JDBC | Motor y UI en adaptación |
| Edición de filas transaccional con clave primaria | Revisión y confirmación de cambios | Pendiente de interfaz y validación |
| Diseño visual de tablas, índices y restricciones | Vista previa SQL y ejecución protegida | Pendiente |
| Diagnósticos y cancelación/terminación de sesiones | Vistas y acciones protegidas | Pendiente de interfaz y validación |
| Redis Standalone: claves, tipos y TTL | Exploración y acciones acotadas | Pendiente de verificación |
| MongoDB: bases, colecciones y documentos | Exploración y CRUD | Pendiente de verificación |
| etcd v3: prefijos, detalle, put/delete | Exploración y edición acotada | Pendiente de verificación |
| TLS, SSH y proxy HTTP CONNECT | Transportes y huellas | Motor en adaptación; UI pendiente |
| Saltos SSH, biblioteca de claves e importación | Administración sin exponer claves | Pendiente de interfaz y validación |
| SQL, parámetros, cancelación y Explain | Editor y resultados adaptables | Implementación parcial |
| Formato SQL y autocompletado de metadatos | Herramientas del editor | Pendiente |
| Historial y SQL guardado | Persistencia y recuperación | Pendiente |
| Exportación y compartir resultados | Archivos y selector Android | Pendiente |
| Actualizaciones GitHub Releases | Evaluar cuando se autorice distribución | Pendiente; repositorio local |
| Interfaz española móvil/tableta | Reescritura Flutter | En implementación |
| Pushwoosh/HMS sin GMS | Capacidad nueva opcional | En implementación; prueba real pendiente |

## Evidencia

Separar análisis estático, pruebas con dobles, compilación Android e integración real. Para conexiones reales anotar tipo y versión del servidor, transporte, dispositivo, operación y resultado sin credenciales. Las escrituras se prueban sobre datos desechables.

La compatibilidad Google/Huawei significa que la gestión de bases de datos no requiere Google Play Services. Las notificaciones dependen del transporte configurado: documentar disponibilidad por dispositivo, no inferirla de una compilación satisfactoria.
