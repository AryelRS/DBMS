import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/relational/table_data_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class TableGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  bool noKey = false, failCommit = false;
  int rowCount = 1;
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
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map.of(arguments)));
    if (method == 'metadata') {
      if (arguments['kind'] == 'indexes') return indexes;
      if (arguments['kind'] == 'foreign-keys') return foreignKeys;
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
          'is_primary_key': false,
          'is_nullable': true,
        },
        {
          'name': 'monto',
          'data_type': 'numeric',
          'is_primary_key': false,
          'is_nullable': false,
        },
      ];
    }
    if (method == 'query') {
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
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Insertar fila'),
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
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Insertar fila'),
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
            .widget<ActionChip>(
              find.widgetWithText(ActionChip, 'Añadir filtro'),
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
      await click(tester, find.text('Añadir a pendientes'));
      await review(tester);
      await continueReview(tester);
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      final request = gateway.calls
          .singleWhere((call) => call.$1 == 'tableTransaction')
          .$2;
      // monto (NOT NULL sin predeterminado) ya arrancó en «Asignar valor», así
      // que también viaja, con el texto vacío inicial del formulario.
      expect(request['changes'], [
        {
          'kind': 'insert',
          'values': {'nombre': null, 'monto': ''},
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
            .widget<ActionChip>(
              find.widgetWithText(ActionChip, 'Añadir filtro'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '50'))
            .onSelected,
        isNull,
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
      expect(find.textContaining('nombre → public.otra.id'), findsOneWidget);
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

  testWidgets('editor de celda a 360 px conserva acceso a cancelar', (
    tester,
  ) async {
    final gateway = TableGateway();
    await launch(tester, gateway, size: const Size(360, 800));
    await click(tester, find.text('Original 0'));
    await click(tester, find.text('Editar valor'));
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
  });
}
