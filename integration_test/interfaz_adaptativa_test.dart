import 'package:dbms/app.dart';
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Prueba de presentación en Android. Nunca accede al motor ni a su bóveda.
class _UiGateway implements DatabaseGateway {
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async =>
      switch (method) {
        'listConnections' => [
          {
            'id': 'ui-demo',
            'name': 'Laboratorio UI',
            'dbType': 'postgres',
            'host': 'localhost',
            'port': 5432,
            'database': 'laboratorio',
            'readOnly': true,
          },
        ],
        'loadWorkspace' => {'favorites': [], 'history': [], 'snippets': []},
        'saveWorkspace' => {'ok': true},
        'query' => {
          'columns': ['id', 'nombre', 'estado', 'email'],
          'rows': [
            [1, 'Alejandro', null, 'alex@ejemplo.com'],
            [2, 'María', 'activo', 'maria@ejemplo.com'],
          ],
          'execution_time_ms': 12,
        },
        'metadata' => switch (arguments['kind']) {
          'databases' => [
            {'name': 'laboratorio'},
          ],
          'schemas' => [
            {'name': 'public'},
          ],
          'tables' => [
            {'name': 'usuarios', 'table_type': 'TABLE'},
          ],
          _ => <Json>[],
        },
        _ => throw StateError('Método fuera de la prueba visual: $method'),
      };
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('interfaz Android: SQL, detalle, overlays y orientación', (
    tester,
  ) async {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    addTearDown(
      () => SystemChrome.setPreferredOrientations(DeviceOrientation.values),
    );
    await tester.pumpWidget(DbmsApp(gateway: _UiGateway()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('navigation-2')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'SELECT id, nombre, estado, email\nFROM public.usuarios;',
    );
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
    await tester.pumpAndSettle();
    expect(find.text('Alejandro'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await binding.convertFlutterSurfaceToImage();
    await tester.pumpAndSettle();
    await binding.takeScreenshot('compact-resultados');
    await tester.tap(find.text('Alejandro'));
    await tester.pumpAndSettle();
    expect(find.text('Fila 1'), findsOneWidget);
    expect(find.text('alex@ejemplo.com'), findsWidgets);
    await binding.takeScreenshot('compact-fila');
    await tester.tap(find.byTooltip('Cerrar detalle'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cambiar conexión'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Buscar conexión'),
      'Laboratorio',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Cerrar selector'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Buscar comandos (Ctrl+K)'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Paleta de comandos'),
      'Historial',
    );
    await tester.pumpAndSettle();
    expect(find.text('Historial de consultas'), findsOneWidget);
    Navigator.pop(
      tester.element(find.widgetWithText(TextField, 'Paleta de comandos')),
    );
    await tester.pumpAndSettle();
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
    ]);
    await tester.pumpAndSettle();
    await Future<void>.delayed(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await binding.takeScreenshot('horizontal-resultados');
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    await tester.pumpAndSettle();
  });
}
