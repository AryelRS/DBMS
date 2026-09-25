import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/browse_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class BrowseGateway implements DatabaseGateway {
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async => {
    'entries': [
      {'key': '/app/uno', 'value': 'valor'},
    ],
    'more': true,
  };
}

class RelationalBrowseGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  final List<Json> tables = List.generate(
    51,
    (index) => {
      'name': 'tabla_$index',
      'table_type': index == 0 ? 'VIEW' : 'TABLE',
    },
  );
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map.of(arguments)));
    if (method == 'metadata') {
      final kind = arguments['kind'];
      if (kind == 'databases') {
        return [
          {'name': 'basedatos'},
        ];
      }
      if (kind == 'tables') {
        final offset = arguments['offset'] as int;
        final limit = arguments['limit'] as int;
        return tables.skip(offset).take(limit).toList();
      }
      if (kind == 'columns') {
        return [
          {
            'name': 'id',
            'data_type': 'bigint',
            'is_primary_key': true,
            'is_nullable': false,
          },
        ];
      }
      return <Json>[];
    }
    if (method == 'query') {
      return {
        'columns': ['id'],
        'rows': const [],
        'has_more': false,
      };
    }
    throw StateError(method);
  }
}

void main() {
  testWidgets('etcd avisa del límite cuando quedan claves sin paginar', (
    tester,
  ) async {
    final workspace = Workspace(BrowseGateway())
      ..connections = [
        {'id': 'etcd', 'name': 'etcd local', 'dbType': 'etcd'},
      ]
      ..selectedId = 'etcd';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BrowsePage(workspace: workspace)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cargar datos'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hay más resultados'), findsOneWidget);
    expect(find.text('Siguiente página'), findsNothing);
    expect(find.text('/app/uno'), findsOneWidget);
  });

  Future<Workspace> openTablesLevel(
    WidgetTester tester,
    RelationalBrowseGateway gateway,
  ) async {
    // Ventana muy alta para que las 50 filas se monten sin desplazamiento:
    // el `ListView` raíz no construye elementos fuera de la vista.
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final workspace = Workspace(gateway)
      ..connections = [
        {'id': 'c1', 'name': 'MySQL', 'dbType': 'mysql'},
      ]
      ..selectedId = 'c1';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BrowsePage(workspace: workspace)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cargar datos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('basedatos'));
    await tester.pumpAndSettle();
    return workspace;
  }

  testWidgets(
    'el nivel tablas pagina con centinela, distingue vistas y actualiza el pie',
    (tester) async {
      final gateway = RelationalBrowseGateway();
      await openTablesLevel(tester, gateway);
      // Primera página: 50 de 51 tablas/vistas, con «Siguiente página».
      expect(find.text('tabla_0'), findsOneWidget);
      expect(find.text('tabla_49'), findsOneWidget);
      expect(find.text('tabla_50'), findsNothing);
      expect(find.text('Siguiente página'), findsOneWidget);
      // tabla_0 es una vista: icono y etiqueta distintos de las tablas.
      expect(find.text('Vista'), findsOneWidget);
      expect(find.text('Tabla'), findsNWidgets(49));
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'tabla_0'),
          matching: find.byIcon(Icons.visibility_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'tabla_1'),
          matching: find.byIcon(Icons.table_chart_outlined),
        ),
        findsOneWidget,
      );
      // Pie de página actualizado; ya no promete «edición pendiente».
      expect(find.textContaining('Toca una tabla o vista'), findsOneWidget);
      expect(
        find.textContaining('edición visual de datos está pendiente'),
        findsNothing,
      );

      await tester.tap(find.text('Siguiente página'));
      await tester.pumpAndSettle();
      final call = gateway.calls
          .where((call) => call.$1 == 'metadata' && call.$2['kind'] == 'tables')
          .last;
      expect(call.$2['offset'], 50);
      expect(call.$2['limit'], 51);
      expect(find.text('tabla_50'), findsOneWidget);
      expect(find.text('Siguiente página'), findsNothing);
    },
  );

  testWidgets(
    'tocar una tabla o vista abre TablePage directamente, sin nivel intermedio',
    (tester) async {
      final gateway = RelationalBrowseGateway();
      await openTablesLevel(tester, gateway);
      await tester.tap(find.text('tabla_1'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'tabla_1'), findsOneWidget);
      expect(find.text('Datos'), findsOneWidget);
      expect(find.text('Estructura'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('tabla_0'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'tabla_0 · Vista'), findsOneWidget);
      expect(
        find.text('Las vistas se pueden consultar, pero no se editan.'),
        findsOneWidget,
      );
    },
  );
}
