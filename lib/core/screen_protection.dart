import 'package:flutter/services.dart';

/// «Proteger pantalla» (S10): pide a Android que aplique `FLAG_SECURE`, para que
/// las capturas y la vista de recientes no muestren resultados de consultas.
/// Desactivada por defecto; se guarda en Android, no en la bóveda (no es un secreto).
const _channel = MethodChannel('dev.aryel.dbms/app');

Future<bool> screenProtectionEnabled({MethodChannel channel = _channel}) async {
  try {
    return await channel.invokeMethod<bool>('getScreenProtection') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Aplica el cambio de inmediato en Android (sin reiniciar) y lo persiste.
Future<bool> setScreenProtectionEnabled(
  bool enabled, {
  MethodChannel channel = _channel,
}) async {
  try {
    return await channel.invokeMethod<bool>('setScreenProtection', {
          'enabled': enabled,
        }) ??
        enabled;
  } on MissingPluginException {
    return enabled;
  } on PlatformException {
    return enabled;
  }
}
