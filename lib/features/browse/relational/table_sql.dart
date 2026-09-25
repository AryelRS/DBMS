import '../../../core/database_gateway.dart';

/// Los identificadores proceden del explorador y de metadatos, nunca de SQL
/// libre. Cada parte se delimita por separado según el controlador.
String quoteTableIdentifier(String value, String type) {
  if (value.isEmpty || value.length > 256 || value.contains('\u0000')) {
    throw const DatabaseException('El nombre del objeto no es válido.');
  }
  return switch (type) {
    'mysql' => '`${value.replaceAll('`', '``')}`',
    'sqlserver' => '[${value.replaceAll(']', ']]')}]',
    'postgres' => '"${value.replaceAll('"', '""')}"',
    _ => throw const DatabaseException('El motor no admite tablas SQL.'),
  };
}

String tableSelectSql({
  required String type,
  required String schema,
  required String table,
  required List<Json> columns,
  required int offset,
  int limit = 31,
}) {
  if (offset < 0 || limit < 1 || limit > 101) {
    throw const DatabaseException('La página solicitada no es válida.');
  }
  final name = [
    if (schema.isNotEmpty) schema,
    table,
  ].map((part) => quoteTableIdentifier(part, type)).join('.');
  final keys = columns
      .where((column) => column['is_primary_key'] == true)
      .map((column) => quoteTableIdentifier(column['name'] as String, type))
      .join(', ');
  final order = keys.isNotEmpty
      ? ' ORDER BY $keys'
      : type == 'sqlserver'
      ? ' ORDER BY (SELECT NULL)'
      : '';
  final page = type == 'sqlserver'
      ? ' OFFSET $offset ROWS FETCH NEXT $limit ROWS ONLY'
      : ' LIMIT $limit OFFSET $offset';
  return 'SELECT * FROM $name$order$page;';
}
