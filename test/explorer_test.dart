import 'dart:async';
import 'package:dbms/core/app_theme.dart';
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/database_explorer.dart';
import 'package:dbms/features/connections/connections_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

class ExplorerGateway implements DatabaseGateway {
  final calls = <Json>[];
  Completer<dynamic>? pending;
  bool fail = false;

  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    if (method == 'saveWorkspace') return {};
    calls.add(Map.of(arguments));
    if (pending != null) return pending!.future;
    if (fail) throw const DatabaseException('Servidor no disponible');
    return switch (arguments['kind']) {
      'databases' => [
        {'name': 'principal'},
      ],
      'schemas' => [
        {'name': 'public'},
      ],
      'tables' => [
        {'name': 'usuarios', 'table_type': 'TABLE'},
        {'name': 'usuarios_activos', 'table_type': 'VIEW'},
      ],
      _ => <Json>[],
    };
  }
}

Workspace workspaceFor(ExplorerGateway gateway) => Workspace(gateway)
  ..loading = false
  ..connections = [
    {
      'id': 'pg',
      'name': 'Producción',
      'dbType': 'postgres',
      'host': 'localhost',
      'port': 5432,
      'readOnly': true,
    },
  ]
  ..selectedId = 'pg';

Widget harness(
  Widget child, {
  double textScale = 1,
  Brightness brightness = Brightness.dark,
}) => shad.ShadcnApp(
  builder: (_, child) => shad.DrawerOverlay(child: child!),
  menuHandler: const shad.PopoverOverlayHandler(),
  popoverHandler: const shad.PopoverOverlayHandler(),
  theme: DbmsTheme.shadcn(brightness),
  materialTheme: DbmsTheme.material(brightness),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: child,
    ),
  ),
);

void main() {
  testWidgets(
    'explorador carga cada nivel, distingue vistas y conserva el contexto SQL',
    (tester) async {
      final gateway = ExplorerGateway();
      final workspace = workspaceFor(gateway);
      await tester.pumpWidget(harness(DatabaseExplorer(workspace: workspace)));
      expect(gateway.calls, isEmpty);
      await tester.tap(find.text('Producción'));
      await tester.pumpAndSettle();
      expect(gateway.calls.last['kind'], 'databases');
      await tester.tap(find.text('principal'));
      await tester.pumpAndSettle();
      expect(gateway.calls.last['kind'], 'schemas');
      await tester.tap(find.text('public'));
      await tester.pumpAndSettle();
      expect(gateway.calls.last['kind'], 'tables');
      expect(gateway.calls.last['database'], 'principal');
      expect(gateway.calls.last['schema'], 'public');
      expect(find.text('usuarios'), findsOneWidget);
      expect(find.text('usuarios_activos'), findsNothing);
      await tester.tap(find.text('Vistas'));
      await tester.pumpAndSettle();
      expect(find.text('usuarios_activos'), findsOneWidget);
      expect(gateway.calls, hasLength(3));
      await tester.tap(find.byTooltip('Consultar usuarios_activos'));
      await tester.pumpAndSettle();
      final draft = workspace.takeQueryDraft()!;
      expect(draft['connectionId'], 'pg');
      expect(draft['database'], 'principal');
      expect(draft['schema'], 'public');
      expect(draft['sql'], 'SELECT * FROM "public"."usuarios_activos";');
      await tester.tap(find.text('Producción'));
      await tester.pumpAndSettle();
      expect(find.text('principal'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('explorador informa carga y errores, y permite reintentar', (
    tester,
  ) async {
    final gateway = ExplorerGateway()..pending = Completer<dynamic>();
    await tester.pumpWidget(
      harness(DatabaseExplorer(workspace: workspaceFor(gateway))),
    );
    await tester.tap(find.text('Producción'));
    await tester.pump();
    expect(find.byType(shad.CircularProgressIndicator), findsOneWidget);
    gateway.pending!.completeError(
      const DatabaseException('Servidor no disponible'),
    );
    gateway.pending = null;
    await tester.pumpAndSettle();
    expect(find.textContaining('Servidor no disponible'), findsOneWidget);
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('principal'), findsOneWidget);
    expect(find.textContaining('Servidor no disponible'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('una respuesta tardía no revive una conexión eliminada', (
    tester,
  ) async {
    final gateway = ExplorerGateway()..pending = Completer<dynamic>();
    final workspace = workspaceFor(gateway);
    await tester.pumpWidget(harness(DatabaseExplorer(workspace: workspace)));
    await tester.tap(find.text('Producción'));
    await tester.pump();
    workspace.connections = [];
    workspace.select(null);
    await tester.pump();
    gateway.pending!.complete([
      {'name': 'antigua'},
    ]);
    await tester.pumpAndSettle();
    expect(find.text('antigua'), findsNothing);
    expect(find.text('Crea una conexión para explorar.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [260.0, 360.0, 720.0]) {
    testWidgets(
      'explorador a $width dp admite texto ampliado y teclado físico',
      (tester) async {
        tester.view.physicalSize = Size(width, 650);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final gateway = ExplorerGateway();
        await tester.pumpWidget(
          harness(
            DatabaseExplorer(workspace: workspaceFor(gateway)),
            textScale: 1.5,
          ),
        );
        await tester.tap(find.text('Producción'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('principal'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('public'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final row in tester.widgetList<ExplorerRow>(
          find.byType(ExplorerRow),
        )) {
          expect(
            tester.getSize(find.byWidget(row)).height,
            greaterThanOrEqualTo(44),
          );
        }
      },
    );
  }

  testWidgets(
    'explorador de 248×116 dp con texto doble conserva acceso por scroll',
    (tester) async {
      tester.view.physicalSize = const Size(248, 116);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = workspaceFor(ExplorerGateway());
      await tester.pumpWidget(
        harness(DatabaseExplorer(workspace: workspace), textScale: 2),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Producción'),
        70,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Producción'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('principal'),
        70,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('principal'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'menú del catálogo claro ofrece acciones de al menos 44 dp con texto doble',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = workspaceFor(ExplorerGateway());
      await tester.pumpWidget(
        harness(
          ConnectionsPage(workspace: workspace, onOpen: () {}),
          textScale: 2,
          brightness: Brightness.light,
        ),
      );
      await tester.ensureVisible(find.byTooltip('Opciones de conexión'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Opciones de conexión'));
      await tester.pumpAndSettle();
      for (final label in ['Editar', 'Eliminar']) {
        final action = find.widgetWithText(shad.MenuButton, label);
        expect(action, findsOneWidget);
        expect(tester.getSize(action).height, greaterThanOrEqualTo(44));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'catálogo compacto busca, guarda favorito y abre secuencialmente',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = workspaceFor(ExplorerGateway());
      var opened = false;
      await tester.pumpWidget(
        harness(
          ConnectionsPage(workspace: workspace, onOpen: () => opened = true),
        ),
      );
      expect(find.byType(Card), findsNothing);
      await tester.tap(find.byTooltip('Agregar a favoritas'));
      await tester.pumpAndSettle();
      expect(workspace.favorites, contains('pg'));
      await tester.tap(find.text('Explorar'));
      expect(opened, isTrue);
      await tester.enterText(find.byType(shad.TextField), 'inexistente');
      await tester.pumpAndSettle();
      expect(find.text('No hay coincidencias'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
