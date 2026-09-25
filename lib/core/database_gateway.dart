import 'package:flutter/services.dart';

typedef Json = Map<String, dynamic>;

/// Contrato único con los controladores Android. Nunca registra credenciales.
abstract class DatabaseGateway {
  Future<dynamic> call(String method, [Json arguments = const {}]);
}

class NativeDatabaseGateway implements DatabaseGateway {
  static const _channel = MethodChannel('dev.aryel.dbms/database');

  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    try {
      final response = await _channel.invokeMethod<dynamic>(method, arguments);
      return response is Map ? response['data'] : response;
    } on MissingPluginException {
      throw const DatabaseException(
        'La conexión directa requiere la aplicación Android y sus controladores nativos.',
      );
    } on PlatformException catch (error) {
      throw DatabaseException(
        error.message ?? 'La operación no pudo completarse.',
      );
    }
  }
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
