import 'dart:async';
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/core/widgets.dart';
import 'package:dbms/features/query/query_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class QueryGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  Completer<Json>? pending;
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map.of(arguments)));
    if (method == 'query') return pending != null ? pending!.future : result;
    return {'ok': true};
  }

  static const result = {
    'columns': ['dato'],
    'rows': [
      ['resultado anterior'],
    ],
    'has_more': true,
  };
}

class PagingGateway extends QueryGateway {
  bool limitReached = false;
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map.of(arguments)));
    if (method != 'query') return {'ok': true};
    final offset = arguments['offset'] as int;
    return {
      'columns': ['n'],
      'rows': [
        [offset + 1],
        [offset + 2],
      ],
      'has_more': !limitReached,
      'limit_reached': limitReached,
    };
  }
}

void main() {
  Future<Workspace> launch(WidgetTester tester, QueryGateway gateway) async {
    tester.view.physicalSize = const Size(1100, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final workspace = Workspace(gateway)
      ..connections = [
        {
          'id': 'one',
          'name': 'Uno',
          'dbType': 'postgres',
          'database': 'original',
          'readOnly': true,
        },
        {
          'id': 'two',
          'name': 'Dos',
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

  testWidgets(
    'descarta respuesta tardía y conserva contexto original en historial',
    (tester) async {
      final gateway = QueryGateway()..pending = Completer<Json>();
      final workspace = await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 1',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
      await tester.pump();
      workspace.select('two');
      await tester.pump();
      gateway.pending!.complete(QueryGateway.result);
      await tester.pumpAndSettle();
      expect(find.text('resultado anterior'), findsNothing);
      expect(workspace.history.single['database'], 'original');
      expect(workspace.history.single['connectionId'], 'one');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'paginación conserva SQL y base originales después de editar campos',
    (tester) async {
      final gateway = QueryGateway();
      await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 1',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 2',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Base de datos'),
        'distinta',
      );
      await tester.ensureVisible(find.text('Siguiente página'));
      await tester.tap(find.text('Siguiente página'));
      await tester.pumpAndSettle();
      final request = gateway.calls.where((call) => call.$1 == 'query').last.$2;
      expect(request['sql'], 'SELECT 1');
      expect(request['database'], 'original');
      expect(request['offset'], 50);
    },
  );

  testWidgets(
    'página anterior vuelve atrás, el pie muestra el rango y el límite remite a exportar',
    (tester) async {
      final gateway = PagingGateway();
      await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT n FROM t',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
      await tester.pumpAndSettle();
      expect(find.text('Filas 1–2 · Página 1'), findsOneWidget);
      expect(find.text('Página anterior'), findsNothing);
      for (var page = 2; page <= 3; page++) {
        await tester.ensureVisible(find.text('Siguiente página'));
        await tester.tap(find.text('Siguiente página'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Filas 101–102 · Página 3'), findsOneWidget);
      await tester.ensureVisible(find.text('Página anterior'));
      await tester.tap(find.text('Página anterior'));
      await tester.pumpAndSettle();
      final offsets = gateway.calls
          .where((call) => call.$1 == 'query')
          .map((call) => call.$2['offset'])
          .toList();
      expect(offsets, [0, 50, 100, 50]);
      expect(find.text('Filas 51–52 · Página 2'), findsOneWidget);

      gateway.limitReached = true;
      await tester.ensureVisible(find.text('Siguiente página'));
      await tester.tap(find.text('Siguiente página'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Exportar todo el resultado»'),
        findsOneWidget,
      );
      expect(find.text('Siguiente página'), findsNothing);
      expect(find.text('Página anterior'), findsOneWidget);
    },
  );

  test('el pie distingue filas de consulta y filas afectadas', () {
    expect(
      resultSummary({'columns': [], 'rows': [], 'affected_rows': 3}, 0),
      '3 filas afectadas',
    );
    expect(
      resultSummary({
        'columns': ['a'],
        'rows': [],
      }, 0),
      'Sin filas · Página 1',
    );
  });

  testWidgets(
    'confirmación en 320 px con teclado y texto grande permite cancelar',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => confirmAction(
                  context,
                  title: 'Confirmar cambios',
                  message: 'La consulta puede modificar tus datos.',
                  connectionName: 'Producción',
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'tabla extensa permite desplazamiento horizontal y valores nulos',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                QueryTable(
                  result: {
                    'columns': List.generate(
                      30,
                      (i) => 'Nombre de columna extenso $i',
                    ),
                    'rows': [
                      List.generate(30, (i) => i == 0 ? null : 'Dato $i'),
                    ],
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('NULL'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final horizontal = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      );
      await tester.drag(horizontal, const Offset(-1000, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
