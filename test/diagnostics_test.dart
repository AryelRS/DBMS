import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/relational/diagnostics_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class DiagnosticsGateway implements DatabaseGateway {
  final calls = <Json>[];
  bool locksFail = false;
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    if (method != 'diagnostics') throw StateError(method);
    calls.add(Map.of(arguments));
    if (arguments['action'] == 'sessions') {
      return [
        {
          'sessionId': '42',
          'user': 'ana',
          'database': 'datos',
          'client': 'host',
          'state': 'idle in transaction',
          'command': '',
          'query': 'UPDATE pendiente',
          'durationMs': 40000,
          'transactionDurationMs': 45000,
          'transactionStartedAt': '2026-09-25',
          'waitType': 'Lock',
          'waitEvent': 'relation',
        },
        {
          'sessionId': '43',
          'user': 'eva',
          'database': 'datos',
          'client': 'host',
          'state': 'idle',
          'command': '',
          'query': 'SELECT anterior',
          'durationMs': 2000,
          'transactionDurationMs': 0,
        },
      ];
    }
    if (arguments['action'] == 'locks') {
      if (locksFail) {
        throw const DatabaseException('Sin permiso para bloqueos.');
      }
      return [
        {
          'waitingSessionId': '42',
          'blockingSessionId': '50',
          'database': 'datos',
          'objectName': 'tabla',
          'waitType': 'Lock',
          'durationMs': 9000,
          'waitingQuery': 'UPDATE pendiente',
          'blockingQuery': 'UPDATE bloqueador',
        },
      ];
    }
    return {'ok': true, 'message': 'Operación solicitada.'};
  }
}

void main() {
  Future<void> launch(
    WidgetTester tester,
    DiagnosticsGateway gateway, {
    String type = 'postgres',
    bool readOnly = false,
    bool production = false,
    Size size = const Size(360, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: DiagnosticsPage(
          workspace: Workspace(gateway),
          connection: {
            'id': 'conn',
            'name': 'Producción',
            'dbType': type,
            'readOnly': readOnly,
            'isProduction': production,
          },
          database: 'datos',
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

  test('sesiones inactivas con transacción abierta se consideran activas', () {
    expect(
      isActiveDatabaseSession({
        'state': 'idle in transaction',
        'transactionDurationMs': 1,
      }),
      true,
    );
    expect(
      isActiveDatabaseSession({'state': 'sleeping', 'query': 'SELECT 1'}),
      false,
    );
    expect(
      isActiveDatabaseSession({'state': 'active', 'query': 'SELECT 1'}),
      true,
    );
  });
  testWidgets(
    'móvil presenta transacciones y bloqueos con rutas nativas fijas',
    (tester) async {
      final gateway = DiagnosticsGateway();
      await launch(tester, gateway);
      expect(find.text('ana · Sesión 42'), findsOneWidget);
      expect(find.text('eva · Sesión 43'), findsNothing);
      await click(tester, find.text('Transacciones'));
      expect(find.text('Inicio de transacción: 2026-09-25'), findsOneWidget);
      await click(tester, find.text('Bloqueos'));
      expect(find.text('Sesión 42 espera a 50'), findsOneWidget);
      expect(gateway.calls.map((call) => call['action']), [
        'sessions',
        'locks',
      ]);
      expect(
        gateway.calls.every(
          (call) =>
              call['connectionId'] == 'conn' &&
              call['database'] == 'datos' &&
              !call.containsKey('sql'),
        ),
        true,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'fallo independiente de bloqueos conserva sesiones y muestra error',
    (tester) async {
      final gateway = DiagnosticsGateway()..locksFail = true;
      await launch(tester, gateway, readOnly: true);
      expect(find.text('ana · Sesión 42'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Terminar sesión'),
            )
            .onPressed,
        isNull,
      );
      await click(tester, find.text('Bloqueos'));
      expect(find.text('Sin permiso para bloqueos.'), findsOneWidget);
    },
  );
  testWidgets(
    'SQL Server no ofrece cancelar consulta; terminar exige confirmación exacta',
    (tester) async {
      final gateway = DiagnosticsGateway();
      await launch(
        tester,
        gateway,
        type: 'sqlserver',
        production: true,
        size: const Size(1024, 1000),
      );
      expect(find.text('Cancelar consulta'), findsNothing);
      await click(
        tester,
        find.widgetWithText(OutlinedButton, 'Terminar sesión'),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la conexión'),
        'producción',
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirmar'),
            )
            .onPressed,
        isNull,
      );
      expect(
        gateway.calls.where((call) => call['action'] == 'terminate'),
        isEmpty,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Nombre de la conexión'),
        'Producción',
      );
      await click(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(
        gateway.calls.singleWhere((call) => call['action'] == 'terminate'),
        {
          'connectionId': 'conn',
          'database': 'datos',
          'action': 'terminate',
          'sessionId': '42',
          'confirmedAction': true,
          'productionConfirmation': 'Producción',
        },
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cancelar la confirmación no solicita acción al motor', (
    tester,
  ) async {
    final gateway = DiagnosticsGateway();
    await launch(tester, gateway);
    await click(
      tester,
      find.widgetWithText(OutlinedButton, 'Cancelar consulta'),
    );
    await click(tester, find.text('Cancelar'));
    expect(gateway.calls.length, 2);
  });
}
