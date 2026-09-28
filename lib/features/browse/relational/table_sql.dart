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

/// `esquema.tabla` (o solo `tabla` sin esquema) con cada parte delimitada.
String qualifiedTableName(String type, String schema, String table) => [
  if (schema.isNotEmpty) schema,
  table,
].map((part) => quoteTableIdentifier(part, type)).join('.');

/// Etiqueta española para `table_type` (por ejemplo `TABLE`/`VIEW`).
String tableTypeLabel(String raw) {
  final upper = raw.toUpperCase();
  if (upper.contains('VIEW')) return 'Vista';
  if (upper.contains('TABLE')) return 'Tabla';
  return raw;
}

/// Si `table_type` corresponde a una vista (no editable).
bool isViewType(String raw) => raw.toUpperCase().contains('VIEW');

/// Un filtro de columna elegido por la persona usuaria, todavía sin combinar
/// en SQL. `operator` es uno de: `eq`, `ne`, `contains`, `starts`, `ends`,
/// `gt`, `ge`, `lt`, `le`, `isNull`, `notNull`.
class ColumnFilter {
  const ColumnFilter({
    required this.column,
    required this.operator,
    this.value,
  });
  final String column;
  final String operator;
  final String? value;
}

/// Operadores admitidos y su etiqueta en español, en el orden de la interfaz.
const filterOperatorLabels = {
  'eq': '= igual a',
  'ne': '≠ distinto de',
  'contains': 'contiene',
  'starts': 'empieza por',
  'ends': 'termina en',
  'gt': '> mayor que',
  'ge': '≥ mayor o igual que',
  'lt': '< menor que',
  'le': '≤ menor o igual que',
  'isNull': 'es NULL',
  'notNull': 'no es NULL',
};

/// Los operadores `isNull`/`notNull` no necesitan un valor introducido.
bool filterOperatorNeedsValue(String operator) =>
    operator != 'isNull' && operator != 'notNull';

/// Texto del chip eliminable que representa un filtro activo.
String filterChipLabel(ColumnFilter filter) {
  final label = filterOperatorLabels[filter.operator] ?? filter.operator;
  if (!filterOperatorNeedsValue(filter.operator)) {
    return '${filter.column} $label';
  }
  return '${filter.column} $label «${filter.value ?? ''}»';
}

const _comparisonOperators = {
  'eq': '=',
  'ne': '<>',
  'gt': '>',
  'ge': '>=',
  'lt': '<',
  'le': '<=',
};

/// Tipos numéricos de postgres cuyo valor se envía como `num` cuando el
/// texto introducido es un número válido (ver `ARQUITECTURA.md`).
const _postgresNumericTypes = {
  'int2',
  'int4',
  'int8',
  'smallint',
  'integer',
  'bigint',
  'numeric',
  'decimal',
  'float4',
  'float8',
  'real',
  'double precision',
  'serial',
  'bigserial',
  'smallserial',
};

bool _isPostgresNumeric(String dataType) => _postgresNumericTypes.contains(
  dataType.toLowerCase().split('(').first.trim(),
);

/// Tipos de texto de postgres: se comparan sin conversión (usan índices).
const _postgresTextTypes = {
  'text',
  'varchar',
  'character varying',
  'bpchar',
  'char',
  'character',
  'name',
  'citext',
};

bool _isPostgresText(String dataType) =>
    _postgresTextTypes.contains(dataType.toLowerCase().split('(').first.trim());

bool _isPostgresBoolean(String dataType) {
  final base = dataType.toLowerCase().split('(').first.trim();
  return base == 'boolean' || base == 'bool';
}

bool? _parseBool(String value) {
  final text = value.trim().toLowerCase();
  if (const ['true', 't', '1', 'sí', 'si', 'yes'].contains(text)) return true;
  if (const ['false', 'f', '0', 'no'].contains(text)) return false;
  return null;
}

/// Escapa `!`, `%` y `_` con el carácter de escape `!` para `LIKE ... ESCAPE '!'`.
String escapeLikeValue(String value) =>
    value.replaceAll('!', '!!').replaceAll('%', '!%').replaceAll('_', '!_');

/// Fragmento SQL parametrizado de un filtro y sus valores aparte (nunca
/// concatenados en el texto). `column` es los metadatos de la columna
/// filtrada (de `metadata` con `kind: columns`), usados para decidir el tipo
/// del parámetro en postgres.
({String sql, List<dynamic> parameters}) buildFilterClause({
  required ColumnFilter filter,
  required String type,
  required Json column,
}) {
  final name = quoteTableIdentifier(filter.column, type);
  final dataType = '${column['data_type'] ?? ''}';
  if (filter.operator == 'isNull') {
    return (sql: '$name IS NULL', parameters: const []);
  }
  if (filter.operator == 'notNull') {
    return (sql: '$name IS NOT NULL', parameters: const []);
  }
  final value = filter.value ?? '';
  if (filter.operator == 'contains' ||
      filter.operator == 'starts' ||
      filter.operator == 'ends') {
    final escaped = escapeLikeValue(value);
    final pattern = filter.operator == 'contains'
        ? '%$escaped%'
        : filter.operator == 'starts'
        ? '$escaped%'
        : '%$escaped';
    // pgJDBC envía el patrón como varchar: fechas, uuid, json o números
    // necesitan `CAST(... AS TEXT)` para admitir LIKE.
    final needsCast = type == 'postgres' && !_isPostgresText(dataType);
    final target = needsCast ? 'CAST($name AS TEXT)' : name;
    return (sql: "$target LIKE ? ESCAPE '!'", parameters: [pattern]);
  }
  final op = _comparisonOperators[filter.operator];
  if (op == null) {
    throw const DatabaseException('El operador de filtro no es válido.');
  }
  if (type == 'postgres') {
    if (_isPostgresBoolean(dataType)) {
      final parsed = _parseBool(value);
      if (parsed != null) return (sql: '$name $op ?', parameters: [parsed]);
      return (sql: 'CAST($name AS TEXT) $op ?', parameters: [value]);
    }
    if (_isPostgresNumeric(dataType)) {
      final number = num.tryParse(value);
      if (number != null) return (sql: '$name $op ?', parameters: [number]);
    }
    if (_isPostgresText(dataType)) {
      return (sql: '$name $op ?', parameters: [value]);
    }
    return (sql: 'CAST($name AS TEXT) $op ?', parameters: [value]);
  }
  // MySQL/MariaDB y SQL Server aceptan `col op ?` con el valor como texto.
  return (sql: '$name $op ?', parameters: [value]);
}

/// Construye la página `SELECT` de una tabla: filtros combinados con `AND`,
/// orden por `sortColumn`/`sortDirection` (`asc`/`desc`/`none`) con desempate
/// por clave primaria, y paginación por `limit`/`offset`. Devuelve el SQL
/// nativo con `?` posicionales y la lista de parámetros en el mismo orden,
/// sin concatenar ningún valor en el texto. `limit` admite un centinela
/// (por ejemplo, tamaño de página + 1) para detectar «hay más filas».
({String sql, List<dynamic> parameters}) buildTableQuery({
  required String type,
  required String schema,
  required String table,
  required List<Json> columns,
  List<ColumnFilter> filters = const [],
  String? sortColumn,
  String sortDirection = 'none',
  required int offset,
  int limit = 31,
}) {
  if (offset < 0 || limit < 1 || limit > 101) {
    throw const DatabaseException('La página solicitada no es válida.');
  }
  final name = qualifiedTableName(type, schema, table);
  final parameters = <dynamic>[];
  final whereParts = <String>[];
  for (final filter in filters) {
    final column = columns.firstWhere(
      (candidate) => candidate['name'] == filter.column,
      orElse: () =>
          throw const DatabaseException('Columna de filtro no reconocida.'),
    );
    final clause = buildFilterClause(
      filter: filter,
      type: type,
      column: column,
    );
    whereParts.add(clause.sql);
    parameters.addAll(clause.parameters);
  }
  final where = whereParts.isEmpty ? '' : ' WHERE ${whereParts.join(' AND ')}';
  final keyNames = columns
      .where((column) => column['is_primary_key'] == true)
      .map((column) => column['name'] as String)
      .toList();
  final orderParts = <String>[];
  if (sortColumn != null && sortDirection != 'none') {
    final direction = sortDirection == 'desc' ? ' DESC' : ' ASC';
    orderParts.add('${quoteTableIdentifier(sortColumn, type)}$direction');
    // Desempate estable: columnas PK restantes, sin duplicar la ya elegida.
    orderParts.addAll(
      keyNames
          .where((key) => key != sortColumn)
          .map((key) => quoteTableIdentifier(key, type)),
    );
  } else if (keyNames.isNotEmpty) {
    orderParts.addAll(keyNames.map((key) => quoteTableIdentifier(key, type)));
  }
  final order = orderParts.isNotEmpty
      ? ' ORDER BY ${orderParts.join(', ')}'
      : type == 'sqlserver'
      ? ' ORDER BY (SELECT NULL)'
      : '';
  final page = type == 'sqlserver'
      ? ' OFFSET $offset ROWS FETCH NEXT $limit ROWS ONLY'
      : ' LIMIT $limit OFFSET $offset';
  return (sql: 'SELECT * FROM $name$where$order$page;', parameters: parameters);
}

/// Igual que [buildTableQuery] (mismos filtros y orden), pero sin
/// `LIMIT`/`OFFSET`: para «Exportar todo», que vuelve a ejecutar la consulta
/// completa en modo lectura.
({String sql, List<dynamic> parameters}) buildTableExportQuery({
  required String type,
  required String schema,
  required String table,
  required List<Json> columns,
  List<ColumnFilter> filters = const [],
  String? sortColumn,
  String sortDirection = 'none',
}) {
  final name = qualifiedTableName(type, schema, table);
  final parameters = <dynamic>[];
  final whereParts = <String>[];
  for (final filter in filters) {
    final column = columns.firstWhere(
      (candidate) => candidate['name'] == filter.column,
      orElse: () =>
          throw const DatabaseException('Columna de filtro no reconocida.'),
    );
    final clause = buildFilterClause(
      filter: filter,
      type: type,
      column: column,
    );
    whereParts.add(clause.sql);
    parameters.addAll(clause.parameters);
  }
  final where = whereParts.isEmpty ? '' : ' WHERE ${whereParts.join(' AND ')}';
  final keyNames = columns
      .where((column) => column['is_primary_key'] == true)
      .map((column) => column['name'] as String)
      .toList();
  final orderParts = <String>[];
  if (sortColumn != null && sortDirection != 'none') {
    final direction = sortDirection == 'desc' ? ' DESC' : ' ASC';
    orderParts.add('${quoteTableIdentifier(sortColumn, type)}$direction');
    orderParts.addAll(
      keyNames
          .where((key) => key != sortColumn)
          .map((key) => quoteTableIdentifier(key, type)),
    );
  } else if (keyNames.isNotEmpty) {
    orderParts.addAll(keyNames.map((key) => quoteTableIdentifier(key, type)));
  }
  final order = orderParts.isNotEmpty
      ? ' ORDER BY ${orderParts.join(', ')}'
      : '';
  return (sql: 'SELECT * FROM $name$where$order;', parameters: parameters);
}

/// SQL de plantilla para abrir la tabla en la consola (sin parámetros).
String openTableConsoleSql(String type, String schema, String table) {
  final name = qualifiedTableName(type, schema, table);
  return type == 'sqlserver'
      ? 'SELECT TOP 100 * FROM $name;'
      : 'SELECT * FROM $name LIMIT 100;';
}

/// Si la base genera el valor de la columna (autoincremento, secuencia o
/// identidad), a partir de `extra`/`column_default` de los metadatos.
bool columnAutoGenerates(Json column) {
  final extra = '${column['extra'] ?? ''}';
  final def = '${column['column_default'] ?? ''}'.toLowerCase();
  return extra == 'YES' ||
      def.startsWith('nextval(') ||
      def.contains('identity');
}

/// Columna que exige un valor al insertar: no admite NULL y la base no lo
/// genera ni tiene valor predeterminado. «Omitir» acabaría en NULL y el
/// servidor rechazaría la fila.
bool columnRequiresValue(Json column) =>
    column['is_nullable'] != true &&
    !columnAutoGenerates(column) &&
    '${column['column_default'] ?? ''}'.isEmpty;

final _nonTextualType = RegExp(
  r'int|serial|numeric|decimal|real|double|float|money|bool|bit|date|time|uuid|json|bytea|blob|binary',
  caseSensitive: false,
);

/// Un texto vacío solo es un valor válido en columnas de texto; en números,
/// fechas o booleanos no significa nada (y NULL tiene su propia opción).
bool columnAcceptsEmptyText(Json column) =>
    !_nonTextualType.hasMatch('${column['data_type'] ?? ''}');

/// Modo inicial (`omit`/`value`) del selector de inserción para una columna.
String initialInsertMode(Json column) =>
    columnRequiresValue(column) ? 'value' : 'omit';

/// Problemas de un borrador de fila antes de añadirlo a pendientes, por
/// columna. [modes] tiene `omit`, `value` o `null` y [texts] lo escrito.
Map<String, String> rowDraftErrors({
  required List<Json> columns,
  required Map<String, String> modes,
  required Map<String, String> texts,
  required bool inserting,
}) {
  final errors = <String, String>{};
  for (final column in columns) {
    final name = '${column['name']}';
    final mode = modes[name] ?? 'omit';
    if (inserting && mode == 'omit' && columnRequiresValue(column)) {
      errors[name] =
          'Obligatoria: no admite NULL ni tiene valor predeterminado.';
    } else if (mode == 'value' &&
        (texts[name] ?? '').trim().isEmpty &&
        !columnAcceptsEmptyText(column)) {
      errors[name] = 'Escribe un valor para ${column['data_type']}.';
    }
  }
  return errors;
}

/// Aviso junto al selector de inserción cuando el modo inicial es «Omitir».
String? insertModeHint(Json column) {
  if (columnAutoGenerates(column)) return 'La base genera el valor.';
  final def = '${column['column_default'] ?? ''}';
  if (def.isNotEmpty) return 'Predeterminado: $def';
  return null;
}

/// Convierte de forma segura un valor dinámico (por ejemplo, procedente del
/// canal de plataforma como `Map<Object?, Object?>`) a `Json`. Un cast
/// directo `as Json?` falla en tiempo de ejecución para esos mapas porque los
/// genéricos de `Map` son invariantes.
Json _asJson(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

/// Resumen legible de un cambio en cola, para la revisión previa a confirmar.
String changeSummary(Json change) {
  final kind = change['kind'];
  if (kind == 'insert') {
    final values = _asJson(change['values']);
    if (values.isEmpty) return 'Insertar fila con valores predeterminados';
    final fields = values.entries
        .map((entry) => '${entry.key} = ${entry.value ?? 'NULL'}')
        .join(', ');
    return 'Insertar fila: $fields';
  }
  final pk = _asJson(change['primaryKey']);
  final pkText = pk.entries
      .map((entry) => '${entry.key} = ${entry.value}')
      .join(', ');
  if (kind == 'delete') return 'Eliminar fila ($pkText)';
  final values = _asJson(change['values']);
  final fields = values.entries
      .map((entry) => '${entry.key} → ${entry.value ?? 'NULL'}')
      .join(', ');
  return 'Actualizar fila ($pkText): $fields';
}

/// SQL nativo equivalente a un cambio en cola de `tableTransaction`, con sus
/// parámetros aparte (nunca concatenados), solo para la vista previa: el
/// motor Android vuelve a construir y validar la sentencia real.
({String sql, List<dynamic> parameters}) changeSqlPreview({
  required String type,
  required String schema,
  required String table,
  required Json change,
}) {
  final name = qualifiedTableName(type, schema, table);
  final kind = change['kind'];
  if (kind == 'insert') {
    final values = _asJson(change['values']);
    if (values.isEmpty) {
      return (
        sql: type == 'mysql'
            ? 'INSERT INTO $name () VALUES ();'
            : 'INSERT INTO $name DEFAULT VALUES;',
        parameters: const [],
      );
    }
    final cols = values.keys
        .map((c) => quoteTableIdentifier(c, type))
        .join(', ');
    final placeholders = List.filled(values.length, '?').join(', ');
    return (
      sql: 'INSERT INTO $name ($cols) VALUES ($placeholders);',
      parameters: values.values.toList(),
    );
  }
  final pk = _asJson(change['primaryKey']);
  final pkClause = pk.keys
      .map((c) => '${quoteTableIdentifier(c, type)} = ?')
      .join(' AND ');
  if (kind == 'delete') {
    return (
      sql: 'DELETE FROM $name WHERE $pkClause;',
      parameters: pk.values.toList(),
    );
  }
  final values = _asJson(change['values']);
  final setClause = values.keys
      .map((c) => '${quoteTableIdentifier(c, type)} = ?')
      .join(', ');
  return (
    sql: 'UPDATE $name SET $setClause WHERE $pkClause;',
    parameters: [...values.values, ...pk.values],
  );
}
