import 'package:dbms/app.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/features/workspace/workspace_shell.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/features/connections/connection_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeGateway implements DatabaseGateway {
  FakeGateway({this.production = false});
  final bool production;
  final List<(String, Json)> calls = [];
  Json get connection => {
    'id': 'local',
    'name': 'Servidor local',
    'dbType': 'postgres',
    'host': 'localhost',
    'port': 5432,
    'database': 'dbms',
    'readOnly': !production,
    'isProduction': production,
    'ssl': true,
  };
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, arguments));
    switch (method) {
      case 'listConnections':
        return [connection];
      case 'loadWorkspace':
        return {'favorites': [], 'history': [], 'snippets': []};
      case 'saveWorkspace':
        return {'ok': true};
      case 'query':
        return {
          'columns': ['saludo'],
          'rows': [
            ['Hola'],
          ],
          'affected_rows': 0,
          'execution_time_ms': 2,
        };
      case 'metadata':
        return [
          {'name': 'dbms'},
        ];
      case 'saveConnection':
        return connection;
      default:
        throw StateError('Método no previsto: $method');
    }
  }
}

void main() {
  Future<void> launch(
    WidgetTester tester,
    FakeGateway gateway,
    Size size,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(DbmsApp(gateway: gateway));
    await tester.pumpAndSettle();
  }

  testWidgets('móvil usa navegación inferior y permite buscar conexiones', (
    tester,
  ) async {
    await launch(tester, FakeGateway(), const Size(390, 844));
    expect(find.byType(CompactWorkspace), findsOneWidget);
    expect(find.byType(ExpandedWorkspace), findsNothing);
    expect(find.text('Servidor local'), findsWidgets);
    await tester.enterText(find.byType(shad.TextField).first, 'no existe');
    await tester.pumpAndSettle();
    expect(find.text('No hay coincidencias'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tablet usa navegación lateral y solicita metadatos por contrato',
    (tester) async {
      final gateway = FakeGateway();
      await launch(tester, gateway, const Size(1280, 800));
      expect(find.byType(ExpandedWorkspace), findsOneWidget);
      expect(find.byType(CompactWorkspace), findsNothing);
      await tester.tap(find.text('Explorar').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(DbmsButton, 'Cargar datos'));
      await tester.pumpAndSettle();
      expect(
        gateway.calls.any(
          (call) => call.$1 == 'metadata' && call.$2['kind'] == 'databases',
        ),
        isTrue,
      );
      expect(find.text('dbms'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('SQL de solo lectura transmite protecciones y guarda historial', (
    tester,
  ) async {
    final gateway = FakeGateway();
    await launch(tester, gateway, const Size(1280, 1000));
    await tester.tap(find.byKey(const ValueKey('navigation-2')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      "SELECT 'Hola'",
    );
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
    await tester.pumpAndSettle();
    final query = gateway.calls.singleWhere((call) => call.$1 == 'query').$2;
    expect(query['readOnly'], isTrue);
    expect(query['confirmedWrite'], isFalse);
    expect(query.containsKey('password'), isFalse);
    expect(gateway.calls.any((call) => call.$1 == 'saveWorkspace'), isTrue);
    expect(find.text('Hola'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('producción bloquea escritura hasta confirmar el nombre exacto', (
    tester,
  ) async {
    final gateway = FakeGateway(production: true);
    await launch(tester, gateway, const Size(1280, 1000));
    await tester.tap(find.byKey(const ValueKey('navigation-2')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'DELETE FROM prueba',
    );
    await tester.tap(find.byTooltip('Opciones de consulta'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile).first);
    await tester.tap(find.byTooltip('Cerrar opciones'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
    await tester.pumpAndSettle();
    expect(gateway.calls.where((call) => call.$1 == 'query'), isEmpty);
    final confirm = find.widgetWithText(FilledButton, 'Confirmar');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de la conexión'),
      'Servidor local',
    );
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    final query = gateway.calls.singleWhere((call) => call.$1 == 'query').$2;
    expect(query['confirmedWrite'], isTrue);
    expect(query['productionConfirmation'], 'Servidor local');
    expect(query['readOnly'], isFalse);
  });

  testWidgets('formulario valida campos y no envía una conexión vacía', (
    tester,
  ) async {
    final gateway = FakeGateway();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: ConnectionForm(gateway: gateway)),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Guardar conexión'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Guardar conexión'));
    await tester.pumpAndSettle();
    expect(gateway.calls, isEmpty);
    await tester.scrollUntilVisible(
      find.text('Nombre de la conexión'),
      -400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Este campo es obligatorio'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('móvil de 320 px con texto grande no desborda', (tester) async {
    final gateway = FakeGateway();
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 800),
            textScaler: TextScaler.linear(2),
          ),
          child: ConnectionForm(gateway: gateway),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Guardar conexión'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'catálogo compacto con texto ampliado conserva acciones visibles',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await launch(tester, FakeGateway(production: true), const Size(320, 800));
      expect(tester.takeException(), isNull);
      expect(find.text('Nueva conexión'), findsOneWidget);
    },
  );

  testWidgets('móvil horizontal mantiene navegación y acceso a ajustes', (
    tester,
  ) async {
    await launch(tester, FakeGateway(), const Size(800, 360));
    await tester.tap(find.byKey(const ValueKey('navigation-3')));
    await tester.pumpAndSettle();
    expect(find.text('Apariencia'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('horizontal con teclado: el riel se desplaza sin desbordar', (
    tester,
  ) async {
    await launch(tester, FakeGateway(), const Size(873, 392));
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('navigation-3')),
      find
          .ancestor(
            of: find.byKey(const ValueKey('navigation-3')),
            matching: find.byType(SingleChildScrollView),
          )
          .first,
      const Offset(0, -60),
    );
    await tester.tap(find.byKey(const ValueKey('navigation-3')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<WorkspaceShell>(find.byType(WorkspaceShell)).selected,
      3,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'guarda una conexión válida con teclado visible y TLS verificado',
    (tester) async {
      final gateway = FakeGateway();
      await launch(tester, gateway, const Size(390, 844));
      await tester.tap(find.text('Nueva conexión'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre de la conexión'),
        'Pruebas',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Servidor'),
        'db.local',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Guardar conexión'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Guardar conexión'));
      await tester.pumpAndSettle();
      final draft =
          gateway.calls
                  .singleWhere((call) => call.$1 == 'saveConnection')
                  .$2['connection']
              as Json;
      expect(draft['name'], 'Pruebas');
      expect(draft['host'], 'db.local');
      expect(draft['sslMode'], 'verify-full');
      expect(draft['readOnly'], isTrue);
      expect(find.text('Conexiones'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
