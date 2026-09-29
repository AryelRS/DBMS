import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/features/query/completion_bar.dart';
import 'package:dbms/features/query/query_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class CompletionGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  Json queryResult = const {
    'columns': ['id'],
    'rows': [
      [1],
    ],
    'has_more': false,
  };
  List<Json> tablesResult = const [
    {'name': 'clientes', 'table_type': 'TABLE'},
    {'name': 'pedidos', 'table_type': 'TABLE'},
  ];
  Map<String, List<Json>> columnsResult = const {};
  Json exportResult = const {
    'exportId': 'exp-1',
    'rows': 3,
    'truncated': false,
  };

  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, Map<String, dynamic>.from(arguments)));
    switch (method) {
      case 'query':
        return queryResult;
      case 'metadata':
        if (arguments['kind'] == 'tables') return tablesResult;
        if (arguments['kind'] == 'columns') {
          return columnsResult['${arguments['table']}'] ?? const <Json>[];
        }
        return const <Json>[];
      case 'exportQuery':
        return exportResult;
      default:
        return {'ok': true};
    }
  }
}

void main() {
  Future<Workspace> launch(
    WidgetTester tester,
    CompletionGateway gateway,
  ) async {
    tester.view.physicalSize = const Size(1100, 1100);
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

  group('barra de sugerencias', () {
    testWidgets(
      'tras FROM carga tablas del caché y el chip inserta el nombre completo',
      (tester) async {
        final gateway = CompletionGateway();
        await launch(tester, gateway);
        await tester.enterText(
          find.widgetWithText(TextField, 'Consulta SQL'),
          'SELECT * FROM cli',
        );
        await tester.pumpAndSettle();
        final metadataCalls = gateway.calls.where((c) => c.$1 == 'metadata');
        expect(metadataCalls, isNotEmpty);
        expect(metadataCalls.first.$2['kind'], 'tables');
        expect(metadataCalls.first.$2['connectionId'], 'one');

        final chip = find.widgetWithText(DbmsButton, 'clientes · Tabla');
        expect(chip, findsOneWidget);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(sqlController(tester).text, 'SELECT * FROM clientes');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'con teclado visible la barra queda encima y sin foco desaparece',
      (tester) async {
        final gateway = CompletionGateway();
        await launch(tester, gateway);
        tester.view.physicalSize = const Size(390, 700);
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(find.byType(CompletionBar), findsNothing);
        await tester.enterText(
          find.widgetWithText(TextField, 'Consulta SQL'),
          'SELECT * FROM cli',
        );
        await tester.pumpAndSettle();
        final chip = find.widgetWithText(DbmsButton, 'clientes · Tabla');
        expect(chip, findsOneWidget);
        expect(tester.getRect(chip).bottom, lessThanOrEqualTo(700 - 300));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(find.byType(CompletionBar), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('el interruptor desactiva las sugerencias', (tester) async {
      final gateway = CompletionGateway();
      await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT * FROM cli',
      );
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(DbmsButton, 'clientes · Tabla'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Desactivar sugerencias'));
      await tester.pumpAndSettle();
      expect(find.text('Sugerencias desactivadas'), findsOneWidget);
      expect(find.text('clientes · Tabla'), findsNothing);
    });

    testWidgets('sugiere columnas de una tabla referenciada sin calificador', (
      tester,
    ) async {
      final gateway = CompletionGateway()
        ..columnsResult = const {
          'clientes': [
            {'name': 'id', 'data_type': 'integer', 'is_primary_key': true},
            {'name': 'nombre', 'data_type': 'text'},
          ],
        };
      await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT * FROM clientes WHERE id',
      );
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(DbmsButton, 'id · integer · clave primaria'),
        findsOneWidget,
      );
    });

    testWidgets('el calificador de un alias sugiere solo sus columnas', (
      tester,
    ) async {
      final gateway = CompletionGateway()
        ..columnsResult = const {
          'clientes': [
            {'name': 'nombre', 'data_type': 'text'},
          ],
        };
      await launch(tester, gateway);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT c.no FROM clientes c',
      );
      final controller = sqlController(tester);
      final caret = controller.text.indexOf('no') + 2;
      controller.selection = TextSelection.collapsed(offset: caret);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(DbmsButton, 'nombre · text'), findsOneWidget);
      await tester.tap(find.widgetWithText(DbmsButton, 'nombre · text'));
      await tester.pumpAndSettle();
      expect(controller.text, 'SELECT c.nombre FROM clientes c');
    });
  });

  group('exportar todo el resultado', () {
    testWidgets(
      'no aparece hasta que hay un resultado de lectura de una sola sentencia',
      (tester) async {
        final gateway = CompletionGateway();
        await launch(tester, gateway);
        expect(
          find.widgetWithText(DbmsButton, 'Exportar todo el resultado'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'ejecuta exportQuery con la sentencia preparada y avisa que falta el canal nativo',
      (tester) async {
        // Sin registrar nada, un canal de plataforma inexistente se queda
        // esperando una respuesta que nunca llega (no hay motor nativo en
        // las pruebas) y `invokeMethod` no se resuelve. Se simula la
        // ausencia real del canal con una respuesta nula, que es lo que
        // dispara `MissingPluginException` de forma determinista.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler(
              'dev.aryel.dbms/files',
              (message) async => null,
            );
        final gateway = CompletionGateway();
        await launch(tester, gateway);
        await tester.enterText(
          find.widgetWithText(TextField, 'Consulta SQL'),
          'SELECT :x AS id',
        );
        // El campo de parámetros solo aparece expandido: el ExpansionTile
        // empieza colapsado.
        await tester.tap(find.byTooltip('Opciones de consulta'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Parámetros JSON'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Valores de parámetros'),
          '{"x": 1}',
        );
        await tester.tap(find.byTooltip('Cerrar opciones'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
        await tester.pumpAndSettle();

        final exportButton = find.widgetWithText(
          DbmsButton,
          'Exportar todo el resultado',
        );
        expect(exportButton, findsOneWidget);
        await tester.tap(exportButton);
        await tester.pumpAndSettle();

        expect(find.text('Exportar todo el resultado'), findsWidgets);
        await tester.tap(find.widgetWithText(FilledButton, 'Exportar'));
        // El diálogo de progreso tiene un LinearProgressIndicator
        // indeterminado: pumpAndSettle no terminaría mientras esté abierto.
        // Unos pump() acotados alcanzan para que la llamada asíncrona
        // (y la MissingPluginException del canal de archivos) se resuelvan
        // y el diálogo se cierre solo.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final exportCall = gateway.calls.singleWhere(
          (c) => c.$1 == 'exportQuery',
        );
        expect(exportCall.$2['connectionId'], 'one');
        expect(exportCall.$2['database'], 'demo');
        expect(exportCall.$2['sql'], 'SELECT ? AS id');
        expect(exportCall.$2['parameters'], [1]);
        expect(exportCall.$2['format'], 'csv');

        // Sin canal de archivos en la prueba, el diálogo captura la
        // MissingPluginException y lo comunica en vez de fallar.
        expect(
          find.textContaining(
            'La exportación completa requiere la aplicación Android',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
