import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'widgets.dart';

typedef Json = Map<String, dynamic>;

/// Contrato único con los controladores Android. Nunca registra credenciales.
abstract class DatabaseGateway {
  Future<dynamic> call(String method, [Json arguments = const {}]);
}

/// Código de error propio (S6) que Android usa cuando un salto SSH no tiene la
/// huella del servidor fijada: la conexión no llegó a usarse (confianza en el
/// primer uso). `details` trae `fingerprint`, `profileId` y `profileName`.
const _sshUnknownHostKeyCode = 'ssh_unknown_host_key';

class NativeDatabaseGateway implements DatabaseGateway {
  static const _channel = MethodChannel('dev.aryel.dbms/database');

  /// Punto único para mostrar el diálogo de confianza en el primer uso SSH
  /// (S6) sin repetirlo en cada pantalla: toda llamada al canal pasa por aquí.
  /// `MaterialApp` lo asigna como `navigatorKey` para tener un `BuildContext`
  /// con el que abrir el diálogo desde esta capa, fuera del árbol de widgets.
  static final navigatorKey = GlobalKey<NavigatorState>();

  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) =>
      _call(method, arguments, allowHostKeyPrompt: true);

  Future<dynamic> _call(
    String method,
    Json arguments, {
    required bool allowHostKeyPrompt,
  }) async {
    try {
      final response = await _channel.invokeMethod<dynamic>(method, arguments);
      return response is Map ? response['data'] : response;
    } on MissingPluginException {
      throw const DatabaseException(
        'La conexión directa requiere la aplicación Android y sus controladores nativos.',
      );
    } on PlatformException catch (error) {
      if (allowHostKeyPrompt && error.code == _sshUnknownHostKeyCode) {
        final retried = await _resolveUnknownHostKey(method, arguments, error);
        if (retried != null) return retried.value;
      }
      throw DatabaseException(
        error.message ?? 'La operación no pudo completarse.',
      );
    }
  }

  /// Muestra la confirmación de huella y, si se acepta, la guarda y reintenta
  /// la llamada original una única vez (sin volver a ofrecer el diálogo).
  /// Devuelve `null` si no pudo resolverse: el llamador lanza el error original.
  Future<_Retried?> _resolveUnknownHostKey(
    String method,
    Json arguments,
    PlatformException error,
  ) async {
    final context = navigatorKey.currentContext;
    if (context == null) return null;
    final details = error.details is Map
        ? Map<String, dynamic>.from(error.details as Map)
        : const <String, dynamic>{};
    final fingerprint = details['fingerprint'] as String? ?? '';
    final profileId = details['profileId'] as String? ?? '';
    final profileName = details['profileName'] as String? ?? '';
    if (fingerprint.isEmpty) return null;

    final accepted = await confirmSshHostKey(
      context,
      fingerprint: fingerprint,
      hopName: profileName.isEmpty ? 'El salto SSH' : profileName,
    );
    if (!accepted) return null;

    if (profileId.isNotEmpty) {
      // Salto ya guardado: se fija la huella en su perfil y se repite la misma
      // llamada; applyToConnection en Android volverá a leerla del perfil.
      await _call(
        'pinSshHostKey',
        {'profileId': profileId, 'fingerprint': fingerprint},
        allowHostKeyPrompt: false,
      );
      return _Retried(
        await _call(method, arguments, allowHostKeyPrompt: false),
      );
    }

    final draftProfile = arguments['profile'];
    if (draftProfile is Map) {
      // Salto sin guardar (se está probando desde su propio formulario): la
      // huella confirmada se incluye en el mismo borrador antes de reintentar.
      final retryArguments = Map<String, dynamic>.from(arguments);
      retryArguments['profile'] = {
        ...Map<String, dynamic>.from(draftProfile),
        'hostKeyFingerprint': fingerprint,
      };
      return _Retried(
        await _call(method, retryArguments, allowHostKeyPrompt: false),
      );
    }

    // Sin perfil guardado ni borrador que completar: no hay dónde fijar la
    // huella. El llamador recibe el error original explicando que falta guardar
    // el salto.
    return null;
  }
}

/// Distingue «no se pudo reintentar» (`null`) de «se reintentó y devolvió
/// `null`»: un `Future<dynamic>?` no podría hacerlo por sí solo.
class _Retried {
  const _Retried(this.value);
  final dynamic value;
}

class DatabaseException implements Exception {
  const DatabaseException(this.message);
  final String message;
  @override
  String toString() => message;
}

Json jsonMap(dynamic value) => Map<String, dynamic>.from(value as Map);
List<Json> jsonList(dynamic value) => (value as List).map(jsonMap).toList();

const databaseTypes = {
  'postgres': 'PostgreSQL',
  'mysql': 'MySQL / MariaDB',
  'sqlserver': 'SQL Server',
  'redis': 'Redis',
  'mongodb': 'MongoDB',
  'etcd': 'etcd',
};
const databasePorts = {
  'postgres': 5432,
  'mysql': 3306,
  'sqlserver': 1433,
  'redis': 6379,
  'mongodb': 27017,
  'etcd': 2379,
};
bool isRelational(Json connection) =>
    ['postgres', 'mysql', 'sqlserver'].contains(connection['dbType']);
