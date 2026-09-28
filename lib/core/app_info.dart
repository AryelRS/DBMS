import 'package:flutter/services.dart';

/// Versión del paquete instalado, leída de Android (la de `pubspec.yaml` con la
/// que Gradle compiló el APK): «Versión 0.2.0 (2)», con «· depuración» en las
/// compilaciones depurables. `null` si no hay canal nativo (pruebas, escritorio).
Future<String?> installedVersionLabel({
  MethodChannel channel = const MethodChannel('dev.aryel.dbms/app'),
}) async {
  try {
    final info = await channel.invokeMapMethod<String, dynamic>('info');
    if (info == null) return null;
    final debug = info['debuggable'] == true ? ' · depuración' : '';
    return 'Versión ${info['versionName']} (${info['versionCode']})$debug';
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
