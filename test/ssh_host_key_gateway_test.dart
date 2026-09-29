import 'package:dbms/core/database_gateway.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Prueba el punto único (S6) que evita repetir el diálogo de huella SSH en
/// cada pantalla: NativeDatabaseGateway.call intercepta el error propio
/// `ssh_unknown_host_key` del canal nativo (doble de Android vía MethodChannel),
/// muestra la confirmación y, según la respuesta, fija la huella y reintenta o
/// deja pasar el error original.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.aryel.dbms/database');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  PlatformException unknownHostKey() => PlatformException(
    code: 'ssh_unknown_host_key',
    message:
        'La huella del servidor SSH de «Salto de producción» no está confirmada: SHA256:abc123.',
    details: {
      'fingerprint': 'SHA256:abc123',
      'profileId': 'salto-1',
      'profileName': 'Salto de producción',
    },
  );

  Future<void> launch(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: NativeDatabaseGateway.navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'confirmar la huella la fija en el salto y reintenta la llamada original',
    (tester) async {
      await launch(tester);
      final calls = <MethodCall>[];
      var queryAttempts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'query':
            queryAttempts++;
            if (queryAttempts == 1) throw unknownHostKey();
            return {
              'data': {'rows': []},
            };
          case 'pinSshHostKey':
            return {
              'data': {'id': 'salto-1'},
            };
          default:
            throw StateError(call.method);
        }
      });

      final gateway = NativeDatabaseGateway();
      dynamic result;
      final pending = gateway
          .call('query', {'connectionId': 'c1', 'sql': 'SELECT 1'})
          .then((value) => result = value);

      // La llamada queda pendiente del diálogo hasta confirmarlo.
      await tester.pumpAndSettle();
      expect(find.text('Confirma la huella del servidor SSH'), findsOneWidget);
      expect(find.textContaining('SHA256:abc123'), findsOneWidget);
      expect(find.textContaining('Salto de producción'), findsOneWidget);

      await tester.tap(find.text('Confirmar y guardar'));
      await tester.pumpAndSettle();
      await pending;

      expect(result, {
        'rows': [],
      });
      expect(calls.map((c) => c.method).toList(), [
        'query',
        'pinSshHostKey',
        'query',
      ]);
      expect(calls[1].arguments, {
        'profileId': 'salto-1',
        'fingerprint': 'SHA256:abc123',
      });
      expect(queryAttempts, 2);
    },
  );

  testWidgets('rechazar la huella no guarda nada ni conecta', (tester) async {
    await launch(tester);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'query') throw unknownHostKey();
      throw StateError(call.method);
    });

    final gateway = NativeDatabaseGateway();
    Object? error;
    final pending = gateway
        .call('query', {'connectionId': 'c1', 'sql': 'SELECT 1'})
        .then((_) {}, onError: (Object value) { error = value; });

    await tester.pumpAndSettle();
    expect(find.text('Confirma la huella del servidor SSH'), findsOneWidget);

    await tester.tap(find.text('Rechazar'));
    await tester.pumpAndSettle();
    await pending;

    expect(error, isA<DatabaseException>());
    expect(calls.map((c) => c.method).toList(), ['query']);
  });

  testWidgets(
    'un salto sin guardar recibe la huella confirmada en el propio borrador',
    (tester) async {
      await launch(tester);
      final calls = <MethodCall>[];
      var attempts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method != 'testSshTunnel') throw StateError(call.method);
        attempts++;
        if (attempts == 1) {
          throw PlatformException(
            code: 'ssh_unknown_host_key',
            message: 'La huella del servidor SSH de «el salto SSH» no está confirmada: SHA256:def456.',
            details: {
              'fingerprint': 'SHA256:def456',
              'profileId': '',
              'profileName': '',
            },
          );
        }
        return {
          'data': {'ok': true},
        };
      });

      final gateway = NativeDatabaseGateway();
      dynamic result;
      final pending = gateway
          .call('testSshTunnel', {
            'profile': {'host': 'bastion.example.com', 'hostKeyFingerprint': ''},
          })
          .then((value) => result = value);

      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar y guardar'));
      await tester.pumpAndSettle();
      await pending;

      expect(result, {'ok': true});
      expect(calls, hasLength(2));
      expect(
        (calls[1].arguments as Map)['profile'],
        {'host': 'bastion.example.com', 'hostKeyFingerprint': 'SHA256:def456'},
      );
    },
  );
}
