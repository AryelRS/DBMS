import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/features/settings/ssh_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class SshGateway implements DatabaseGateway {
  final calls = <(String, Json)>[];
  List<Json> profiles = [];
  List<Json> keys = [];
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, arguments));
    switch (method) {
      case 'listSshProfiles':
        return profiles;
      case 'listSshKeys':
        return keys;
      case 'importSshKeyFile':
        return {'id': 'key', 'name': arguments['name'], 'hasPrivateKey': true};
      case 'saveSshProfile':
        return arguments['profile'];
      case 'saveSshKey':
        return arguments['key'];
      case 'deleteSshProfile':
        return {'ok': true};
      case 'testSshTunnel':
        return {
          'ok': true,
          'steps': [
            {'phase': 'ssh', 'status': 'ok', 'message': 'SSH OK', 'ms': 80},
            {'phase': 'forward', 'status': 'skipped', 'message': 'Sin destino'},
          ],
        };
      case 'deleteSshKey':
        throw const DatabaseException(
          'La clave SSH está en uso por el salto «Producción»',
        );
      default:
        throw StateError(method);
    }
  }
}

Future<void> sshLaunch(
  WidgetTester tester,
  Widget page, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: page));
  await tester.pumpAndSettle();
}

Future<void> reach(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(
    find.text(text),
    250,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'editar nombre de clave conserva frase y reemplazar mantiene ID',
    (tester) async {
      final gateway = SshGateway();
      final key = <String, dynamic>{
        'id': 'key',
        'name': 'Acceso',
        'hasPassphrase': true,
      };
      await sshLaunch(tester, SshKeyForm(gateway: gateway, sshKey: key));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre de la clave'),
        'Acceso nuevo',
      );
      await reach(tester, 'Guardar cambios');
      await tester.tap(find.text('Guardar cambios'));
      await tester.pumpAndSettle();
      expect(gateway.calls.single.$1, 'saveSshKey');
      expect(gateway.calls.single.$2, {
        'key': {
          'id': 'key',
          'name': 'Acceso nuevo',
          'privateKeyPassphrase': '',
        },
      });
      await tester.pumpWidget(const SizedBox());
      await sshLaunch(tester, SshKeyForm(gateway: gateway, sshKey: key));
      await reach(tester, 'Reemplazar desde archivo');
      await tester.tap(find.text('Reemplazar desde archivo'));
      await tester.pumpAndSettle();
      expect(gateway.calls.last.$1, 'importSshKeyFile');
      expect(gateway.calls.last.$2, {
        'id': 'key',
        'name': 'Acceso',
        'passphrase': '',
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'importa archivo nativo sin transmitir bytes y con teclado compacto',
    (tester) async {
      final gateway = SshGateway();
      await sshLaunch(
        tester,
        SshKeyForm(gateway: gateway),
        size: const Size(360, 800),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nombre de la clave'),
        'Acceso',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Frase de paso'),
        'frase temporal',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await reach(tester, 'Seleccionar archivo e importar');
      await tester.tap(find.text('Seleccionar archivo e importar'));
      await tester.pumpAndSettle();
      final request = gateway.calls.single;
      expect(request.$1, 'importSshKeyFile');
      expect(request.$2, {'name': 'Acceso', 'passphrase': 'frase temporal'});
      expect(request.$2.containsKey('privateKey'), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('editar salto conserva contraseña vacía sin recuperar secretos', (
    tester,
  ) async {
    final gateway = SshGateway();
    await sshLaunch(
      tester,
      SshProfileForm(
        gateway: gateway,
        keys: const [],
        profile: {
          'id': 'jump',
          'name': 'Salto',
          'host': 'ssh.local',
          'port': 22,
          'username': 'usuario',
          'authMethod': 'password',
          'hasPassword': true,
          'hostKeyFingerprint': 'SHA256:${'A' * 43}',
        },
      ),
      size: const Size(1024, 900),
    );
    await tester.tap(find.text('Guardar salto'));
    await tester.pumpAndSettle();
    expect(gateway.calls.single.$1, 'saveSshProfile');
    expect(gateway.calls.single.$2['profile']['password'], '');
    expect(gateway.calls.single.$2['profile']['id'], 'jump');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'probar túnel envía el borrador sin guardarlo en pantalla compacta',
    (tester) async {
      final gateway = SshGateway();
      await sshLaunch(
        tester,
        SshProfileForm(
          gateway: gateway,
          keys: const [],
          profile: {
            'id': 'jump',
            'name': 'Salto',
            'host': 'ssh.local',
            'port': 22,
            'username': 'usuario',
            'authMethod': 'password',
            'hasPassword': true,
            'hostKeyFingerprint': '',
          },
        ),
        size: const Size(360, 800),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Servidor SSH'),
        'ssh2.local',
      );
      await reach(tester, 'Probar túnel');
      await tester.tap(find.text('Probar túnel'));
      await tester.pumpAndSettle();
      expect(gateway.calls.single.$1, 'testSshTunnel');
      final profile = gateway.calls.single.$2['profile'] as Json;
      expect(profile['id'], 'jump');
      expect(profile['host'], 'ssh2.local');
      expect(profile['password'], '');
      expect(find.text('Túnel SSH establecido'), findsOneWidget);
      expect(find.text('Reenvío TCP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('crear salto exige seleccionar clave y transmite solo su ID', (
    tester,
  ) async {
    final gateway = SshGateway();
    await sshLaunch(
      tester,
      SshProfileForm(
        gateway: gateway,
        keys: const [
          {'id': 'key', 'name': 'Clave de acceso'},
        ],
      ),
      size: const Size(1024, 1000),
    );
    for (final entry in {
      'Nombre del salto': 'Salto',
      'Servidor SSH': 'ssh.local',
      'Usuario SSH': 'usuario',
    }.entries) {
      await tester.enterText(
        find.widgetWithText(TextFormField, entry.key),
        entry.value,
      );
    }
    await tester.tap(find.text('Contraseña'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clave privada').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar salto'));
    await tester.pumpAndSettle();
    expect(gateway.calls, isEmpty);
    expect(find.text('Importa y selecciona una clave SSH.'), findsOneWidget);
    await tester.tap(find.text('Selecciona una clave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clave de acceso').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar salto'));
    await tester.pumpAndSettle();
    final profile = gateway.calls.single.$2['profile'] as Json;
    expect(profile['keyId'], 'key');
    expect(profile['authMethod'], 'private-key');
    expect(profile.containsKey('privateKey'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'eliminar clave requiere confirmación y conserva bloqueo nativo de uso',
    (tester) async {
      final gateway = SshGateway()
        ..keys = [
          {
            'id': 'key',
            'name': 'Acceso',
            'keyType': 'rsa',
            'fingerprint': 'SHA256:${'A' * 43}',
            'usageCount': 1,
          },
        ];
      await sshLaunch(
        tester,
        SshPage(gateway: gateway),
        size: const Size(360, 800),
      );
      await reach(tester, 'Eliminar Acceso');
      await tester.tap(find.text('Eliminar Acceso'));
      await tester.pumpAndSettle();
      expect(gateway.calls.any((call) => call.$1 == 'deleteSshKey'), isFalse);
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      expect(gateway.calls.last.$1, 'deleteSshKey');
      expect(
        find.text('La clave SSH está en uso por el salto «Producción»'),
        findsOneWidget,
      );
      expect(find.text('Acceso'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
