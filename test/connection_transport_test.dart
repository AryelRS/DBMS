import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/features/connections/connection_form.dart';
import 'package:dbms/features/connections/connection_options.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'ssh_test.dart' show SshGateway, sshLaunch, reach;

class TransportGateway extends SshGateway {
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    if (method == 'saveConnection' || method == 'testConnection') {
      calls.add((method, arguments));
      return {'id': 'db', 'message': 'Conexión establecida'};
    }
    return super.call(method, arguments);
  }
}

Json connection([Json extra = const {}]) => {
  'id': 'db',
  'name': 'Base',
  'host': 'db.local',
  'port': 5432,
  'dbType': 'postgres',
  'ssl': true,
  'readOnly': true,
  ...extra,
};
Future<void> save(WidgetTester tester) async {
  await reach(tester, 'Guardar conexión');
  await tester.tap(find.text('Guardar conexión'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'selecciona salto y conserva secretos vacíos en edición con proxy',
    (tester) async {
      final gateway = TransportGateway()
        ..profiles = [
          {
            'id': 'jump',
            'name': 'Salto elegido',
            'hostKeyFingerprint': 'SHA256:${'A' * 43}',
          },
        ];
      await sshLaunch(
        tester,
        ConnectionForm(
          gateway: gateway,
          connection: connection({
            'sshEnabled': true,
            'sshProfileId': 'jump',
            'proxyEnabled': true,
            'proxyHost': 'proxy.local',
            'proxyPort': 8080,
            'proxyUsername': 'usuario',
            'hasPassword': true,
            'hasProxyPassword': true,
            'isProduction': true,
          }),
        ),
        size: const Size(1024, 1000),
      );
      await reach(tester, 'Salto elegido');
      expect(find.text('Salto elegido'), findsOneWidget);
      await save(tester);
      final draft =
          gateway.calls
                  .singleWhere((call) => call.$1 == 'saveConnection')
                  .$2['connection']
              as Json;
      expect(draft['sshProfileId'], 'jump');
      expect(draft['proxyPort'], 8080);
      expect(draft['password'], '');
      expect(draft['proxyPassword'], '');
      expect(draft.containsKey('sshPrivateKey'), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('probar túnel SSH omite la contraseña de la base y no guarda', (
    tester,
  ) async {
    final gateway = TransportGateway()
      ..profiles = [
        {'id': 'jump', 'name': 'Salto elegido', 'hostKeyFingerprint': ''},
      ];
    await sshLaunch(
      tester,
      ConnectionForm(
        gateway: gateway,
        connection: connection({'sshEnabled': true, 'sshProfileId': 'jump'}),
      ),
      size: const Size(360, 800),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Contraseña'),
      'clave de base',
    );
    // El campo enfocado devolvería el desplazamiento a su cursor.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await reach(tester, 'Probar túnel SSH');
    await tester.tap(find.text('Probar túnel SSH'));
    await tester.pumpAndSettle();
    final request = gateway.calls.singleWhere(
      (call) => call.$1 == 'testSshTunnel',
    );
    final draft = request.$2['connection'] as Json;
    expect(draft['sshProfileId'], 'jump');
    expect(draft['host'], 'db.local');
    expect(draft['port'], 5432);
    expect(draft['password'], '');
    expect(gateway.calls.any((call) => call.$1 == 'saveConnection'), isFalse);
    expect(find.text('Túnel SSH establecido'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sin TLS por túnel SSH explica qué tramo va cifrado', (
    tester,
  ) async {
    final gateway = TransportGateway()
      ..profiles = [
        {'id': 'jump', 'name': 'Salto elegido', 'hostKeyFingerprint': ''},
      ];
    await sshLaunch(
      tester,
      ConnectionForm(
        gateway: gateway,
        connection: connection({
          'ssl': false,
          'sslMode': 'disable',
          'sshEnabled': true,
          'sshProfileId': 'jump',
        }),
      ),
      size: const Size(360, 800),
    );
    expect(find.text(sshWithoutTls), findsOneWidget);
    await reach(tester, 'Túnel SSH');
    await tester.tap(find.text('Túnel SSH'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Directa').last);
    await tester.pumpAndSettle();
    expect(find.text(sshWithoutTls), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cadena MongoDB guardada permite editar sin servidor ni leer secreto',
    (tester) async {
      final gateway = TransportGateway();
      await sshLaunch(
        tester,
        ConnectionForm(
          gateway: gateway,
          connection: connection({
            'dbType': 'mongodb',
            'host': '',
            'port': 27017,
            'hasConnectionString': true,
          }),
        ),
        size: const Size(360, 800),
      );
      await save(tester);
      final draft = gateway.calls.single.$2['connection'] as Json;
      expect(draft['connectionString'], '');
      expect(draft['host'], '');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bloquea URI con túneles y salto de producción sin huella', (
    tester,
  ) async {
    final gateway = TransportGateway()
      ..profiles = [
        {'id': 'jump', 'name': 'Sin huella', 'hostKeyFingerprint': ''},
      ];
    await sshLaunch(
      tester,
      ConnectionForm(
        gateway: gateway,
        connection: connection({
          'sshEnabled': true,
          'sshProfileId': 'jump',
          'isProduction': true,
        }),
      ),
    );
    await save(tester);
    expect(gateway.calls.any((call) => call.$1 == 'saveConnection'), isFalse);
    expect(
      find.text(
        'Producción requiere un salto con la huella SHA256 del servidor verificada.',
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await sshLaunch(
      tester,
      ConnectionForm(
        gateway: gateway,
        connection: connection({
          'dbType': 'mongodb',
          'hasConnectionString': true,
          'sshEnabled': true,
          'sshProfileId': 'jump',
        }),
      ),
    );
    await save(tester);
    expect(gateway.calls.any((call) => call.$1 == 'saveConnection'), isFalse);
    expect(
      find.text(
        'Las cadenas URI/JDBC no se combinan con túneles SSH o HTTP. Usa servidor y puerto.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'proxy rechaza puerto fuera de rango con teclado y texto ampliado',
    (tester) async {
      final gateway = TransportGateway();
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await sshLaunch(
        tester,
        ConnectionForm(
          gateway: gateway,
          connection: connection({
            'proxyEnabled': true,
            'proxyHost': 'proxy.local',
            'proxyPort': 70000,
          }),
        ),
        size: const Size(360, 800),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await reach(tester, 'Puerto del proxy');
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Puerto del proxy'),
        '70000',
      );
      await save(tester);
      expect(gateway.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
