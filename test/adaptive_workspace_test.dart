import 'dart:io';
import 'dart:ui' as ui;
import 'package:dbms/app.dart';
import 'package:dbms/core/adaptive.dart';
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/features/browse/database_explorer.dart';
import 'package:dbms/features/query/query_page.dart';
import 'package:dbms/features/browse/relational/table_data_page.dart';
import 'package:dbms/features/workspace/workspace_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'widget_test.dart' show FakeGateway;

class _VisualGateway extends FakeGateway {
  _VisualGateway({super.production});
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    if (method == 'metadata') {
      return switch (arguments['kind']) {
        'databases' => [
          {'name': 'dbms'},
        ],
        'schemas' => [
          {'name': 'public'},
        ],
        'tables' => [
          {'name': 'usuarios', 'table_type': 'TABLE'},
        ],
        'columns' => [
          {
            'name': 'id',
            'data_type': 'integer',
            'is_primary_key': true,
            'is_nullable': false,
          },
          {'name': 'nombre', 'data_type': 'text', 'is_nullable': true},
        ],
        _ => <Json>[],
      };
    }
    if (method != 'query') return super.call(method, arguments);
    calls.add((method, arguments));
    return {
      'columns': ['id', 'nombre', 'email', 'estado', 'creado_en'],
      'rows': List.generate(
        50,
        (i) => [
          i + 1,
          ['Alejandro', 'María', 'Gabriel'][i % 3],
          'usuario${i + 1}@ejemplo.com',
          i % 3 == 0 ? null : 'activo',
          '2026-09-28',
        ],
      ),
      'execution_time_ms': 18,
      'affected_rows': 0,
    };
  }
}

const _capture = bool.fromEnvironment('DBMS_CAPTURE');

void main() {
  Future<void> launch(
    WidgetTester tester,
    Size size, {
    Key? captureKey,
    FakeGateway? gateway,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    if (_capture) {
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      for (final family in ['Roboto', 'packages/shadcn_flutter/GeistSans']) {
        final loader = FontLoader(family)
          ..addFont(
            rootBundle.load(
              'packages/shadcn_flutter/lib/fonts/Geist-Regular.otf',
            ),
          );
        await loader.load();
      }
      final loader = FontLoader('monospace')
        ..addFont(
          rootBundle.load(
            'packages/shadcn_flutter/lib/fonts/GeistMono-Regular.otf',
          ),
        );
      await loader.load();
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: DbmsApp(gateway: gateway ?? _VisualGateway()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> query(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('navigation-2')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Consulta SQL'),
      'SELECT id, nombre, email, estado\nFROM public.usuarios\nORDER BY id;',
    );
    await tester.tap(find.widgetWithText(DbmsButton, 'Ejecutar'));
    await tester.pumpAndSettle();
  }

  test('breakpoints únicos incluyen los límites 600 y 840', () {
    expect(workspaceSizeFor(599), WorkspaceSize.compact);
    expect(workspaceSizeFor(600), WorkspaceSize.medium);
    expect(workspaceSizeFor(839), WorkspaceSize.medium);
    expect(workspaceSizeFor(840), WorkspaceSize.expanded);
  });

  for (final size in [
    const Size(360, 800),
    const Size(800, 360),
    const Size(600, 960),
    const Size(800, 1280),
    const Size(840, 1180),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'workspace ${size.width}×${size.height}: consulta, resultados y navegación',
      (tester) async {
        final captureKey = GlobalKey();
        await launch(tester, size, captureKey: captureKey);
        final shell = tester.widget<WorkspaceShell>(
          find.byType(WorkspaceShell),
        );
        expect(shell.size, workspaceSizeFor(size.width));
        await query(tester);
        expect(find.text('usuario1@ejemplo.com'), findsOneWidget);
        if (size.width >= expandedBreakpoint && size.height >= 500) {
          expect(find.byType(DatabaseExplorer), findsOneWidget);
          expect(
            find.widgetWithText(TextField, 'Consulta SQL'),
            findsOneWidget,
          );
        } else {
          expect(find.text('Consulta'), findsOneWidget);
          expect(find.text('Estructura'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        if (_capture) {
          if (size.width >= expandedBreakpoint) {
            for (final name in ['Servidor local', 'dbms', 'public']) {
              await tester.tap(
                find
                    .descendant(
                      of: find.byType(DatabaseExplorer),
                      matching: find.text(name),
                    )
                    .first,
              );
              await tester.pumpAndSettle();
            }
          }
          await tester.runAsync(() async {
            final boundary =
                captureKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final file = File(
              'build/ui-review/workspace-${size.width.toInt()}x${size.height.toInt()}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes.buffer.asUint8List());
            image.dispose();
          });
        }
      },
    );
  }

  testWidgets('redimensionar conserva SQL, resultados y destino entre shells', (
    tester,
  ) async {
    await launch(tester, const Size(1280, 800));
    await query(tester);
    final state = tester.state<QueryPageState>(find.byType(QueryPage));
    final sql = state.sql.text;
    for (final size in [
      const Size(800, 1280),
      const Size(390, 844),
      const Size(1280, 800),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.state<QueryPageState>(find.byType(QueryPage)), same(state));
      expect(state.sql.text, sql);
      expect(state.result?['rows'], hasLength(50));
      expect(
        tester.widget<WorkspaceShell>(find.byType(WorkspaceShell)).selected,
        2,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('paleta funciona con Ctrl+K, búsqueda, Intro y Escape', (
    tester,
  ) async {
    await launch(tester, const Size(1280, 800));
    await tester.tap(find.byKey(const ValueKey('navigation-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextField, 'Consulta SQL'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Paleta de comandos'),
      'Ajustes',
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      tester.widget<WorkspaceShell>(find.byType(WorkspaceShell)).selected,
      3,
    );
    await tester.tap(find.byTooltip('Buscar comandos (Ctrl+K)'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Paleta de comandos'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'medium abre explorer temporal y el selector responde al teclado visible',
    (tester) async {
      await launch(tester, const Size(600, 960));
      await tester.tap(find.byTooltip('Abrir explorador'));
      await tester.pumpAndSettle();
      expect(find.byType(DatabaseExplorer), findsOneWidget);
      await tester.tap(find.byTooltip('Cerrar explorador'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Cambiar conexión'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Buscar conexión'),
        'Servidor',
      );
      await tester.tap(find.widgetWithText(DbmsButton, 'Servidor local').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Buscar conexión'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'explorador permanece al abrir tabla y protege cambios al navegar',
    (tester) async {
      await launch(
        tester,
        const Size(1280, 800),
        gateway: _VisualGateway(production: true),
      );
      for (final name in ['Servidor local', 'dbms', 'public', 'usuarios']) {
        await tester.tap(
          find
              .descendant(
                of: find.byType(DatabaseExplorer),
                matching: find.text(name),
              )
              .first,
        );
        await tester.pumpAndSettle();
      }
      expect(find.byType(TablePage), findsOneWidget);
      expect(find.byType(DatabaseExplorer), findsOneWidget);
      await tester.tap(find.byTooltip('Preparar eliminación').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('navigation-3')));
      await tester.pumpAndSettle();
      expect(find.text('Descartar cambios pendientes'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byType(TablePage), findsOneWidget);
      expect(find.textContaining('Cambios pendientes (1/100)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('navigation-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirmar'));
      await tester.pumpAndSettle();
      expect(find.byType(TablePage), findsNothing);
      expect(
        tester.widget<WorkspaceShell>(find.byType(WorkspaceShell)).selected,
        3,
      );
      expect(find.byType(DatabaseExplorer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('overlays se desplazan con teclado en teléfono horizontal', (
    tester,
  ) async {
    await launch(tester, const Size(800, 360));
    // El teclado aparece con el selector abierto (su búsqueda toma el foco);
    // con tan poco alto la cabecera se oculta y la paleta se abre con Ctrl+K.
    await tester.tap(find.byTooltip('Cambiar conexión'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 210);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Cerrar selector'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'Paleta de comandos'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'teléfono horizontal con teclado real: consola y sugerencias caben sin desbordar',
    (tester) async {
      // Medidas del Redmi Note 9S: 788×393 dp, barra de estado de 37 dp y
      // teclado de 232 dp. Quedan unos 123 dp útiles.
      await launch(tester, const Size(788.4, 392.7));
      tester.view.padding = const FakeViewPadding(top: 37);
      addTearDown(tester.view.resetPadding);
      await tester.tap(find.byKey(const ValueKey('navigation-2')));
      await tester.pumpAndSettle();
      final editor = find.widgetWithText(TextField, 'Consulta SQL');
      await tester.tap(editor);
      tester.view.viewInsets = const FakeViewPadding(bottom: 232);
      addTearDown(tester.view.resetViewInsets);
      await tester.enterText(editor, 'SELECT * FROM usu');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Cambiar conexión'), findsNothing);
      final chip = find.widgetWithText(DbmsButton, 'usuarios · Tabla');
      expect(chip.hitTestable(), findsOneWidget);
      expect(tester.getRect(chip).bottom, lessThanOrEqualTo(392.7 - 232));
      expect(
        find.widgetWithText(DbmsButton, 'Ejecutar').hitTestable(),
        findsOneWidget,
      );
      expect(tester.getSize(editor).height, greaterThan(20));
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(editor).controller!.text,
        'SELECT * FROM usuarios',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Cambiar conexión'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
