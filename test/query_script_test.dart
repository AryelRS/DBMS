import 'dart:async';
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/features/query/query_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class ScriptGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  Completer<Json>? pending;
  Json response = const {
    'results': [
      {
        'index': 0,
        'columns': ['n'],
        'rows': [
          [1],
        ],
        'has_more': false,
        'affected_rows': 0,
        // Forma real del motor: número de conjuntos adicionales no devueltos.
        'extra_results': 2,
        'execution_time_ms': 3,
        'error': null,
      },
      {
        'index': 1,
        'columns': <String>[],
        'rows': <List<dynamic>>[],
        'has_more': false,
        'affected_rows': 0,
        'extra_results': 0,
        'execution_time_ms': 1,
        'error': 'sintaxis inválida',
      },
    ],
    'executed': 2,
    'failedIndex': 1,
    'cancelled': false,
    'transaction': false,
    'committed': false,
    'rolledBack': false,
    'rowLimitReached': false,
    'execution_time_ms': 4,
  };
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map<String, dynamic>.from(arguments)));
    if (method == 'script') {
      return pending != null ? pending!.future : response;
    }
    return {'ok': true};
  }
}

void main() {
  // Un canal de archivos ausente (MissingPluginException) no debe interferir
  // con estas pruebas: no ejercitan abrir/guardar/compartir .sql.
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Workspace> launch(
    WidgetTester tester,
    ScriptGateway gateway, {
    bool readOnly = true,
    bool production = false,
    Size size = const Size(1200, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final workspace = Workspace(gateway)
      ..connections = [
        {
          'id': 'one',
          'name': 'Servidor',
          'dbType': 'postgres',
          'database': 'demo',
          'readOnly': readOnly,
          'isProduction': production,
        },
        {
          'id': 'two',
          'name': 'Otro',
          'dbType': 'postgres',
          'database': 'otro',
          'readOnly': true,
        },
      ]
      ..selectedId = 'one';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: workspace,
            builder: (context, _) => QueryPage(workspace: workspace),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return workspace;
  }

  TextEditingController sqlController(WidgetTester tester) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.widgetWithText(TextField, 'Consulta SQL'),
          matching: find.byType(EditableText),
        ),
      )
      .controller;

  testWidgets(
    'Ejecutar script envía statements, readOnly y stopOnError por defecto',
    (tester) async {
      final gateway = ScriptGateway();
      await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 1;\nSELECT 2;',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar script'));
      await tester.pumpAndSettle();
      final request = gateway.calls
          .singleWhere((call) => call.$1 == 'script')
          .$2;
      expect(request['statements'], ['SELECT 1', 'SELECT 2']);
      expect(request['readOnly'], isTrue);
      expect(request['confirmedWrite'], isFalse);
      expect(request['stopOnError'], isTrue);
      expect(request['transaction'], isFalse);
      expect(request.containsKey('executionId'), isTrue);
    },
  );

  testWidgets(
    'las tarjetas de resultado muestran error, línea y permiten ubicar el cursor',
    (tester) async {
      final gateway = ScriptGateway();
      await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 1;\nSELECT ROTO;',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar script'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 sentencias ejecutadas'), findsOneWidget);
      expect(
        find.text('+2 conjuntos de resultados adicionales no mostrados'),
        findsOneWidget,
      );
      expect(find.textContaining('error en la sentencia 2'), findsOneWidget);
      expect(find.text('Sentencia 2 · línea 2 · 1 ms'), findsOneWidget);
      expect(find.text('sintaxis inválida'), findsOneWidget);
      expect(find.text('1'), findsOneWidget); // fila de la sentencia 1

      await tester.tap(find.byTooltip('Ubicar en el editor'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final selection = sqlController(tester).selection;
      expect(selection.isValid, isTrue);
      expect(
        sqlController(tester).text.substring(selection.start, selection.end),
        'SELECT ROTO',
      );
    },
  );

  testWidgets(
    'producción exige el nombre exacto antes de enviar el script en escritura',
    (tester) async {
      final gateway = ScriptGateway();
      await launch(tester, gateway, readOnly: false, production: true);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'DELETE FROM a; DELETE FROM b;',
      );
      await tester.tap(find.byTooltip('Opciones de consulta'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile).first);
      await tester.tap(find.byTooltip('Cerrar opciones'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar script'));
      await tester.pumpAndSettle();
      expect(gateway.calls.where((call) => call.$1 == 'script'), isEmpty);
      final confirm = find.widgetWithText(FilledButton, 'Confirmar');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la conexión'),
        'Servidor',
      );
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      final request = gateway.calls
          .singleWhere((call) => call.$1 == 'script')
          .$2;
      expect(request['confirmedWrite'], isTrue);
      expect(request['productionConfirmation'], 'Servidor');
      expect(request['readOnly'], isFalse);
    },
  );

  testWidgets('cancelar durante un script solicita la cancelación', (
    tester,
  ) async {
    final gateway = ScriptGateway()..pending = Completer<Json>();
    await launch(tester, gateway);
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'SELECT 1; SELECT 2;',
    );
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar script'));
    await tester.pump();
    expect(find.widgetWithText(DbmsButton, 'Cancelar'), findsOneWidget);
    await tester.tap(find.widgetWithText(DbmsButton, 'Cancelar'));
    await tester.pump();
    final cancelCall = gateway.calls.singleWhere((call) => call.$1 == 'cancel');
    expect(cancelCall.$2['executionId'], isNotNull);
    gateway.pending!.complete(gateway.response);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('parámetros con un script no se envían y muestran un aviso', (
    tester,
  ) async {
    final gateway = ScriptGateway();
    await launch(tester, gateway);
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'SELECT 1; SELECT 2;',
    );
    await tester.tap(find.byTooltip('Opciones de consulta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Parámetros JSON'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Valores de parámetros'),
      '{"x":1}',
    );
    await tester.tap(find.byTooltip('Cerrar opciones'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar script'));
    await tester.pumpAndSettle();
    expect(gateway.calls.where((call) => call.$1 == 'script'), isEmpty);
    expect(
      find.textContaining('Los parámetros JSON solo se aplican'),
      findsOneWidget,
    );
  });

  testWidgets('Ejecutar usa la selección del editor cuando existe', (
    tester,
  ) async {
    final gateway = ScriptGateway();
    await launch(tester, gateway);
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'SELECT 1; SELECT 2;',
    );
    final controller = sqlController(tester);
    final start = controller.text.indexOf('SELECT 2');
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + 'SELECT 2'.length,
    );
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
    await tester.pumpAndSettle();
    final request = gateway.calls.singleWhere((call) => call.$1 == 'query').$2;
    expect(request['sql'], 'SELECT 2');
  });

  testWidgets('Ejecutar con varias sentencias usa la que está bajo el cursor', (
    tester,
  ) async {
    final gateway = ScriptGateway();
    await launch(tester, gateway);
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'SELECT 1;\nSELECT 2;\nSELECT 3;',
    );
    final controller = sqlController(tester);
    final offset = controller.text.indexOf('SELECT 2') + 3;
    controller.selection = TextSelection.collapsed(offset: offset);
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
    await tester.pumpAndSettle();
    final request = gateway.calls.singleWhere((call) => call.$1 == 'query').$2;
    expect(request['sql'], 'SELECT 2');
  });

  testWidgets(
    'el borrador del explorador carga SQL, base y esquema, y prevalece sobre el cambio de conexión',
    (tester) async {
      final gateway = ScriptGateway();
      final workspace = await launch(tester, gateway);
      workspace.openInConsole(
        connectionId: 'two',
        sql: 'SELECT * FROM tabla',
        database: 'basededatos',
        schema: 'publico',
      );
      await tester.pumpAndSettle();
      expect(workspace.selectedId, 'two');
      expect(find.text('SELECT * FROM tabla'), findsOneWidget);
      expect(find.text('basededatos'), findsOneWidget);
      expect(find.text('publico'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('consola de script a 360 px con teclado visible no desborda', (
    tester,
  ) async {
    final gateway = ScriptGateway();
    await launch(tester, gateway, readOnly: false, size: const Size(360, 800));
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'SELECT 1;\nSELECT 2;\nSELECT 3;',
    );
    await tester.tap(find.byTooltip('Opciones de consulta'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Opciones de script'));
    await tester.tap(find.text('Opciones de script'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byTooltip('Cerrar opciones'));
    await tester.tap(find.byTooltip('Cerrar opciones'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(DbmsButton, 'Ejecutar script'),
    );
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar script'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // La confirmación de escritura tampoco desborda y no exige nombre
    // exacto: la conexión no es de producción.
    final confirm = find.widgetWithText(FilledButton, 'Confirmar');
    expect(confirm, findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // La vista compacta cambia a resultados y el SQL permanece al volver.
    expect(find.textContaining('sentencias ejecutadas'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Consulta'));
    await tester.pumpAndSettle();
    expect(sqlController(tester).text, 'SELECT 1;\nSELECT 2;\nSELECT 3;');
  });
}
