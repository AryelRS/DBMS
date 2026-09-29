import 'package:dbms/core/app_theme.dart';
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/query/query_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Gateway implements DatabaseGateway {
  final queries = <Json>[];
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    if (method == 'query') {
      queries.add(Map.of(arguments));
      return {
        'columns': ['id', 'nombre', 'correo'],
        'rows': [
          [42, 'Alejandro', null],
        ],
        'has_more': false,
      };
    }
    if (method == 'metadata') return <Json>[];
    return {'ok': true};
  }
}

void main() {
  Future<_Gateway> launch(
    WidgetTester tester,
    Size size, {
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _Gateway();
    final workspace = Workspace(gateway)
      ..selectedId = 'one'
      ..connections = [
        {
          'id': 'one',
          'name': 'Desarrollo',
          'dbType': 'postgres',
          'database': 'demo',
          'readOnly': true,
        },
      ];
    await tester.pumpWidget(
      MaterialApp(
        theme: DbmsTheme.material(Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(body: QueryPage(workspace: workspace)),
      ),
    );
    await tester.pumpAndSettle();
    return gateway;
  }

  for (final size in [
    const Size(360, 800),
    const Size(800, 360),
    const Size(600, 960),
    const Size(800, 1280),
    const Size(1280, 800),
  ]) {
    testWidgets('consulta, resultados y detalle sin desbordar a $size', (
      tester,
    ) async {
      await launch(tester, size);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT * FROM clientes',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
      await tester.pumpAndSettle();
      expect(find.text('Alejandro'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Alejandro'));
      await tester.pumpAndSettle();
      expect(find.text('Fila 1'), findsOneWidget);
      expect(find.byType(SelectableText), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Cerrar detalle'));
      await tester.pumpAndSettle();
      if (size.width < 840 || size.height < 400) {
        await tester.tap(find.text('Consulta'));
        await tester.pumpAndSettle();
      }
      expect(find.text('SELECT * FROM clientes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'conserva SQL y resultados al redimensionar y ejecuta con teclado físico',
    (tester) async {
      final gateway = await launch(tester, const Size(1280, 800));
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 42',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(gateway.queries.single['sql'], 'SELECT 42');
      tester.view.physicalSize = const Size(600, 960);
      await tester.pumpAndSettle();
      expect(find.text('SELECT 42'), findsOneWidget);
      await tester.tap(find.text('Resultados').first);
      await tester.pumpAndSettle();
      expect(find.text('Alejandro'), findsOneWidget);
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      expect(find.text('Alejandro'), findsOneWidget);
      await tester.tap(find.text('Consulta'));
      await tester.pumpAndSettle();
      expect(find.text('SELECT 42'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'teléfono horizontal con teclado mantiene editor y ejecutar accesibles',
    (tester) async {
      await launch(tester, const Size(800, 360));
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      addTearDown(tester.view.resetViewInsets);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 42',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.widgetWithText(DbmsButton, 'Ejecutar')).bottom,
        lessThan(180),
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '320 dp y texto ampliado mantiene acciones y tabla sin overflow',
    (tester) async {
      await launch(tester, const Size(320, 800), scale: 2);
      await tester.enterText(
        find.widgetWithText(TextField, 'Consulta SQL'),
        'SELECT 42',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
      await tester.pumpAndSettle();
      expect(find.text('42'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
