import 'package:dbms/core/app_info.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.aryel.dbms/app');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('muestra la versión instalada y marca la depuración', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'versionName': '0.2.0',
        'versionCode': 2,
        'debuggable': true,
      },
    );
    expect(await installedVersionLabel(), 'Versión 0.2.0 (2) · depuración');
  });

  test('sin marca en una compilación de publicación', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'versionName': '1.0.0',
        'versionCode': 7,
        'debuggable': false,
      },
    );
    expect(await installedVersionLabel(), 'Versión 1.0.0 (7)');
  });

  test('sin canal nativo no muestra versión', () async {
    expect(await installedVersionLabel(), isNull);
  });
}
