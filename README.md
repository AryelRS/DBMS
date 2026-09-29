# DBMS

Administrador de bases de datos para Android, escrito en Flutter, en español y adaptado a móvil y tableta. Conecta **directamente desde el dispositivo** con PostgreSQL, MySQL/MariaDB, SQL Server, Redis, MongoDB y etcd, sin servidor intermediario y sin Google Play Services.

Es una migración de [Mobile DB Manager](https://github.com/CoolBanHub/mobile-db-manager) bajo licencia Apache 2.0. La [matriz de paridad](docs/PARIDAD.md) distingue lo disponible, lo comprobado en dispositivo y lo pendiente.

## Funciones

- **Conexiones:**
  - catálogo con favoritos y búsqueda;
  - protección de solo lectura y confirmación de producción, impuestas en Android.
- **Métodos de conexión:**
  - TCP directo, por Internet o red local;
  - túnel SSH;
  - proxy HTTP CONNECT con autenticación.
- **TLS por motor:**
  - PostgreSQL: `disable`, `prefer`, `require`, `verify-ca`, `verify-full`;
  - MySQL/MariaDB: los mismos salvo `prefer`;
  - CA propia opcional en PEM;
  - `verify-full` por defecto.
- **SSH:**
  - saltos con contraseña cifrada o con clave;
  - las claves se generan en el dispositivo (Ed25519 o RSA) o se importan;
  - la clave privada nunca se exporta;
  - la pública puede instalarse en el servidor limitada a túneles;
  - huella SHA256 del servidor fijada.
- **Prueba de conexión por fases:** DNS, túnel, TCP, TLS, autenticación y base, con mensajes accionables y registro `DBMS-Conexion`.
- **Consultas:**
  - SQL con paginación, cancelación, parámetros, historial y fragmentos;
  - exportación CSV/JSON de la página visible.
- **Exploración:**
  - bases, esquemas, tablas y columnas;
  - edición transaccional de filas;
  - sesiones y bloqueos;
  - claves Redis, documentos MongoDB y prefijos etcd.

## Seguridad

- Contraseñas, claves privadas, frases de paso, cadenas de conexión e historial se cifran con AES-256-GCM y una clave no exportable de Android Keystore.
- Los secretos guardados no vuelven a la interfaz: se muestran como `••••••••` y no pueden copiarse ni revelarse.
- Los datos quedan excluidos de copias de seguridad y transferencias entre dispositivos.
- La última prueba de seguridad (lint, CVE de dependencias, APK, revisión de código y pruebas en un teléfono real) está en [docs/SEGURIDAD.md](docs/SEGURIDAD.md).

> Conectar una app móvil directamente a una base de datos implica guardar sus credenciales en el dispositivo. Es apropiado para administradores y equipos técnicos; una aplicación para usuarios finales debe usar una API propia con autenticación por usuario.

## Requisitos

- Android 8.0 (API 26) o superior. No se ofrece soporte funcional para iOS, web ni escritorio.
- Para compilar: Flutter 3.44.8, Dart 3.12.2, JDK 17, Android SDK 36; Bash y ripgrep (`rg`) para los scripts.

## Compilar y ejecutar

```bash
./scripts/build.sh                 # APK debug: build/app/outputs/flutter-apk/app-debug.apk
./scripts/build.sh release         # APK firmado: build/app/outputs/flutter-apk/app-release.apk
./scripts/build.sh release appbundle # Bundle firmado: build/app/outputs/bundle/release/app-release.aab
flutter run                        # en un dispositivo conectado
./scripts/verificar.sh             # formato, análisis, pruebas, APK, JUnit y auditoría sin Google
```

El script resuelve dependencias y compila desde cualquier directorio; al finalizar muestra la ruta del artefacto. Usa `./scripts/build.sh --help` para consultar las opciones. No ejecuta las pruebas ni cambia la versión; la verificación completa sigue en `scripts/verificar.sh`.

Las compilaciones de distribución se firman con `DBMS_ANDROID_KEYSTORE` (ruta absoluta al archivo), `DBMS_ANDROID_STORE_PASSWORD`, `DBMS_ANDROID_KEY_ALIAS` y `DBMS_ANDROID_KEY_PASSWORD`. Configúralas en el entorno antes de ejecutar `release`; el script se detiene si falta alguna o no existe el almacén. Nunca se usa la firma de depuración para publicar.

### Pruebas con bases reales

`integration_test/conexion_real_test.dart` recorre la app en un teléfono conectado. Las credenciales de prueba se cifran fuera del repositorio con una clave única del equipo:

```bash
scripts/secretos_pruebas.py guardar < destinos.json && shred -u destinos.json
scripts/secretos_pruebas.py ejecutar -d <id-adb>
```

No añadas contraseñas, claves privadas ni archivos de firma al repositorio.

## Documentación

| Documento | Contenido |
| --- | --- |
| [docs/TECNICA.md](docs/TECNICA.md) | Pila, estructura, contrato del puente, conexión, SSH, diagnóstico, controladores, pruebas y solución de problemas |
| [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md) | Capas, decisiones y límites de seguridad |
| [docs/SEGURIDAD.md](docs/SEGURIDAD.md) | Modelo de amenazas, secretos, SSH y hallazgos de la prueba de seguridad |
| [docs/ESTADO.md](docs/ESTADO.md) | Estado, resultados en dispositivo, pendientes y cómo retomar |
| [docs/PARIDAD.md](docs/PARIDAD.md) | Capacidades frente al proyecto original |
| [docs/NOTIFICACIONES.md](docs/NOTIFICACIONES.md) | Pushwoosh/HMS opcional y dispositivos sin GMS |
| [AGENTS.md](AGENTS.md), [docs/AGENTES.md](docs/AGENTES.md) | Reglas de contribución y roles |

## Licencia

Apache 2.0; ver [LICENSE](LICENSE). La procedencia y las modificaciones respecto al proyecto original están en [NOTICE](NOTICE).
