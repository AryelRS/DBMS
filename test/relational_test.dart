import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/relational/table_data_page.dart';
import 'package:dbms/features/browse/relational/table_sql.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class TableGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  bool noKey = false, failCommit = false;
  int rowCount = 1;
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map.of(arguments)));
    if (method == 'metadata') {
      return [
        {
          'name': 'id',
          'data_type': 'bigint',
          'is_primary_key': !noKey,
          'is_nullable': false,
        },
        {
          'name': 'nombre',
          'data_type': 'text',
          'is_primary_key': false,
          'is_nullable': true,
        },
      ];
    }
    if (method == 'query') {
      return {
        'columns': ['id', 'nombre'],
        'rows': List.generate(
          rowCount,
          (index) => [index + 1, 'Original $index'],
        ),
        'has_more': false,
      };
    }
    if (method == 'tableTransaction') {
      if (failCommit) {
        throw const DatabaseException('Se revirtió la transacción.');
      }
      return {
        'committed': true,
        'affectedRows': (arguments['changes'] as List).length,
      };
    }
    throw StateError(method);
  }
}

void main() {
  test(
    'SQL delimita cada identificador y pagina por PK en los tres motores',
    () {
      for (final type in ['postgres', 'mysql', 'sqlserver']) {
        final sql = tableSelectSql(
          type: type,
          schema: 'esq',
          table: 'a"`];DROP TABLE x;--',
          columns: [
            {'name': 'id', 'is_primary_key': true},
          ],
          offset: 30,
        );
        expect(sql, contains('ORDER BY ${quoteTableIdentifier('id', type)}'));
        expect(
          sql,
          contains(quoteTableIdentifier('a"`];DROP TABLE x;--', type)),
        );
        expect(
          sql,
          endsWith(
            type == 'sqlserver'
                ? 'OFFSET 30 ROWS FETCH NEXT 31 ROWS ONLY;'
                : 'LIMIT 31 OFFSET 30;',
          ),
        );
      }
      expect(
        () => quoteTableIdentifier('a\u0000b', 'postgres'),
        throwsA(isA<DatabaseException>()),
      );
      expect(
        () => tableSelectSql(
          type: 'postgres',
          schema: '',
          table: 't',
          columns: [],
          offset: -1,
        ),
        throwsA(isA<DatabaseException>()),
      );
    },
  );

  Future<void> launch(
    WidgetTester tester,
    TableGateway gateway, {
    bool readOnly = false,
    bool production = false,
    Size size = const Size(1100, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: TableDataPage(
          workspace: Workspace(gateway),
          connection: {
            'id': 'c1',
            'dbType': 'postgres',
            'name': 'Producción',
            'readOnly': readOnly,
            'isProduction': production,
          },
          database: 'datos',
          schema: 'public',
          table: 'personas',
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> click(WidgetTester tester, Finder finder) async {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(finder);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String field, String label) async {
    await click(
      tester,
      find.widgetWithText(
        DropdownButtonFormField<String>,
        'Acción para $field',
      ),
    );
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> review(WidgetTester tester) async {
    await click(tester, find.text('Revisar y confirmar'));
    expect(find.text('Confirmar transacción'), findsOneWidget);
  }

  testWidgets(
    'móvil pagina 30 filas con centinela y conserva contexto acotado',
    (tester) async {
      final gateway = TableGateway()..rowCount = 31;
      await launch(tester, gateway, size: const Size(360, 800));
      expect(find.text('Página 1 · 30 filas'), findsOneWidget);
      expect(find.text('Original 30'), findsNothing);
      await click(tester, find.text('Siguiente'));
      final query = gateway.calls.where((call) => call.$1 == 'query').last.$2;
      expect(query['sql'], endsWith('LIMIT 31 OFFSET 30;'));
      expect(query['offset'], 0);
      expect(query['pageSize'], 31);
      expect(query['readOnly'], true);
      expect(query['connectionId'], 'c1');
      expect(query['database'], 'datos');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('solo lectura y tabla sin PK deshabilitan las mutaciones', (
    tester,
  ) async {
    final gateway = TableGateway();
    await launch(tester, gateway, readOnly: true);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Insertar fila'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton && widget.tooltip == 'Editar fila',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(gateway.calls.any((call) => call.$1 == 'tableTransaction'), false);
    await tester.pumpWidget(const SizedBox());
    gateway.noKey = true;
    await launch(tester, gateway);
    expect(
      find.text(
        'La tabla no tiene clave primaria; la edición está deshabilitada.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Insertar fila'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'actualiza solo campos elegidos y exige nombre exacto en producción',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway, production: true);
      await click(tester, find.byTooltip('Editar fila'));
      expect(find.text('Clave primaria: 1'), findsOneWidget);
      expect(find.text('Acción para id'), findsNothing);
      await choose(tester, 'nombre', 'Asignar valor');
      await tester.enterText(
        find.widgetWithText(TextField, 'Valor de nombre'),
        "O'Brien; DROP TABLE x",
      );
      await click(tester, find.text('Añadir a pendientes'));
      expect(gateway.calls.any((call) => call.$1 == 'tableTransaction'), false);
      await review(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la conexión'),
        'Produccion',
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirmar'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la conexión'),
        'Producción',
      );
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      final request = gateway.calls
          .singleWhere((call) => call.$1 == 'tableTransaction')
          .$2;
      expect(request['changes'], [
        {
          'kind': 'update',
          'values': {'nombre': "O'Brien; DROP TABLE x"},
          'primaryKey': {'id': 1},
        },
      ]);
      expect(request['confirmedWrite'], true);
      expect(request['productionConfirmation'], 'Producción');
      expect(request.containsKey('sql'), false);
      expect(find.text('Cambios pendientes (1/100)'), findsNothing);
    },
  );

  testWidgets('inserción distingue NULL y omisión de valor predeterminado', (
    tester,
  ) async {
    final gateway = TableGateway();
    await launch(tester, gateway);
    await click(tester, find.text('Insertar fila'));
    await choose(tester, 'nombre', 'Asignar NULL');
    await click(tester, find.text('Añadir a pendientes'));
    await review(tester);
    await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
    final request = gateway.calls
        .singleWhere((call) => call.$1 == 'tableTransaction')
        .$2;
    expect(request['changes'], [
      {
        'kind': 'insert',
        'values': {'nombre': null},
      },
    ]);
  });

  testWidgets(
    'eliminación se revisa, cancelar no escribe y fallo conserva cola',
    (tester) async {
      final gateway = TableGateway()..failCommit = true;
      await launch(tester, gateway);
      await click(tester, find.byTooltip('Preparar eliminación'));
      await review(tester);
      await click(tester, find.text('Cancelar'));
      expect(gateway.calls.any((call) => call.$1 == 'tableTransaction'), false);
      await review(tester);
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(find.text('Cambios pendientes (1/100)'), findsOneWidget);
      expect(find.text('Se revirtió la transacción.'), findsOneWidget);
      expect(
        gateway.calls
            .singleWhere((call) => call.$1 == 'tableTransaction')
            .$2['changes'],
        [
          {
            'kind': 'delete',
            'primaryKey': {'id': 1},
          },
        ],
      );
      await click(tester, find.text('Quitar cambio'));
      expect(find.text('Cambios pendientes (1/100)'), findsNothing);
    },
  );

  testWidgets('editor compacto con teclado conserva acceso a cancelar', (
    tester,
  ) async {
    final gateway = TableGateway();
    await launch(tester, gateway, size: const Size(360, 800));
    await click(tester, find.text('Insertar fila'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await choose(tester, 'nombre', 'Asignar valor');
    await tester.enterText(
      find.widgetWithText(TextField, 'Valor de nombre'),
      '',
    );
    await click(tester, find.text('Cancelar'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
    expect(gateway.calls.any((call) => call.$1 == 'tableTransaction'), false);
  });
}
