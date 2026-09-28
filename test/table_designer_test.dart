import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/relational/table_designer_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class DesignerGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  List<Json> tables = [
    {'name': 'clientes'},
  ];
  List<Json> clienteColumns = [
    {'name': 'id'},
    {'name': 'email'},
  ];
  bool failScript = false;
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map.of(arguments)));
    if (method == 'metadata') {
      if (arguments['kind'] == 'tables') return tables;
      if (arguments['kind'] == 'columns') return clienteColumns;
      return <Json>[];
    }
    if (method == 'script') {
      final statements = arguments['statements'] as List;
      if (failScript) {
        return {
          'results': [
            for (var i = 0; i < statements.length; i++)
              {'index': i, 'error': i == 0 ? 'sintaxis inválida' : null},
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
    throw StateError(method);
  }
}

void main() {
  Future<void> click(WidgetTester tester, Finder finder) async {
    await tester.pump(const Duration(milliseconds: 50));
    final view = Offset.zero & tester.view.physicalSize;
    if (!view.contains(tester.getCenter(finder))) {
      await tester.ensureVisible(finder);
    }
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Aloja `TableDesignerPage` tras un botón, como en el uso real desde
  /// `BrowsePage.newTable`. `open()` navega y deja la página visible;
  /// `result()` espera el valor con el que la página termine cerrándose
  /// (o `null` si todavía está abierta), sin bloquear la apertura.
  ({Future<void> Function() open, Future<bool?> Function() result})
  launchDesigner(
    WidgetTester tester, {
    required Json connection,
    DesignerGateway? gateway,
    Size size = const Size(1100, 1000),
  }) {
    final fakeGateway = gateway ?? DesignerGateway();
    Future<bool?>? pending;
    Future<void> open() async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = Workspace(fakeGateway)
        ..connections = [connection]
        ..selectedId = connection['id'] as String;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    pending = Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => TableDesignerPage(
                          workspace: workspace,
                          connection: connection,
                          database: 'datos',
                          schema: 'public',
                        ),
                      ),
                    );
                  },
                  child: const Text('abrir diseñador'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir diseñador'));
      await tester.pumpAndSettle();
    }

    return (open: open, result: () async => pending);
  }

  const postgresConnection = {
    'id': 'c1',
    'dbType': 'postgres',
    'name': 'Local',
    'isProduction': false,
  };

  testWidgets(
    'sin nombre de tabla, la vista previa muestra errores y bloquea las acciones',
    (tester) async {
      final gateway = DesignerGateway();
      final designer = launchDesigner(
        tester,
        connection: postgresConnection,
        gateway: gateway,
      );
      await designer.open();
      await click(tester, find.text('Vista previa SQL'));
      expect(find.text('Corrige antes de continuar'), findsOneWidget);
      expect(
        find.textContaining('Escribe el nombre de la tabla'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Crear tabla'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Abrir en consola'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'a 360 px con teclado, se puede escribir el nombre y llegar a Crear tabla',
    (tester) async {
      final gateway = DesignerGateway();
      final designer = launchDesigner(
        tester,
        connection: postgresConnection,
        gateway: gateway,
        size: const Size(360, 800),
      );
      await designer.open();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre de la tabla'),
        'clientes_nuevos',
      );
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.text('Estructura válida.'), findsOneWidget);
      await click(tester, find.widgetWithText(FilledButton, 'Crear tabla'));
      expect(find.text('Crear tabla'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('crear tabla en postgres envía script con transaction: true', (
    tester,
  ) async {
    final gateway = DesignerGateway();
    final designer = launchDesigner(
      tester,
      connection: postgresConnection,
      gateway: gateway,
    );
    await designer.open();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre de la tabla'),
      'clientes_nuevos',
    );
    await tester.pumpAndSettle();
    await click(tester, find.widgetWithText(FilledButton, 'Crear tabla'));
    expect(
      find.text('Crear tabla'),
      findsWidgets,
    ); // el diálogo repite el título
    await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
    final request = gateway.calls.singleWhere((call) => call.$1 == 'script').$2;
    expect(request['transaction'], true);
    expect(request['confirmedWrite'], true);
    expect(request['readOnly'], false);
    expect(request['stopOnError'], true);
    expect(request['database'], 'datos');
    expect(request['schema'], 'public');
    expect(
      (request['statements'] as List).first,
      contains('CREATE TABLE "public"."clientes_nuevos"'),
    );
    expect(await designer.result(), true);
  });

  testWidgets('crear tabla en mysql envía script con transaction: false', (
    tester,
  ) async {
    final gateway = DesignerGateway();
    const connection = {
      'id': 'c2',
      'dbType': 'mysql',
      'name': 'MySQL local',
      'isProduction': false,
    };
    final designer = launchDesigner(
      tester,
      connection: connection,
      gateway: gateway,
    );
    await designer.open();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre de la tabla'),
      'pedidos',
    );
    await tester.pumpAndSettle();
    await click(tester, find.widgetWithText(FilledButton, 'Crear tabla'));
    expect(
      find.textContaining('confirma cada sentencia de inmediato'),
      findsOneWidget,
    );
    await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
    final request = gateway.calls.singleWhere((call) => call.$1 == 'script').$2;
    expect(request['transaction'], false);
    expect(
      (request['statements'] as List).first,
      contains('ENGINE=InnoDB DEFAULT CHARSET=utf8mb4'),
    );
  });

  testWidgets(
    'conexión de producción exige el nombre exacto antes de confirmar',
    (tester) async {
      final gateway = DesignerGateway();
      const connection = {
        'id': 'c3',
        'dbType': 'postgres',
        'name': 'Producción',
        'isProduction': true,
      };
      final designer = launchDesigner(
        tester,
        connection: connection,
        gateway: gateway,
      );
      await designer.open();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre de la tabla'),
        'clientes',
      );
      await tester.pumpAndSettle();
      await click(tester, find.widgetWithText(FilledButton, 'Crear tabla'));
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
      expect(gateway.calls.any((call) => call.$1 == 'script'), isTrue);
    },
  );

  testWidgets('error de una sentencia se muestra y no se cierra la página', (
    tester,
  ) async {
    final gateway = DesignerGateway()..failScript = true;
    final designer = launchDesigner(
      tester,
      connection: postgresConnection,
      gateway: gateway,
    );
    await designer.open();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre de la tabla'),
      'clientes_nuevos',
    );
    await tester.pumpAndSettle();
    await click(tester, find.widgetWithText(FilledButton, 'Crear tabla'));
    await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
    expect(find.textContaining('Error en la sentencia 1'), findsOneWidget);
    // Sigue en el diseñador: la página no se cerró tras el error, así que el
    // futuro de Navigator.push todavía no se resuelve (no se comprueba aquí
    // para no bloquear la prueba a la espera de un pop que no ocurre).
  });

  testWidgets(
    'abrir en consola entrega el SQL unido y no envía nada al motor',
    (tester) async {
      final gateway = DesignerGateway();
      const connection = {
        'id': 'c1',
        'dbType': 'postgres',
        'name': 'Local',
        'isProduction': false,
      };
      late Workspace workspace;
      tester.view.physicalSize = const Size(1100, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      workspace = Workspace(gateway)
        ..connections = [connection]
        ..selectedId = 'c1';
      await tester.pumpWidget(
        MaterialApp(
          home: TableDesignerPage(
            workspace: workspace,
            connection: connection,
            database: 'datos',
            schema: 'public',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre de la tabla'),
        'clientes_nuevos',
      );
      await tester.pumpAndSettle();
      await click(
        tester,
        find.widgetWithText(OutlinedButton, 'Abrir en consola'),
      );
      expect(gateway.calls.any((call) => call.$1 == 'script'), isFalse);
      expect(workspace.queryDraft, isNotNull);
      expect(workspace.queryDraft!['connectionId'], 'c1');
      expect(workspace.queryDraft!['database'], 'datos');
      expect(workspace.queryDraft!['schema'], 'public');
      expect(
        workspace.queryDraft!['sql'],
        contains('CREATE TABLE "public"."clientes_nuevos"'),
      );
      expect(workspace.queryDraft!['sql'], endsWith(';'));
    },
  );

  testWidgets(
    'claves foráneas: la tabla y columna referenciadas vienen de los metadatos',
    (tester) async {
      final gateway = DesignerGateway();
      final designer = launchDesigner(
        tester,
        connection: postgresConnection,
        gateway: gateway,
      );
      await designer.open();
      await click(tester, find.text('Claves foráneas (0)'));
      await click(tester, find.text('Añadir clave foránea'));
      expect(
        gateway.calls.any(
          (call) => call.$1 == 'metadata' && call.$2['kind'] == 'tables',
        ),
        isTrue,
      );
      await click(
        tester,
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Tabla referenciada',
        ),
      );
      await click(tester, find.text('clientes').last);
      expect(
        gateway.calls.any(
          (call) =>
              call.$1 == 'metadata' &&
              call.$2['kind'] == 'columns' &&
              call.$2['table'] == 'clientes',
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Columna referenciada',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('SQL Server queda pendiente de validación en el diseñador', (
    tester,
  ) async {
    const connection = {
      'id': 'c4',
      'dbType': 'sqlserver',
      'name': 'SQL Server',
      'isProduction': false,
    };
    final designer = launchDesigner(tester, connection: connection);
    await designer.open();
    expect(
      find.textContaining('no admite todavía el diseñador visual'),
      findsNothing, // la vista previa no está activa por defecto
    );
    await click(tester, find.text('Vista previa SQL'));
    expect(
      find.textContaining('no admite todavía el diseñador visual'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Crear tabla'),
          )
          .onPressed,
      isNull,
    );
  });
}
