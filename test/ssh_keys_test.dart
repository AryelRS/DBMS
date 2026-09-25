import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/widgets.dart';
import 'package:dbms/features/connections/connection_form.dart';
import 'package:dbms/features/settings/ssh_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'ssh_test.dart' show SshGateway, sshLaunch, reach;

const _publicKey =
    'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPrueba dbms-Laptop-20260925';

class KeyGateway extends SshGateway {
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    if (method == 'generateSshKey') {
      calls.add((method, arguments));
      final key = {
        'id': 'generada',
        'name': arguments['name'],
        'keyType': 'ssh-ed25519',
        'fingerprint': 'SHA256:${'B' * 43}',
        'generated': true,
        'publicKey': _publicKey,
        'authorizedKeysLine': 'restrict,port-forwarding $_publicKey',
      };
      keys = [key];
      return key;
    }
    if (method == 'installSshPublicKey') {
      calls.add((method, arguments));
      return {'ok': true, 'message': 'Clave instalada'};
    }
    return super.call(method, arguments);
  }
}

void main() {
  testWidgets('los secretos no se muestran ni se pueden copiar', (
    tester,
  ) async {
    await sshLaunch(
      tester,
      ConnectionForm(
        gateway: SshGateway(),
        connection: const {
          'id': 'db',
          'name': 'Base',
          'host': 'db.local',
          'port': 5432,
          'dbType': 'postgres',
          'hasPassword': true,
        },
      ),
    );
    expect(find.byTooltip('Mostrar contraseña'), findsNothing);
    final field = find.widgetWithText(SecretField, 'Contraseña');
    await tester.ensureVisible(field);
    expect(
      find.descendant(of: field, matching: find.text('••••••••')),
      findsOneWidget,
    );
    await tester.enterText(field, 'nueva-secreta');
    final editable = tester.state<EditableTextState>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editable.widget.obscureText, isTrue);
    expect(editable.copyEnabled, isFalse);
    expect(editable.cutEnabled, isFalse);
  });

  testWidgets('genera una clave en Android y copia solo la pública', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final gateway = KeyGateway();
    await sshLaunch(tester, SshPage(gateway: gateway));
    await reach(tester, 'Generar clave');
    await tester.tap(find.text('Generar clave'));
    await tester.pumpAndSettle();
    expect(find.textContaining('no se puede exportar'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nombre de la clave'),
      'Laptop',
    );
    await tester.tap(find.text('Generar'));
    await tester.pumpAndSettle();
    final request = gateway.calls.singleWhere(
      (call) => call.$1 == 'generateSshKey',
    );
    expect(request.$2, {'name': 'Laptop', 'algorithm': 'ed25519'});
    expect(find.text(_publicKey), findsOneWidget);
    await tester.tap(find.text('Copiar clave pública').last);
    await tester.pumpAndSettle();
    expect(copied, [_publicKey]);
    expect(copied.single.contains('PRIVATE'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('instala la clave con un salto de contraseña y huella', (
    tester,
  ) async {
    final gateway = KeyGateway()
      ..profiles = [
        {
          'id': 'sin-huella',
          'name': 'Sin huella',
          'authMethod': 'password',
          'hostKeyFingerprint': '',
        },
        {
          'id': 'jump',
          'name': 'Servidor',
          'username': 'admin',
          'host': 'ssh.local',
          'port': 22,
          'authMethod': 'password',
          'hostKeyFingerprint': 'SHA256:${'A' * 43}',
        },
      ]
      ..keys = [
        {
          'id': 'generada',
          'name': 'Laptop',
          'keyType': 'ssh-ed25519',
          'generated': true,
          'publicKey': _publicKey,
          'authorizedKeysLine': 'restrict,port-forwarding $_publicKey',
        },
      ];
    await sshLaunch(
      tester,
      SshPage(gateway: gateway),
      size: const Size(1024, 1000),
    );
    await reach(tester, 'Instalar en servidor');
    await tester.tap(find.text('Instalar en servidor'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.textContaining('Sin huella'),
      ),
      findsNothing,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.textContaining('admin@ssh.local'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('restrict,port-forwarding'), findsOneWidget);
    await tester.tap(find.text('Confirmar'));
    await tester.pumpAndSettle();
    final request = gateway.calls.singleWhere(
      (call) => call.$1 == 'installSshPublicKey',
    );
    expect(request.$2, {
      'keyId': 'generada',
      'profileId': 'jump',
      'remove': false,
    });
    expect(find.text('Clave instalada'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
