<div align="center">

# DBMS

### Bases de datos, directamente desde Android.

Administrador móvil en español para consultar y gestionar bases de datos desde un teléfono o tableta. Las conexiones salen del dispositivo: **sin servidor intermediario y sin dependencia de Google Play Services**.

[![Android 8.0+](https://img.shields.io/badge/Android-8.0%2B-3DDC84?logo=android&logoColor=white)](https://developer.android.com/about/versions/oreo)
[![Flutter 3.44.8](https://img.shields.io/badge/Flutter-3.44.8-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Licencia Apache 2.0](https://img.shields.io/badge/licencia-Apache--2.0-blue.svg)](LICENSE)
[![Interfaz en español](https://img.shields.io/badge/interfaz-español-orange)](#funciones)

[Funciones](#funciones) · [Seguridad](#seguridad) · [Compilar](#compilar-y-ejecutar) · [Documentación](#documentación) · [Estado y límites](#estado-y-límites)

</div>

---

## En pocas palabras

| | |
| --- | --- |
| **Motores** | PostgreSQL · MySQL · MariaDB · SQL Server · Redis · MongoDB · etcd |
| **Conexión** | Directa · túnel SSH · proxy HTTP CONNECT |
| **Plataforma** | Android 8.0 (API 26) o posterior; diseños compactos y amplios |
| **Tecnología** | Flutter para la interfaz; motor y secretos protegidos en Android |
| **Idioma** | Interfaz y documentación en español |

DBMS es una migración de [Mobile DB Manager](https://github.com/CoolBanHub/mobile-db-manager), distribuida bajo Apache 2.0. Consulta [NOTICE](NOTICE) para conocer la procedencia y las modificaciones.

## Funciones

### Conexiones y transporte

- Catálogo con búsqueda, favoritos y formularios por motor.
- Conexión directa por TCP, mediante túnel SSH o proxy HTTP CONNECT con autenticación.
- TLS configurable por motor. PostgreSQL ofrece `disable`, `prefer`, `require`, `verify-ca` y `verify-full`; MySQL/MariaDB ofrece los mismos modos salvo `prefer`. Se puede configurar una CA en formato PEM.
- Prueba de conexión por etapas para localizar problemas de DNS, transporte, TLS, autenticación o selección de base de datos.
- Conexiones en modo de solo lectura y confirmación explícita antes de escribir en producción, validadas también por Android.

### Consultas y exploración

- Consola SQL con parámetros, fragmentos guardados, historial, cancelación y resultados paginados.
- Scripts de varias sentencias, con control de errores y transacción opcional.
- Exploración de metadatos y edición transaccional de filas en los motores relacionales.
- Diagnóstico de sesiones y bloqueos en PostgreSQL, MySQL, MariaDB y SQL Server.
- Exploración específica para claves Redis, documentos MongoDB y prefijos etcd.
- Exportación completa en streaming a CSV, JSON y XLSX desde la consola y las tablas.

La [matriz de paridad](docs/PARIDAD.md) detalla qué capacidades están implementadas, comprobadas en servidores reales y aún pendientes.

## Seguridad

- Contraseñas, claves privadas, frases de paso, cadenas sensibles e historial se cifran con AES-GCM usando Android Keystore.
- Los secretos guardados no se devuelven a Flutter; aparecen ocultos y no se pueden revelar ni copiar desde la interfaz.
- Las claves privadas SSH permanecen en el dispositivo. Se puede fijar la huella SHA-256 del servidor y limitar la clave pública instalada a túneles.
- Los datos de la aplicación quedan excluidos de copias de seguridad y transferencias entre dispositivos.

La seguridad depende también de cómo se configure cada conexión. Consulta el [modelo de amenazas y los resultados de revisión](docs/SEGURIDAD.md).

> **Nota de uso:** al conectarse directamente, la aplicación guarda las credenciales necesarias en el dispositivo. Está pensada para administración y equipos técnicos. Para una aplicación de usuarios finales, normalmente conviene interponer una API autenticada.

## Compilar y ejecutar

### Requisitos

- Flutter 3.44.8 y Dart 3.12.2
- JDK 17 y Android SDK 36
- Android 8.0 (API 26) o posterior para instalar la aplicación
- Bash y `rg` para ejecutar los scripts del repositorio

No se ofrece soporte funcional para iOS, web ni escritorio.

### APK, AAB y ejecución local

```bash
# APK de depuración
./scripts/build.sh

# APK firmado para distribución
./scripts/build.sh release

# Android App Bundle firmado
./scripts/build.sh release appbundle

# Ejecutar en un dispositivo conectado
flutter run

# Ejecutar la verificación completa del proyecto
./scripts/verificar.sh
```

El script de compilación resuelve dependencias y muestra la ruta del artefacto. `./scripts/build.sh --help` muestra sus opciones. La compilación no ejecuta pruebas ni cambia la versión.

Para las compilaciones de distribución, configura estas variables de entorno antes de compilar:

```text
DBMS_ANDROID_KEYSTORE       Ruta absoluta al almacén de claves
DBMS_ANDROID_STORE_PASSWORD
DBMS_ANDROID_KEY_ALIAS
DBMS_ANDROID_KEY_PASSWORD
```

No guardes contraseñas, claves privadas ni almacenes de firma en el repositorio. El APK de depuración usa una firma de desarrollo y no debe publicarse como versión de distribución.

### Pruebas de conexión en dispositivo

La prueba de integración `integration_test/conexion_real_test.dart` puede recorrer conexiones reales desde un teléfono. Los destinos de prueba se cifran fuera del repositorio con una clave local del equipo:

```bash
scripts/secretos_pruebas.py guardar < destinos.json
shred -u destinos.json
scripts/secretos_pruebas.py ejecutar -d <id-adb>
```

Consulta [docs/ESTADO.md](docs/ESTADO.md) para el contexto de pruebas y el estado más reciente. No incluyas credenciales en el código, en argumentos compartidos ni en commits.

## Documentación

| Guía | Qué encontrarás |
| --- | --- |
| [Técnica](docs/TECNICA.md) | Herramientas, estructura, puente Android/Flutter, conexión y solución de problemas |
| [Arquitectura](docs/ARQUITECTURA.md) | Capas, contratos y decisiones técnicas |
| [Seguridad](docs/SEGURIDAD.md) | Límites, amenazas, secretos y revisión de dependencias |
| [Paridad](docs/PARIDAD.md) | Capacidades, cobertura comprobada y pendientes frente al proyecto original |
| [Estado y continuidad](docs/ESTADO.md) | Avances, comprobaciones, incidencias y siguiente acción reproducible |
| [Notificaciones](docs/NOTIFICACIONES.md) | Configuración opcional de Pushwoosh/HMS y límites |
| [Reglas del repositorio](AGENTS.md) | Decisiones de desarrollo, seguridad y entrega |

## Estado y límites

El proyecto está en desarrollo activo. Varias capacidades de bases relacionales y transportes se han probado en un teléfono Android contra servidores reales. Otras funciones y combinaciones de dispositivo siguen pendientes; la matriz de [paridad](docs/PARIDAD.md) y el [registro de estado](docs/ESTADO.md) separan esos resultados.

- La gestión de bases de datos funciona sin Google Play Services.
- Las notificaciones Pushwoosh/HMS son opcionales y su recepción real aún requiere configuración y validación por dispositivo.
- Algunas herramientas de Redis, MongoDB y etcd tienen acciones de edición pendientes en la interfaz.
- El diseñador de tablas de SQL Server y la validación en tabletas físicas siguen pendientes.
- No se gestionan actualizaciones ni distribución de versiones de GitHub Releases.

## Licencia

Apache License 2.0. Consulta [LICENSE](LICENSE) y los avisos de atribución en [NOTICE](NOTICE).
