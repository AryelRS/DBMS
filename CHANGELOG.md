# Registro de cambios

Versiones de DBMS según [versionado semántico](https://semver.org/lang/es/). Se genera con `scripts/version.py crear` a partir de los commits; el número entre paréntesis es el `versionCode` de Android.

## [0.5.1] - 2026-09-29 (7)

### Mantenimiento

- añadir script de compilación Android (`c06e6fc`)

## [0.5.0] - 2026-09-29 (6)

### Novedades

- opción «Proteger pantalla» en Ajustes (S10) (`724979b`)

### Correcciones

- cancelar y terminar sesiones en PostgreSQL y explicar permisos (`c1d5d89`)
- paginar la consola más allá de 500 filas (`d7cd7b5`)
- validar conexiones ociosas del grupo antes de prestarlas (`047e55d`)
- validar el grupo con el validador de cada motor (`71c977b`)
- no recortar escrituras en SQL Server y tratar SELECT INTO como escritura (`774926a`)
- explicar en español los errores de restricciones y permisos de SQL Server (`755f797`)
- no exportar componentes push sin configuración (S4, S5) (`4700876`)
- vincular cada registro de la bóveda a su nombre con AAD (S11) (`31cb1c4`)
- confirmar la huella SSH en el primer uso (S6) (`8415caf`)
- imponer también en el servidor la solo lectura (S14) (`1ba859d`)

### Documentación

- registrar diagnósticos, paginación, SQL Server y seguridad comprobados (`5ae625f`)

### Pruebas

- diagnósticos y paginación reales con usuarios con y sin permisos (`6df8b97`)
- SQL Server 2022 real en las pruebas del teléfono (`cb70460`)
- salto SSH real y protección de pantalla en el teléfono (`4d73bf4`)
- comprobar la solo lectura del servidor y la precarga de SQL Server (`3a92795`)

## [0.4.0] - 2026-09-29 (5)

### Novedades

- modificar columnas y claves foráneas compuestas en el diseñador (`dfe9af1`)

### Correcciones

- consola usable en teléfono horizontal con teclado (`8aafb0e`)

### Documentación

- registrar modificación de columnas, claves compuestas y consola horizontal (`ad944f2`)

### Pruebas

- adaptar las pruebas reales al rediseño y probar modificar columnas (`05816e2`)

## [0.3.0] - 2026-09-28 (4)

### Novedades

- añadir tema oscuro y componentes compartidos con shadcn (`ca21ccb`)
- adaptar tablas y edición de filas a interacción táctil (`de33b65`)
- integrar espacio de trabajo adaptable con explorador y paleta (`e4ac3b6`)

### Documentación

- registrar diseño adaptativo y validación de interfaz Android (`85e3600`)

## [0.2.1] - 2026-09-28 (3)

### Correcciones

- exigir las columnas obligatorias al insertar y explicar restricciones (`6771cd6`)

### Documentación

- registrar la corrección de inserción con columnas obligatorias (`8fc190c`)

## [0.2.0] - 2026-09-28 (2)

### Novedades

- portar motor Android y proteger operaciones y secretos (`4714389`)
- integrar Android y notificaciones Pushwoosh HMS sin GMS (`ef196cd`)
- añadir interfaz Flutter adaptable y consultas protegidas (`462de7a`)
- añadir configuración de actualización de construcción para Java (`56dbc28`)
- añadir parámetros SQL y exportación de resultados (`ab3dabe`)
- añadir edición de filas, diagnósticos y acciones NoSQL (`cd281be`)
- administrar saltos SSH y proxy desde la interfaz (`48f0ba1`)
- elegir el método de conexión en el formulario (`c4c4cc1`)
- mantener ofuscadas las contraseñas sin permitir copiarlas (`888ff3e`)
- generar claves SSH en el dispositivo e instalarlas en el servidor (`8b78ada`)
- probar solo el túnel SSH desde el salto y la conexión (`093a6c9`)
- ejecutar scripts SQL y aplicar el esquema en el motor (`ae0ec8a`)
- completar el saludo del protocolo en la prueba del túnel SSH (`02017b3`)
- ejecutar scripts SQL desde la consola (`73b6c2e`)
- ver estructura de tablas y editar filas con filtros y orden (`228bade`)
- exportar resultados completos en CSV, JSON y Excel (`38f4869`)
- autocompletado SQL y exportación completa desde la consola (`cac1855`)
- diseñador visual de tablas y edición de estructura (`5b8a5e5`)
- dejar precargadas las conexiones de prueba en la app de depuración (`43dfbde`)
- versionado con script y versión instalada visible en Ajustes (`023f076`)

### Correcciones

- adaptar los modos TLS al controlador PostgreSQL (`d06e37c`)
- permitir conexiones directas con TLS opcional y diagnóstico por fases (`5d45bef`)
- actualizar controladores vulnerables y excluir copias de datos (`060496f`)
- indicar el tramo cifrado por SSH cuando TLS está desactivado (`08cc8ef`)
- adaptar los metadatos de pgJDBC al java.sql de Android (`03c7f94`)
- riel de navegación desplazable en horizontal con teclado (`e5bc1a7`)

### Documentación

- definir fases de migración, agentes y skills en español (`8465cc0`)
- cerrar etapa inicial con validaciones y pendientes de paridad (`2742e7a`)
- registrar causa raíz y pruebas de conexión en dispositivo (`3451fa0`)
- registrar la segunda ronda de pruebas en dispositivo (`fdfc60f`)
- añadir documentación técnica, de seguridad y portada del repositorio (`0136cb7`)
- registrar la prueba del túnel SSH en el teléfono (`44f339a`)
- registrar saludo del túnel y tramo cifrado por SSH (`e3f4252`)
- registrar scripts, tablas y edición de filas probados en el teléfono (`334debb`)
- registrar autocompletado, diseñador y exportación completa probados (`0f68c2b`)
- registrar conexiones precargadas y reglas de versionado (`0e07719`)

### Pruebas

- añadir pruebas de conexión real en dispositivo Android (`11e5c2b`)
- cifrar los destinos de prueba y recorrer el túnel SSH (`c21763a`)
- probar SSH con clave privada y secretos en reposo en el teléfono (`b814355`)
- probar la manipulación de datos en el teléfono con bases desechables (`431f5bb`)
- probar los datos en el teléfono con MySQL 8.4 además de PostgreSQL (`605f34f`)
- comprobar la exportación completa en el teléfono (`e2351dd`)
- probar autocompletado, diseñador y exportación de tablas en el teléfono (`3b7a3cd`)
- comprobar en el teléfono que las conexiones precargadas consultan (`67843bd`)

### Mantenimiento

- inicializar proyecto Flutter Android en español (`566f680`)
- automatizar verificaciones y normalizar archivos de desarrollo (`8526edb`)
