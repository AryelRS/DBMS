import 'package:flutter/services.dart';

/// Notificaciones opcionales: los datos de las bases nunca se envían al proveedor.
class NotificationsService {
  const NotificationsService();

  static const _channel = MethodChannel('dev.aryel.dbms/notifications');

  Future<String> status() => _invoke('status');
  Future<String> enable() => _invoke('enable');
  Future<String> disable() => _invoke('disable');

  Future<String> _invoke(String method) async {
    try {
      return await _channel.invokeMethod<String>(method) ??
          'No se pudo obtener el estado de las notificaciones.';
    } on MissingPluginException {
      return 'Las notificaciones están disponibles en Android con HMS.';
    } on PlatformException {
      return 'No se pudo completar la operación de notificaciones. Inténtalo de nuevo.';
    }
  }
}
