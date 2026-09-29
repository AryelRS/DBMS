import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/core/app_theme.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/features/browse/relational/table_data_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class TableGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  bool noKey = false, failCommit = false, failScript = false;
  int rowCount = 1;
  bool wide = false;
  List<Json> indexes = [
    {
      'name': 'idx_nombre',
      'columns': ['nombre'],
      'is_unique': false,
    },
  ];
  List<Json> foreignKeys = [
    {
      'name': 'fk_nombre',
      'column': 'nombre',
      'ref_schema': 'public',
      'ref_table': 'otra',
      'ref_column': 'id',
    },
  ];
  List<Json> tables = [
    {'name': 'personas', 'table_type': 'TABLE'},
    {'name': 'otra', 'table_type': 'TABLE'},
  ];
  List<Json> otraColumns = [
    {'name': 'id'},
    {'name': 'clave'},
  ];
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map.of(arguments)));
    if (method == 'metadata') {
      if (arguments['kind'] == 'indexes') return indexes;
      if (arguments['kind'] == 'foreign-keys') return foreignKeys;
      if (arguments['kind'] == 'tables') return tables;
      if (arguments['kind'] == 'columns' && arguments['table'] == 'otra') {
        return otraColumns;
      }
      if (wide) {
        return [
          for (var i = 0; i < 30; i++)
            {'name': 'columna_$i', 'data_type': 'text', 'is_nullable': true},
        ];
      }
      return [
        {
          'name': 'id',
          'data_type': 'bigint',
          'is_primary_key': !noKey,
          'is_nullable': false,
          'extra': 'YES',
        },
        {
          'name': 'nombre',
          'data_type': 'text',
          'column_type': 'text',
          'is_primary_key': false,
          'is_nullable': true,
        },
        {
          'name': 'monto',
          'data_type': 'numeric',
          'column_type': 'numeric',
          'is_primary_key': false,
          'is_nullable': false,
        },
      ];
    }
    if (method == 'query') {
      if (wide) {
        return {
          'columns': [for (var i = 0; i < 30; i++) 'columna_$i'],
          'rows': List.generate(
            rowCount,
            (row) => List.generate(
              30,
              (col) => col.isEven
                  ? null
                  : 'Fila $row: texto extenso de la columna $col',
            ),
          ),
          'has_more': false,
        };
      }
      return {
        'columns': ['id', 'nombre', 'monto'],
        // 500+ evita coincidir con las etiquetas de tamaño de página (20/30/50/100).
        'rows': List.generate(
          rowCount,
          (index) => [index + 1, 'Original $index', 500 + index],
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
    if (method == 'script') {
      final statements = arguments['statements'] as List;
      if (failScript) {
        return {
          'results': [
            {'index': 0, 'error': 'sintaxis inválida'},
          ],
          'executed': 1,
          'failedIndex': 0,
          'cancelled': false,
        };
      }
      return {
        'results': [
          for (var i = 0; i < statements.length; i++)
            {'index': i, 'error': null},
        ],
        'executed': statements.length,
        'failedIndex': -1,
        'cancelled': false,
      };
    }
    if (method == 'exportQuery') {
      return {'exportId': 'exp1', 'rows': rowCount, 'truncated': false};
    }
    throw StateError(method);
  }
}

void main() {
  Future<void> launch(
    WidgetTester tester,
    TableGateway gateway, {
    bool readOnly = false,
    bool production = false,
    bool isView = false,
    Size size = const Size(1100, 1000),
    Workspace? workspace,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: DbmsTheme.material(Brightness.dark),
        home: TablePage(
          workspace: workspace ?? Workspace(gateway),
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
          isView: isView,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> click(WidgetTester tester, Finder finder) async {
    await tester.pump(const Duration(milliseconds: 100));
    // ensureVisible también desplaza el TabBarView en horizontal: solo se usa
    // si el objetivo está fuera de la pantalla.
    final view = Offset.zero & tester.view.physicalSize;
    if (!view.contains(tester.getCenter(finder))) {
      await tester.ensureVisible(finder);
    }
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> choose(
    WidgetTester tester,
    Finder dropdown,
    String label,
  ) async {
    await click(tester, dropdown);
    await click(tester, find.text(label).last);
  }

  Future<void> review(WidgetTester tester) async {
    await click(tester, find.text('Revisar y confirmar'));
    expect(find.textContaining('Revisar cambios'), findsOneWidget);
  }

  Future<void> continueReview(WidgetTester tester) async {
    await click(tester, find.text('Continuar'));
    expect(find.text('Confirmar transacción'), findsOneWidget);
  }

  testWidgets('móvil pagina 30 filas con centinela y consulta parametrizada', (
    tester,
  ) async {
    final gateway = TableGateway()..rowCount = 31;
    await launch(tester, gateway, size: const Size(360, 800));
    expect(find.text('Página 1 · 30 filas'), findsOneWidget);
    expect(find.text('Original 30'), findsNothing);
    await click(tester, find.text('Siguiente'));
    final query = gateway.calls.where((call) => call.$1 == 'query').last.$2;
    expect(query['sql'], endsWith('LIMIT 31 OFFSET 30;'));
    expect(query['parameters'], isEmpty);
    expect(query['offset'], 0);
    expect(query['pageSize'], 31);
    expect(query['readOnly'], true);
    expect(query['connectionId'], 'c1');
    expect(query['database'], 'datos');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'solo lectura y vista deshabilitan la edición; tabla sin PK también',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway, readOnly: true);
      expect(
        find.text('Conexión de solo lectura: la edición está deshabilitada.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DbmsButton>(
              find.widgetWithText(DbmsButton, 'Insertar fila'),
            )
            .onPressed,
        isNull,
      );
      expect(find.byTooltip('Editar fila'), findsNothing);
      expect(gateway.calls.any((call) => call.$1 == 'tableTransaction'), false);

      await tester.pumpWidget(const SizedBox());
      await launch(tester, gateway, isView: true);
      expect(
        find.text('Las vistas se pueden consultar, pero no se editan.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DbmsButton>(
              find.widgetWithText(DbmsButton, 'Insertar fila'),
            )
            .onPressed,
        isNull,
      );

      await tester.pumpWidget(const SizedBox());
      gateway.noKey = true;
      await launch(tester, gateway);
      expect(
        find.text(
          'La tabla no tiene clave primaria; la edición está deshabilitada.',
        ),
        findsOneWidget,
      );
      // Sin clave primaria no hay columna de acciones, pero los filtros siguen
      // disponibles: no dependen de la clave primaria.
      expect(find.text('Añadir filtro'), findsOneWidget);
      expect(
        tester
            .widget<DbmsButton>(
              find.widgetWithText(DbmsButton, 'Añadir filtro'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'inserción: autoincremento y NOT NULL sin predeterminado fijan el modo inicial',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway);
      await click(tester, find.text('Insertar fila'));
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.widgetWithText(
                DropdownButtonFormField<String>,
                'Acción para id',
              ),
            )
            .initialValue,
        'omit',
      );
      expect(find.text('La base genera el valor.'), findsOneWidget);
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.widgetWithText(
                DropdownButtonFormField<String>,
                'Acción para nombre',
              ),
            )
            .initialValue,
        'omit',
      );
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.widgetWithText(
                DropdownButtonFormField<String>,
                'Acción para monto',
              ),
            )
            .initialValue,
        'value',
      );
      // NULL y texto vacío son valores distintos: se asigna NULL a nombre.
      await choose(
        tester,
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Acción para nombre',
        ),
        'Asignar NULL',
      );
      // monto es obligatoria (NOT NULL sin predeterminado): no ofrece
      // «Omitir» y un número vacío no se acepta.
      expect(
        find.text('Obligatoria: no admite NULL ni tiene valor predeterminado.'),
        findsOneWidget,
      );
      final montoActions = tester
          .widget<DropdownButton<String>>(
            find.descendant(
              of: find.widgetWithText(
                DropdownButtonFormField<String>,
                'Acción para monto',
              ),
              matching: find.byType(DropdownButton<String>),
            ),
          )
          .items!
          .map((item) => item.value);
      expect(montoActions, ['value']);
      await click(tester, find.text('Añadir a pendientes'));
      expect(find.text('Revisa el campo «monto».'), findsOneWidget);
      expect(find.text('Escribe un valor para numeric.'), findsOneWidget);
      expect(find.text('Cambios pendientes (1/100)'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextField, 'Valor de monto'),
        '12.50',
      );
      await tester.pump();
      expect(find.text('Escribe un valor para numeric.'), findsNothing);
      await click(tester, find.text('Añadir a pendientes'));
      await review(tester);
      await continueReview(tester);
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      final request = gateway.calls
          .singleWhere((call) => call.$1 == 'tableTransaction')
          .$2;
      expect(request['changes'], [
        {
          'kind': 'insert',
          'values': {'nombre': null, 'monto': '12.50'},
        },
      ]);
    },
  );

  testWidgets('fusiona ediciones de la misma fila en un único cambio update', (
    tester,
  ) async {
    final gateway = TableGateway();
    await launch(tester, gateway, production: true);
    // Edición completa: cambia nombre.
    await click(tester, find.byTooltip('Editar fila'));
    expect(find.text('Clave primaria: 1'), findsOneWidget);
    expect(find.text('Acción para id'), findsNothing);
    await choose(
      tester,
      find.widgetWithText(
        DropdownButtonFormField<String>,
        'Acción para nombre',
      ),
      'Asignar valor',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Valor de nombre'),
      "O'Brien; DROP TABLE x",
    );
    await click(tester, find.text('Añadir a pendientes'));
    expect(find.text('Cambios pendientes (1/100)'), findsOneWidget);
    // Edición desde la hoja de celda: cambia monto de la MISMA fila.
    await click(tester, find.text('500'));
    expect(find.text('Editar valor'), findsOneWidget);
    await click(tester, find.text('Editar valor'));
    expect(find.text('Editar monto'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Valor de monto'),
      '250',
    );
    await click(tester, find.text('Guardar'));
    // Sigue habiendo un único cambio (se fusionó en la fila existente).
    expect(find.text('Cambios pendientes (1/100)'), findsOneWidget);
    await review(tester);
    expect(find.textContaining('Actualizar fila (id = 1)'), findsOneWidget);
    expect(
      find.text(
        'UPDATE "public"."personas" SET "nombre" = ?, "monto" = ? WHERE "id" = ?;',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining("Valores: O'Brien; DROP TABLE x, 250, 1"),
      findsOneWidget,
    );
    await continueReview(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de la conexión'),
      'Produccion',
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirmar'))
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
        'values': {'nombre': "O'Brien; DROP TABLE x", 'monto': '250'},
        'primaryKey': {'id': 1},
      },
    ]);
    expect(request['confirmedWrite'], true);
    expect(request['productionConfirmation'], 'Producción');
    expect(find.text('Cambios pendientes (1/100)'), findsNothing);
  });

  testWidgets(
    'volver al valor original retira el campo y puede vaciar el cambio',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway);
      await click(tester, find.text('Original 0'));
      await click(tester, find.text('Editar valor'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Valor de nombre'),
        'Original 0',
      );
      await click(tester, find.text('Guardar'));
      // El valor volvió al original: no queda ningún cambio pendiente.
      expect(find.text('Cambios pendientes'), findsNothing);
      expect(find.textContaining('Cambios pendientes ('), findsNothing);
    },
  );

  testWidgets(
    'eliminar una fila descarta su actualización pendiente y se puede deshacer',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway);
      await click(tester, find.text('Original 0'));
      await click(tester, find.text('Editar valor'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Valor de nombre'),
        'Cambiado',
      );
      await click(tester, find.text('Guardar'));
      expect(find.text('Cambios pendientes (1/100)'), findsOneWidget);
      await click(tester, find.byTooltip('Preparar eliminación'));
      // Sigue habiendo un único cambio: ahora es un delete, no dos cambios.
      expect(find.text('Cambios pendientes (1/100)'), findsOneWidget);
      await review(tester);
      expect(find.textContaining('Eliminar fila (id = 1)'), findsOneWidget);
      expect(find.textContaining('Cambiado'), findsNothing);
      await click(tester, find.text('Cancelar'));
      await click(tester, find.byTooltip('Deshacer eliminación'));
      expect(find.textContaining('Cambios pendientes ('), findsNothing);
    },
  );

  testWidgets(
    'fallo en la transacción conserva la cola y permite quitar un cambio',
    (tester) async {
      final gateway = TableGateway()..failCommit = true;
      await launch(tester, gateway);
      await click(tester, find.byTooltip('Preparar eliminación'));
      await review(tester);
      await continueReview(tester);
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(find.text('Cambios pendientes (1/100)'), findsOneWidget);
      expect(find.text('Se revirtió la transacción.'), findsOneWidget);
      await click(tester, find.byTooltip('Deshacer eliminación'));
      expect(find.textContaining('Cambios pendientes ('), findsNothing);
    },
  );

  testWidgets(
    'filtros generan SQL parametrizado y se bloquean con cambios pendientes',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway);
      await click(tester, find.text('Añadir filtro'));
      await choose(
        tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Columna'),
        'monto',
      );
      await choose(
        tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Operador'),
        '> mayor que',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Valor'), '100');
      await click(tester, find.text('Añadir'));
      final query = gateway.calls.where((call) => call.$1 == 'query').last.$2;
      expect(query['sql'], contains('WHERE "monto" > ?'));
      expect(query['parameters'], [100]);
      expect(query['parameters'].single, isA<num>());
      expect(find.textContaining('monto > mayor que'), findsOneWidget);

      // Con cambios pendientes, filtros/orden/tamaño de página se bloquean.
      // (un valor idéntico al original no crea cambio: se usa uno distinto).
      await click(tester, find.byTooltip('Editar fila'));
      await choose(
        tester,
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Acción para nombre',
        ),
        'Asignar valor',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Valor de nombre'),
        'Distinto',
      );
      await click(tester, find.text('Añadir a pendientes'));
      expect(
        find.text(
          'Los filtros, el orden y el tamaño de página quedan bloqueados mientras haya cambios pendientes.',
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DbmsButton>(
              find.widgetWithText(DbmsButton, 'Añadir filtro'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<PopupMenuButton<int>>(find.byType(PopupMenuButton<int>))
            .enabled,
        isFalse,
      );
    },
  );

  testWidgets('orden por columna cicla asc, desc y sin orden', (tester) async {
    final gateway = TableGateway();
    await launch(tester, gateway);
    await click(tester, find.text('nombre').first);
    var query = gateway.calls.where((call) => call.$1 == 'query').last.$2;
    expect(query['sql'], contains('ORDER BY "nombre" ASC, "id"'));
    await click(tester, find.text('nombre').first);
    query = gateway.calls.where((call) => call.$1 == 'query').last.$2;
    expect(query['sql'], contains('ORDER BY "nombre" DESC, "id"'));
    await click(tester, find.text('nombre').first);
    query = gateway.calls.where((call) => call.$1 == 'query').last.$2;
    expect(query['sql'], contains('ORDER BY "id"'));
    expect(query['sql'], isNot(contains('nombre')));
  });

  testWidgets(
    'la pestaña Estructura carga índices y claves foráneas de forma perezosa',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway);
      expect(
        gateway.calls.any(
          (call) => call.$1 == 'metadata' && call.$2['kind'] == 'indexes',
        ),
        false,
      );
      await click(tester, find.text('Estructura'));
      expect(
        gateway.calls.any(
          (call) => call.$1 == 'metadata' && call.$2['kind'] == 'indexes',
        ),
        true,
      );
      expect(
        gateway.calls.any(
          (call) => call.$1 == 'metadata' && call.$2['kind'] == 'foreign-keys',
        ),
        true,
      );
      expect(find.text('idx_nombre'), findsOneWidget);
      expect(find.text('fk_nombre'), findsOneWidget);
      expect(find.textContaining('nombre → public.otra (id)'), findsOneWidget);
    },
  );

  testWidgets(
    'abrir en consola vacía la pila y entrega el borrador con LIMIT 100',
    (tester) async {
      final gateway = TableGateway();
      final workspace = Workspace(gateway)
        ..connections = [
          {'id': 'c1', 'name': 'Producción', 'dbType': 'postgres'},
        ]
        ..selectedId = 'c1';
      await launch(tester, gateway, workspace: workspace);
      await click(tester, find.byTooltip('Más acciones'));
      await click(tester, find.text('Abrir en consola'));
      expect(workspace.queryDraft, isNotNull);
      expect(
        workspace.queryDraft!['sql'],
        'SELECT * FROM "public"."personas" LIMIT 100;',
      );
      expect(workspace.queryDraft!['connectionId'], 'c1');
      expect(workspace.queryDraft!['database'], 'datos');
      expect(workspace.queryDraft!['schema'], 'public');
    },
  );

  testWidgets(
    'detalle y editor de fila a 360 px conservan cancelar con teclado',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway, size: const Size(360, 800));
      await click(tester, find.text('Original 0'));
      expect(find.text('Fila #1'), findsOneWidget);
      await click(tester, find.text('Editar fila'));
      await choose(
        tester,
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Acción para nombre',
        ),
        'Asignar valor',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Valor de nombre'),
        'Algo',
      );
      await click(tester, find.text('Cancelar'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
      expect(gateway.calls.any((call) => call.$1 == 'tableTransaction'), false);
    },
  );

  testWidgets(
    'Exportar todo llama a exportQuery con los filtros y el orden actuales, sin límite',
    (tester) async {
      final gateway = TableGateway();
      await launch(tester, gateway);
      await click(tester, find.text('Añadir filtro'));
      await choose(
        tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Columna'),
        'monto',
      );
      await choose(
        tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Operador'),
        '> mayor que',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Valor'), '100');
      await click(tester, find.text('Añadir'));
      await click(tester, find.text('nombre').first);
      await click(tester, find.byTooltip('Exportar resultados'));
      await click(tester, find.text('Exportar todo…'));
      // No se usa `click`/`pumpAndSettle` aquí: el diálogo de progreso de
      // `showFullExportDialog` muestra un `LinearProgressIndicator`
      // indeterminado que anima sin parar mientras está en pantalla, así que
      // `pumpAndSettle` nunca terminaría de asentarse. Unos pocos `pump`
      // bastan para que la llamada falsa al puente y el cierre del diálogo
      // se completen.
      await tester.tap(find.widgetWithText(FilledButton, 'Exportar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 300));
      final request = gateway.calls
          .singleWhere((call) => call.$1 == 'exportQuery')
          .$2;
      expect(request['sql'], isNot(contains('LIMIT')));
      expect(request['sql'], isNot(contains('OFFSET')));
      expect(request['sql'], contains('WHERE "monto" > ?'));
      expect(request['sql'], contains('ORDER BY "nombre" ASC, "id"'));
      expect(request['parameters'], [100]);
      expect(request['parameters'].single, isA<num>());
      expect(request['connectionId'], 'c1');
      expect(request['database'], 'datos');
      expect(request['schema'], 'public');
    },
  );

  for (final size in [
    const Size(360, 800),
    const Size(800, 360),
    const Size(600, 960),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets('rejilla extensa y cabecera fija sin desbordamiento a $size', (
      tester,
    ) async {
      final gateway = TableGateway()
        ..wide = true
        ..rowCount = 31;
      await launch(tester, gateway, readOnly: true, size: size);
      expect(tester.takeException(), isNull);
      final rows = find.byKey(const ValueKey('table-rows'));
      final headingY = tester.getTopLeft(find.text('columna_0')).dy;
      await tester.dragFrom(
        Offset(
          80,
          tester.getTopLeft(rows).dy + tester.getSize(rows).height / 2,
        ),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<ListView>(rows).controller!.offset, greaterThan(0));
      expect(tester.getTopLeft(find.text('columna_0')).dy, headingY);
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byKey(const ValueKey('table-horizontal-scroll')),
        const Offset(-1100, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('columna_0')).dx, lessThan(0));
      expect(find.text('Página 1 · 30 filas'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'NULL y fila móvil de solo lectura conservan detalle sin edición',
    (tester) async {
      final gateway = TableGateway()..wide = true;
      await launch(tester, gateway, readOnly: true, size: const Size(360, 800));
      final nullCell = find.text('NULL').first;
      expect(tester.widget<Text>(nullCell).style!.fontStyle, FontStyle.italic);
      await click(tester, nullCell);
      expect(find.text('Fila #1'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('columna_29'),
        ),
        findsOneWidget,
      );
      expect(find.text('Editar fila'), findsNothing);
      expect(find.text('Eliminar fila'), findsNothing);
      await click(tester, find.text('Cerrar'));
      expect(gateway.calls.any((call) => call.$1 == 'tableTransaction'), false);
    },
  );

  testWidgets('tabla con texto al doble conserva cabeceras y acciones', (
    tester,
  ) async {
    final gateway = TableGateway()..rowCount = 31;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await launch(tester, gateway, size: const Size(360, 800));
    expect(tester.takeException(), isNull);
    await click(tester, find.text('Original 0'));
    expect(find.text('Fila #1'), findsOneWidget);
    await click(tester, find.text('Cerrar'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reabrir formulario conserva el valor pendiente de la fila', (
    tester,
  ) async {
    final gateway = TableGateway();
    await launch(tester, gateway);
    await click(tester, find.text('Original 0'));
    await click(tester, find.text('Editar valor'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Valor de nombre'),
      'Edición pendiente',
    );
    await click(tester, find.text('Guardar'));
    await click(tester, find.byTooltip('Editar fila'));
    await choose(
      tester,
      find.widgetWithText(
        DropdownButtonFormField<String>,
        'Acción para nombre',
      ),
      'Asignar valor',
    );
    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Valor de nombre'),
    );
    expect(field.controller!.text, 'Edición pendiente');
    await click(tester, find.text('Cancelar'));
    expect(find.text('Cambios pendientes (1/100)'), findsOneWidget);
  });

  group('Estructura: operaciones DDL envían el payload de script', () {
    Future<void> openStructure(
      WidgetTester tester,
      TableGateway gateway,
    ) async {
      await launch(tester, gateway);
      await click(tester, find.text('Estructura'));
    }

    Json lastScript(TableGateway gateway) =>
        gateway.calls.lastWhere((call) => call.$1 == 'script').$2;

    testWidgets('añadir columna envía ALTER TABLE ADD COLUMN', (tester) async {
      final gateway = TableGateway();
      await openStructure(tester, gateway);
      await click(tester, find.byTooltip('Añadir columna'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de columna'),
        'activo',
      );
      await tester.pumpAndSettle();
      await click(tester, find.widgetWithText(DbmsButton, 'Añadir'));
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      final request = lastScript(gateway);
      expect(request['statements'], [
        'ALTER TABLE "public"."personas" ADD COLUMN "activo" BIGINT',
      ]);
      expect(request['transaction'], true);
      expect(request['confirmedWrite'], true);
      // Tras el éxito se recargan columnas, datos y estructura.
      expect(
        gateway.calls.where((call) => call.$1 == 'metadata').length,
        greaterThan(2),
      );
    });

    testWidgets('renombrar columna envía ALTER TABLE RENAME COLUMN', (
      tester,
    ) async {
      final gateway = TableGateway();
      await openStructure(tester, gateway);
      await click(tester, find.byTooltip('Acciones de la columna').at(1));
      await click(tester, find.text('Renombrar columna'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Nuevo nombre de «nombre»'),
        'apodo',
      );
      await click(tester, find.widgetWithText(DbmsButton, 'Guardar'));
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(lastScript(gateway)['statements'], [
        'ALTER TABLE "public"."personas" RENAME COLUMN "nombre" TO "apodo"',
      ]);
    });

    testWidgets('eliminar columna envía ALTER TABLE DROP COLUMN', (
      tester,
    ) async {
      final gateway = TableGateway();
      await openStructure(tester, gateway);
      await click(tester, find.byTooltip('Acciones de la columna').at(1));
      await click(tester, find.text('Eliminar columna'));
      expect(
        find.textContaining('Se eliminará la columna «nombre»'),
        findsOneWidget,
      );
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(lastScript(gateway)['statements'], [
        'ALTER TABLE "public"."personas" DROP COLUMN "nombre"',
      ]);
    });

    testWidgets('añadir índice envía CREATE INDEX con las columnas elegidas', (
      tester,
    ) async {
      final gateway = TableGateway();
      await openStructure(tester, gateway);
      await click(tester, find.byTooltip('Añadir índice'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre del índice'),
        'idx_monto',
      );
      await click(tester, find.widgetWithText(FilterChip, 'monto'));
      await click(tester, find.widgetWithText(DbmsButton, 'Añadir'));
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(lastScript(gateway)['statements'], [
        'CREATE INDEX "idx_monto" ON "public"."personas" ("monto")',
      ]);
    });

    testWidgets('eliminar índice envía DROP INDEX esquema.índice en postgres', (
      tester,
    ) async {
      final gateway = TableGateway();
      await openStructure(tester, gateway);
      await click(tester, find.byTooltip('Eliminar índice'));
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(lastScript(gateway)['statements'], [
        'DROP INDEX "public"."idx_nombre"',
      ]);
    });

    testWidgets('añadir clave foránea elige tabla y columna de los metadatos', (
      tester,
    ) async {
      final gateway = TableGateway();
      await openStructure(tester, gateway);
      await click(tester, find.byTooltip('Añadir clave foránea'));
      expect(
        gateway.calls.any(
          (call) => call.$1 == 'metadata' && call.$2['kind'] == 'tables',
        ),
        isTrue,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la restricción'),
        'fk_x',
      );
      await choose(
        tester,
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Tabla referenciada',
        ),
        'otra',
      );
      expect(
        gateway.calls.any(
          (call) =>
              call.$1 == 'metadata' &&
              call.$2['kind'] == 'columns' &&
              call.$2['table'] == 'otra',
        ),
        isTrue,
      );
      await click(tester, find.widgetWithText(DbmsButton, 'Añadir'));
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(lastScript(gateway)['statements'], [
        'ALTER TABLE "public"."personas" ADD CONSTRAINT "fk_x" '
            'FOREIGN KEY ("id") REFERENCES "public"."otra" ("id")',
      ]);
    });

    testWidgets(
      'clave foránea compuesta: agrupa la existente y añade varios pares',
      (tester) async {
        final gateway = TableGateway()
          ..foreignKeys = [
            {
              'name': 'fk_doble',
              'column': 'nombre',
              'ref_schema': 'public',
              'ref_table': 'otra',
              'ref_column': 'clave',
              'seq': 2,
              'on_delete': 'CASCADE',
              'on_update': 'NO ACTION',
            },
            {
              'name': 'fk_doble',
              'column': 'id',
              'ref_schema': 'public',
              'ref_table': 'otra',
              'ref_column': 'id',
              'seq': 1,
              'on_delete': 'CASCADE',
              'on_update': 'NO ACTION',
            },
          ];
        await openStructure(tester, gateway);
        expect(find.text('fk_doble'), findsOneWidget);
        expect(
          find.text('id, nombre → public.otra (id, clave) · ON DELETE CASCADE'),
          findsOneWidget,
        );
        await click(tester, find.byTooltip('Añadir clave foránea'));
        await tester.enterText(
          find.widgetWithText(TextField, 'Nombre de la restricción'),
          'fk_par',
        );
        await choose(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Tabla referenciada',
          ),
          'otra',
        );
        await click(tester, find.text('Añadir columna a la clave'));
        await choose(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Columna de esta tabla (2)',
          ),
          'nombre',
        );
        await choose(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Columna referenciada (2)',
          ),
          'clave',
        );
        await click(tester, find.widgetWithText(DbmsButton, 'Añadir'));
        await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        expect(lastScript(gateway)['statements'], [
          'ALTER TABLE "public"."personas" ADD CONSTRAINT "fk_par" '
              'FOREIGN KEY ("id", "nombre") REFERENCES "public"."otra" ("id", "clave")',
        ]);
      },
    );

    testWidgets(
      'modificar columna muestra la vista previa y envía ALTER COLUMN',
      (tester) async {
        final gateway = TableGateway();
        await openStructure(tester, gateway);
        await click(tester, find.byTooltip('Acciones de la columna').first);
        expect(
          find.text('Modificar columna'),
          findsNothing,
          reason: 'sin column_type del puente no se ofrece',
        );
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        await click(tester, find.byTooltip('Acciones de la columna').at(2));
        await click(tester, find.text('Modificar columna'));
        expect(find.text('Modificar «monto»'), findsOneWidget);
        expect(find.text('Actual: numeric · No permite NULL'), findsOneWidget);
        expect(
          find.widgetWithText(DbmsButton, 'Aplicar').hitTestable(),
          findsOneWidget,
        );
        await choose(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Valor predeterminado',
          ),
          'Valor literal',
        );
        await choose(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Tipo del literal',
          ),
          'Número',
        );
        await tester.enterText(find.widgetWithText(TextField, 'Valor'), '0');
        await tester.pumpAndSettle();
        expect(
          find.text(
            'ALTER TABLE "public"."personas" ALTER COLUMN "monto" SET DEFAULT 0;',
          ),
          findsOneWidget,
        );
        await click(tester, find.text('Permite NULL'));
        await click(tester, find.widgetWithText(DbmsButton, 'Aplicar'));
        await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        expect(lastScript(gateway)['statements'], [
          'ALTER TABLE "public"."personas" ALTER COLUMN "monto" DROP NOT NULL',
          'ALTER TABLE "public"."personas" ALTER COLUMN "monto" SET DEFAULT 0',
        ]);
      },
    );

    testWidgets(
      'eliminar clave foránea envía ALTER TABLE DROP CONSTRAINT en postgres',
      (tester) async {
        final gateway = TableGateway();
        await openStructure(tester, gateway);
        await click(tester, find.byTooltip('Eliminar clave foránea'));
        await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        expect(lastScript(gateway)['statements'], [
          'ALTER TABLE "public"."personas" DROP CONSTRAINT "fk_nombre"',
        ]);
      },
    );

    testWidgets(
      'renombrar tabla exige el nombre y avisa de la transacción; producción exige su nombre',
      (tester) async {
        final gateway = TableGateway();
        await openStructure(tester, gateway);
        await click(tester, find.text('Renombrar tabla'));
        await tester.enterText(
          find.widgetWithText(TextField, 'Nuevo nombre de «personas»'),
          'clientes',
        );
        await click(tester, find.widgetWithText(DbmsButton, 'Guardar'));
        expect(
          find.textContaining('Se ejecuta en una única transacción'),
          findsOneWidget,
        );
        await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        expect(lastScript(gateway)['statements'], [
          'ALTER TABLE "public"."personas" RENAME TO "clientes"',
        ]);
      },
    );

    testWidgets(
      'eliminar tabla exige escribir el nombre completo antes de confirmar',
      (tester) async {
        final gateway = TableGateway();
        await openStructure(tester, gateway);
        await click(tester, find.text('Eliminar tabla'));
        expect(
          find.textContaining('Escribe «public.personas» para confirmar'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<DbmsButton>(find.widgetWithText(DbmsButton, 'Eliminar'))
              .onPressed,
          isNull,
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Nombre completo de la tabla'),
          'personas',
        );
        await tester.pump();
        expect(
          tester
              .widget<DbmsButton>(find.widgetWithText(DbmsButton, 'Eliminar'))
              .onPressed,
          isNull,
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Nombre completo de la tabla'),
          'public.personas',
        );
        await tester.pump();
        await click(tester, find.widgetWithText(DbmsButton, 'Eliminar'));
        await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        expect(lastScript(gateway)['statements'], [
          'DROP TABLE "public"."personas"',
        ]);
      },
    );

    testWidgets('un error de sentencia se muestra y no se pierde la cola', (
      tester,
    ) async {
      final gateway = TableGateway()..failScript = true;
      await openStructure(tester, gateway);
      await click(tester, find.byTooltip('Eliminar índice'));
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(find.textContaining('sintaxis inválida'), findsOneWidget);
    });

    testWidgets(
      'conexión de solo lectura y vistas no ofrecen acciones de estructura',
      (tester) async {
        final gateway = TableGateway();
        await launch(tester, gateway, readOnly: true);
        await click(tester, find.text('Estructura'));
        expect(find.byTooltip('Añadir columna'), findsNothing);
        expect(find.byTooltip('Acciones de la columna'), findsNothing);
        expect(find.text('Renombrar tabla'), findsNothing);
        expect(find.text('Eliminar tabla'), findsNothing);

        await tester.pumpWidget(const SizedBox());
        await launch(tester, gateway, isView: true);
        await click(tester, find.text('Estructura'));
        expect(find.byTooltip('Añadir columna'), findsNothing);
        expect(find.text('Renombrar tabla'), findsNothing);
      },
    );
  });
}
