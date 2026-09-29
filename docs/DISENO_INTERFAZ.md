# Interfaz adaptativa

El sistema principal de componentes es `shadcn_flutter` (0.0.53 resuelta en `pubspec.lock`). El modo oscuro es el predeterminado; Claro y Según el sistema continúan disponibles. La migración conserva los formularios especializados Material y los integra con la misma paleta, tipografía, bordes y controles de escritura. No se modificaron el puente, los controladores ni los almacenes.

## Composición por espacio

`lib/core/adaptive.dart` es la única definición de los límites, en píxeles lógicos:

| Ancho disponible | Presentación |
| --- | --- |
| Menos de 600 | Navegación inferior, exploración secuencial y contenido a todo el ancho. Consulta, Resultados y Estructura alternan mediante pestañas. La fila se revisa en detalle vertical. |
| Desde 600 hasta menos de 840 | Riel compacto, contenido principal completo y explorador temporal. El editor y los resultados se alternan. |
| Desde 840 | Riel y explorador persistentes; panel lateral ajustable entre 216 y 360 dp mediante `ResizablePanel`. Editor y resultados comparten el alto cuando quedan al menos 400 dp. |

La altura también importa: con teclado o una ventana horizontal corta, el editor usa pestañas, el riel y el explorador se desplazan y las acciones siguen accesibles.

En un teléfono horizontal con el teclado abierto quedan unos 120 dp útiles, medidos en el Redmi Note 9S.
- Se oculta la cabecera.
- Mientras se escribe, la consola oculta su barra de herramientas y sus pestañas, y lleva «Ejecutar» a la barra de sugerencias.
- Al cerrar el teclado vuelve todo. Una ventana de 840 dp es Expanded aunque pertenezca a un dispositivo en vertical; no se detectan modelos ni diagonales físicas.

`WorkspaceShell`, `CompactWorkspace`, `MediumWorkspace` y `ExpandedWorkspace` distribuyen los mismos componentes. Un navegador interno mantiene las páginas de tablas y formularios dentro del espacio de trabajo, conservando el explorador en ancho amplio. La clave del navegador conserva SQL, resultados y ruta al cambiar de tamaño. Las páginas con cambios pendientes registran una comprobación en `WorkspaceNavigation`: cambiar de sección o conexión respeta esa confirmación.

## Tokens y superficies

`lib/core/app_theme.dart` centraliza la paleta y la jerarquía compartida por shadcn y los formularios existentes.

| Token oscuro | Valor |
| --- | --- |
| Fondo | `#0B0D10` |
| Superficies | `#111419`, `#161A20`, `#1B2027` |
| Borde / borde fuerte | Blanco al 7 % / 16 % |
| Texto / secundario / muted | `#F2F4F7`, `#A6ADB8`, `#737B87` |
| Acento | `#5EA7FF` |
| Éxito / aviso / error | `#76BAA0`, `#D5B477`, `#EC8B90` |
| Radios | 6 / 8 / 12 dp |
| Espaciado base | 4 / 8 / 16 / 24 dp |

Títulos de 18–20 sp, secciones de 14–16, cuerpo de 14 y metadatos de 11–12. El SQL y los valores detallados usan monoespaciada. Los botones compartidos mantienen al menos 44 dp; los iconos principales tienen 48 dp.

`SmokedGlass` recorta un único `BackdropFilter` de 16 px y usa una superficie oscura translúcida con borde y sombra tenues. Se limita al selector, la paleta y sheets elevados. Editor, explorador, tablas y listas son opacos. Las filas tienen 40 dp, o 44 dp cuando alojan acciones; crecen con texto ampliado. NULL tiene texto secundario en cursiva, la selección usa el acento al 12 % y la tabla editable construye las filas de forma perezosa.

## Interacciones

- El explorador solicita metadatos al expandir conexión/base/esquema; distingue tablas y vistas, pagina, permite buscar y reintenta errores. Una configuración guardada **no** equivale a conexión activa: el selector muestra selección y protección, y el árbol diferencia desconectada, carga, error y metadatos cargados.
- El editor conserva selección/sentencia, scripts, parámetros, confirmaciones, formateador, autocompletado, historial, biblioteca y exportación. `Ctrl+Enter` ejecuta; `Ctrl+Shift+L` formatea.
- `Ctrl+K` (también Meta+K) abre la paleta; flechas, Intro y Escape permiten operarla. Sus acciones reutilizan la lógica del editor y de navegación.
- Resultados arbitrarios se consultan mediante detalle; las tablas editables conservan el formulario por fila y la cola transaccional. Editar otra vez una fila recupera sus valores pendientes. No se convierte una consulta arbitraria en una mutación sin metadatos.
- Se corrigió un `PopScope` que calculaba el permiso de salida con una cola del hijo que podía estar desactualizada. Retorno, navegación lateral y «Abrir en consola» consultan ahora la cola vigente antes de abandonar una tabla.

`MaterialApp` conserva rutas y localizaciones; `ShadcnLayer` aporta infraestructura visual. `DrawerOverlay` es necesario para los selectores adaptativos de shadcn en Android. Los menús pequeños usan `PopoverOverlayHandler`. `DbmsLocalizations` implementa en español el contrato de la versión integrada, incluidos los menús de texto.

## Verificación reproducible

```sh
flutter analyze
flutter test
flutter build apk --debug
(cd android && ./gradlew :app:testDebugUnitTest --console=plain)
scripts/verificar_sin_google.sh
```

Las pruebas de widgets cubren 360×800, 800×360, 600×960, 800×1280, 840×1180 y 1280×800; además 320 dp con texto doble, teclado, límites de breakpoints, redimensionado, datos extensos, foco, atajos y confirmaciones de navegación.

Capturas reproducibles con datos simulados y las fuentes del paquete:

```sh
flutter test test/adaptive_workspace_test.dart --dart-define=DBMS_CAPTURE=true --plain-name 'workspace '
```

Salida: `build/ui-review/workspace-*.png`. El recorrido Android usa otro doble del motor y no toca sus bases ni su bóveda:

```sh
flutter drive -d ID --target integration_test/interfaz_adaptativa_test.dart --driver test_driver/interfaz.dart --keep-app-running --timeout 180
flutter build apk --debug
adb -s ID install -r build/app/outputs/flutter-apk/app-debug.apk
```

`--keep-app-running` evita la desinstalación automática de Flutter Drive y conserva los datos de la app. El segundo paso restaura la aplicación normal después de la prueba. Capturas del dispositivo: `build/ui-review/android-*.png`. Estas pruebas de presentación no acreditan conectividad real, rendimiento de GPU en todas las tablets ni uso físico de stylus/ratón. La integración real previa del motor permanece documentada en `ESTADO.md`.
