import 'package:dbms/core/screen_protection.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.aryel.dbms/app');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('consulta el estado guardado en Android', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getScreenProtection');
      return true;
    });
    expect(await screenProtectionEnabled(), isTrue);
  });

  test('desactivada por defecto sin canal nativo', () async {
    expect(await screenProtectionEnabled(), isFalse);
  });

  test('activarla envía el valor y aplica lo que confirme Android', () async {
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return true;
    });
    expect(await setScreenProtectionEnabled(true), isTrue);
    expect(received?.method, 'setScreenProtection');
    expect(received?.arguments, {'enabled': true});
  });

  test('sin canal nativo conserva el valor pedido', () async {
    expect(await setScreenProtectionEnabled(true), isTrue);
    expect(await setScreenProtectionEnabled(false), isFalse);
  });
}
