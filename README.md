# DBMS para Flutter

Migración de [Mobile DB Manager](https://github.com/CoolBanHub/mobile-db-manager) a Flutter para Android, con interfaces en español adaptables a móvil y tableta. El proyecto comenzó como repositorio local; el remoto `origin` fue configurado posteriormente desde el entorno del usuario. Esta entrega no realiza publicaciones.

La aplicación conecta directamente con las bases de datos desde Android, sin servidor intermediario propio. El objetivo abarca PostgreSQL, MySQL/MariaDB, SQL Server, Redis, MongoDB y etcd. La migración es incremental: consulta la [matriz de paridad](docs/PARIDAD.md) para distinguir funciones disponibles y pendientes.

La primera implementación incluye catálogo y formulario de conexiones, búsqueda y favoritos, consultas SQL con cancelación e historial, consultas guardadas y exploración de metadatos, claves o documentos según el motor. La edición avanzada y varias herramientas del original siguen pendientes. El APK compila; las conexiones a servidores reales y las pruebas en dispositivos físicos todavía no se han realizado.

No se incorpora Firebase ni Google Play Services. Las notificaciones se preparan mediante Pushwoosh y transporte Huawei HMS; la configuración y los límites en dispositivos sin HMS se explican en [notificaciones](docs/NOTIFICACIONES.md). Los repositorios de compilación de Google no implican dependencia de sus servicios en el dispositivo.

## Desarrollo

Entorno de referencia: Flutter 3.44.8, Dart 3.12.2, JDK 17 y Android SDK 36. Los scripts necesitan Bash y ripgrep (`rg`). Android mínimo: API 26. Android es la plataforma inicial; no se afirma soporte funcional para iOS, escritorio ni web.

```bash
flutter doctor -v
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

El APK de desarrollo se genera en `build/app/outputs/flutter-apk/app-debug.apk`. Para ejecutar en un dispositivo conectado: `flutter run`.

La comprobación completa, incluida la compilación, pruebas nativas y auditoría de dependencias, está automatizada:

```bash
./scripts/verificar.sh
```

Para comprobar únicamente que el árbol Android resuelto no contiene Firebase ni Google Play Services:

```bash
./scripts/verificar_sin_google.sh
```

El Gradle Wrapper está incluido en Git. Las compilaciones de distribución requieren firma propia mediante `DBMS_ANDROID_KEYSTORE`, `DBMS_ANDROID_STORE_PASSWORD`, `DBMS_ANDROID_KEY_ALIAS` y `DBMS_ANDROID_KEY_PASSWORD`; no se utiliza automáticamente la firma de depuración para publicar.

La integración real requiere bases de datos de prueba accesibles desde el dispositivo. Las pruebas de interfaz no sustituyen esa validación. No añadir contraseñas, claves privadas ni archivos de firma al repositorio.

## Continuidad

- [Estado, fases, pendientes y cómo retomar](docs/ESTADO.md).
- [Arquitectura y límites de seguridad](docs/ARQUITECTURA.md).
- [Paridad con el proyecto original](docs/PARIDAD.md).
- [Agentes y skills del proyecto](docs/AGENTES.md) y [reglas de contribución](AGENTS.md).

El código reutilizado conserva la licencia Apache 2.0 en [LICENSE](LICENSE). La [procedencia y modificaciones](NOTICE) están documentadas en español; el texto legal se conserva íntegro en su idioma original.
