# Notificaciones sin servicios de Google

## Decisión

DBMS integra **Pushwoosh con Huawei Push Kit (HMS)** mediante un canal nativo de Flutter. Se usa el módulo Android `pushwoosh-huawei:6.14.0` y HMS `push:6.13.0.300`, con versiones fijadas. No se incorpora el plugin Flutter estándar de Pushwoosh porque su configuración habitual incluye Firebase.

El funcionamiento de las bases de datos no depende del proveedor de notificaciones. No se envían consultas, credenciales ni resultados a Pushwoosh. La comunicación con el proveedor empieza al activar las notificaciones en Ajustes; desactivarlas requiere confirmar la baja con el servidor. La recopilación opcional de datos del dispositivo se deshabilita en el manifiesto.

## Compatibilidad real

| Dispositivo | Bases de datos | Notificaciones remotas de esta versión |
| --- | --- | --- |
| Android con Google Play Services | Independientes de GMS | Requieren HMS compatible instalado y configurado |
| Huawei Android con HMS | Independientes de GMS | Pushwoosh + HMS, tras configurar proveedor y permisos |
| Android sin GMS ni HMS | Independientes de ambos | No disponibles mediante este transporte |

Esto no cubre HarmonyOS NEXT sin compatibilidad con aplicaciones Android. No se afirma recepción push en un dispositivo sin un transporte compatible. La entrega real sigue pendiente de configuración y pruebas en dispositivos.

La prohibición de Firebase y Google Play Services se verifica durante resolución Gradle en `android/notifications.gradle`. `google()` es el repositorio de compilación de Android/AndroidX; su presencia no incorpora GMS en la aplicación.

## Configuración local

1. Registra `dev.aryel.dbms` en AppGallery Connect, habilita Push Kit y registra la huella SHA-256 del certificado con el que instalarás la aplicación. La firma debug y la de distribución son distintas.
2. Descarga el archivo a `android/app/agconnect-services.json`. El plugin AppGallery solo se aplica si existe este archivo.
3. Configura la plataforma Huawei en tu proyecto de Pushwoosh.
4. Copia `android/pushwoosh.properties.example` a `android/pushwoosh.properties` y completa `appId` y `deviceApiToken`.
5. Compila e instala: `flutter run` o `flutter build apk --debug`.
6. En Ajustes, activa las notificaciones y concede el permiso de Android. Envía una notificación de prueba desde el panel de Pushwoosh y verifica primer plano, segundo plano y aplicación cerrada.

Los archivos locales están excluidos de Git. El token de dispositivo se incorpora al APK por diseño del proveedor; nunca uses allí la clave API de servidor que permite enviar mensajes. La aplicación no incluye una API de envío ni credenciales de servidor.

Sin configuración, el APK se puede compilar y las notificaciones muestran un estado pendiente. No se generan cuentas, tokens ni certificados ficticios. Un registro correcto no prueba por sí solo la recepción de mensajes.

## Comprobación de dependencias

```bash
./scripts/verificar_sin_google.sh
```

El script resuelve el árbol `debugRuntimeClasspath` y falla si detecta Firebase, Google Play Services o el transporte Firebase de Pushwoosh. Después de modificar dependencias también se debe revisar el manifiesto fusionado y probar un dispositivo sin GMS.

## Referencias oficiales

- [Pushwoosh: integración Huawei](https://docs.pushwoosh.com/developer/pushwoosh-sdk/android-sdk/huawei-integration/).
- [Pushwoosh: configuración de Android con FCM](https://docs.pushwoosh.com/developer/first-steps/connect-messaging-services/android-configuration/).
- [Repositorio del SDK Android](https://github.com/Pushwoosh/pushwoosh-android-sdk).
- [Artefacto fijado Pushwoosh Huawei](https://repo.maven.apache.org/maven2/com/pushwoosh/pushwoosh-huawei/6.14.0/pushwoosh-huawei-6.14.0.pom).

Consulta técnica realizada el 24 de septiembre de 2026. Los pasos externos pueden cambiar; verificar la documentación oficial al habilitar el servicio.
