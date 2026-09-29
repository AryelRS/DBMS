/// Modelo puro del diseñador de tablas: borrador, tipos cerrados por
/// dialecto, validación en español y generación de sentencias DDL.
///
/// No importa Flutter ni conoce el puente: las páginas del diseñador
/// (`table_designer_page.dart`, `table_structure_tab.dart`) leen y mutan
/// estos borradores y envían las sentencias generadas al método `script`.
/// El motor Android vuelve a validar todo: este archivo solo evita enviar
/// SQL evidentemente inválido o con identificadores mal delimitados.
library;

import '../../../core/database_gateway.dart';
import 'table_sql.dart';

/// El diseñador visual solo se ofrece en los motores comprobados en un
/// teléfono real por el coordinador. SQL Server queda pendiente de
/// validación: no se generan sentencias para ese motor.
bool supportsTableDesigner(String type) =>
    type == 'postgres' || type == 'mysql';

/// Tipos de datos admitidos por motor. Una lista cerrada evita que el tipo
/// se concatene como texto libre dentro del DDL generado.
const Map<String, List<String>> tableColumnTypes = {
  'postgres': [
    'BIGINT',
    'INTEGER',
    'SMALLINT',
    'NUMERIC',
    'REAL',
    'DOUBLE PRECISION',
    'VARCHAR',
    'CHAR',
    'TEXT',
    'BOOLEAN',
    'DATE',
    'TIME',
    'TIMESTAMP',
    'TIMESTAMPTZ',
    'UUID',
    'JSON',
    'JSONB',
    'BYTEA',
  ],
  'mysql': [
    'BIGINT',
    'INT',
    'SMALLINT',
    'TINYINT',
    'DECIMAL',
    'FLOAT',
    'DOUBLE',
    'VARCHAR',
    'CHAR',
    'TEXT',
    'LONGTEXT',
    'BOOLEAN',
    'DATE',
    'TIME',
    'DATETIME',
    'TIMESTAMP',
    'JSON',
    'BLOB',
  ],
};

/// Tipos que admiten autoincremento en cada motor.
const Map<String, Set<String>> autoIncrementColumnTypes = {
  'postgres': {'BIGINT', 'INTEGER', 'SMALLINT'},
  'mysql': {'BIGINT', 'INT', 'SMALLINT', 'TINYINT'},
};

/// Acciones `ON UPDATE`/`ON DELETE`; cadena vacía usa el comportamiento
/// predeterminado del motor (sin cláusula).
const List<String> referentialActions = [
  '',
  'CASCADE',
  'SET NULL',
  'RESTRICT',
  'NO ACTION',
];
const referentialActionLabels = {
  '': 'Predeterminada del motor',
  'CASCADE': 'CASCADE',
  'SET NULL': 'SET NULL',
  'RESTRICT': 'RESTRICT',
  'NO ACTION': 'NO ACTION',
};

/// Modo del valor predeterminado de una columna.
const columnDefaultModeLabels = {
  'none': 'Ninguno',
  'literal': 'Valor literal',
  'expression': 'Expresión avanzada',
};

/// Tipo del literal cuando `defaultMode == 'literal'`.
const columnDefaultLiteralTypeLabels = {
  'text': 'Texto',
  'number': 'Número',
  'boolean': 'Verdadero/falso',
};

final RegExp _positiveInt = RegExp(r'^[1-9]\d*$');
final RegExp _nonNegativeInt = RegExp(r'^\d+$');
final RegExp _mysqlOptionWord = RegExp(r'^[A-Za-z0-9_]+$');

/// Borrador de una columna, sea de una tabla nueva o de un `ADD COLUMN`.
class ColumnDraft {
  ColumnDraft({String? dataType}) : dataType = dataType ?? '';
  String name = '';
  String dataType;
  String length = '';
  String scale = '';
  bool nullable = true;
  bool primaryKey = false;
  bool autoIncrement = false;
  bool unique = false;

  /// `none` | `literal` | `expression`.
  String defaultMode = 'none';

  /// `text` | `number` | `boolean`; solo se usa con `defaultMode == literal`.
  String defaultLiteralType = 'text';

  /// Texto introducido para el literal o la expresión avanzada.
  String defaultValue = '';
  String comment = '';
}

/// Borrador de un índice (nuevo o de una tabla existente).
class IndexDraft {
  String name = '';
  bool unique = false;
  List<String> columns = [];
}

/// Borrador de una clave foránea (nueva o de una tabla existente). Una clave
/// compuesta tiene varios pares: `columns[i]` referencia `referenceColumns[i]`.
class ForeignKeyDraft {
  String name = '';
  final List<String> columns = [''];
  String referenceSchema = '';
  String referenceTable = '';
  final List<String> referenceColumns = [''];
  String onUpdate = '';
  String onDelete = '';

  /// Primer par, para claves de una sola columna.
  String get column => columns.first;
  set column(String value) => columns[0] = value;
  String get referenceColumn => referenceColumns.first;
  set referenceColumn(String value) => referenceColumns[0] = value;

  void addPair() {
    columns.add('');
    referenceColumns.add('');
  }

  void removePair(int index) {
    if (columns.length <= 1) return;
    columns.removeAt(index);
    referenceColumns.removeAt(index);
  }

  /// Al cambiar de tabla referenciada, las columnas elegidas dejan de valer.
  void clearReferenceColumns() {
    for (var i = 0; i < referenceColumns.length; i++) {
      referenceColumns[i] = '';
    }
  }
}

/// Valida los campos de una clave foránea: nombre, tabla, pares completos,
/// columnas sin repetir y, si se indican, existentes en la tabla.
List<String> validateForeignKeyDraft(
  ForeignKeyDraft fk, {
  required String label,
  Set<String>? tableColumns,
}) {
  final errors = <String>[];
  final pairsComplete = List.generate(
    fk.columns.length,
    (i) =>
        fk.columns[i].trim().isNotEmpty &&
        fk.referenceColumns[i].trim().isNotEmpty,
  ).every((complete) => complete);
  if (fk.name.trim().isEmpty ||
      fk.referenceTable.trim().isEmpty ||
      !pairsComplete) {
    errors.add(
      '$label: completa nombre, columna, tabla referenciada y columna referenciada.',
    );
  }
  bool repeated(List<String> values) {
    final names = values
        .map((value) => value.trim().toLowerCase())
        .where((value) => value.isNotEmpty)
        .toList();
    return names.toSet().length != names.length;
  }

  if (repeated(fk.columns)) {
    errors.add('$label: una columna no puede repetirse en la clave.');
  }
  if (repeated(fk.referenceColumns)) {
    errors.add('$label: una columna referenciada no puede repetirse.');
  }
  if (tableColumns != null) {
    for (final column in fk.columns) {
      if (column.trim().isNotEmpty &&
          !tableColumns.contains(column.trim().toLowerCase())) {
        errors.add('$label: la columna «$column» no existe en la tabla.');
      }
    }
  }
  return errors;
}

/// Clave foránea leída de los metadatos, con sus columnas en orden. El
/// puente devuelve una fila por columna (`seq`); aquí se agrupan por nombre.
class ForeignKeyInfo {
  ForeignKeyInfo({
    required this.name,
    required this.refSchema,
    required this.refTable,
    required this.onUpdate,
    required this.onDelete,
  });
  final String name, refSchema, refTable, onUpdate, onDelete;
  final List<String> columns = [];
  final List<String> refColumns = [];

  String get targetLabel =>
      [refSchema, refTable].where((value) => value.isNotEmpty).join('.');

  String get summary {
    final actions = [
      if (onDelete.isNotEmpty && onDelete != 'NO ACTION') 'ON DELETE $onDelete',
      if (onUpdate.isNotEmpty && onUpdate != 'NO ACTION') 'ON UPDATE $onUpdate',
    ];
    return '${columns.join(', ')} → $targetLabel (${refColumns.join(', ')})'
        '${actions.isEmpty ? '' : ' · ${actions.join(' · ')}'}';
  }
}

List<ForeignKeyInfo> groupForeignKeys(List<Json> rows) {
  final sorted = [...rows]
    ..sort(
      (a, b) => ((a['seq'] as num?) ?? 0).compareTo((b['seq'] as num?) ?? 0),
    );
  final byName = <String, ForeignKeyInfo>{};
  for (final row in sorted) {
    final key = byName.putIfAbsent(
      '${row['name'] ?? ''}',
      () => ForeignKeyInfo(
        name: '${row['name'] ?? ''}',
        refSchema: '${row['ref_schema'] ?? ''}',
        refTable: '${row['ref_table'] ?? ''}',
        onUpdate: '${row['on_update'] ?? ''}',
        onDelete: '${row['on_delete'] ?? ''}',
      ),
    );
    key.columns.add('${row['column'] ?? ''}');
    key.refColumns.add('${row['ref_column'] ?? ''}');
  }
  // Conserva el orden en que el servidor listó las claves.
  final order = <String>[];
  for (final row in rows) {
    final name = '${row['name'] ?? ''}';
    if (!order.contains(name)) order.add(name);
  }
  return [for (final name in order) byName[name]!];
}

/// Borrador completo de `CREATE TABLE`.
class CreateTableDraft {
  CreateTableDraft({required this.schema});
  String name = '';
  String schema;
  String comment = '';
  List<ColumnDraft> columns = [];
  List<IndexDraft> indexes = [];
  List<ForeignKeyDraft> foreignKeys = [];

  /// Opciones exclusivas de MySQL/MariaDB.
  String engine = 'InnoDB';
  String charset = 'utf8mb4';
  String collation = '';
}

/// Borrador con una columna inicial de tipo entero, útil como punto de
/// partida del diseñador («Nueva tabla»).
CreateTableDraft newTableDraft(String schema, String type) {
  final draft = CreateTableDraft(schema: schema);
  final id = ColumnDraft(dataType: _defaultIntegerType(type))
    ..name = 'id'
    ..nullable = false
    ..primaryKey = true
    ..autoIncrement = true;
  draft.columns.add(id);
  return draft;
}

String _defaultIntegerType(String type) =>
    tableColumnTypes[type]?.contains('BIGINT') == true ? 'BIGINT' : 'INTEGER';

bool? _parseBoolLiteral(String value) {
  final text = value.trim().toLowerCase();
  if (text == 'true') return true;
  if (text == 'false') return false;
  return null;
}

/// Valida los campos propios de una columna (nombre, tipo, longitud/escala,
/// autoincremento y valor predeterminado), sin comprobar duplicados frente a
/// otras columnas: eso depende del contexto (tabla nueva o existente) y lo
/// resuelve quien llama.
List<String> validateColumnDraft(
  ColumnDraft column,
  String type, {
  String? label,
}) {
  final errors = <String>[];
  final name = column.name.trim();
  final tag = label ?? (name.isEmpty ? 'La columna' : 'La columna «$name»');
  if (name.isEmpty) {
    errors.add('Escribe el nombre de la columna.');
  } else if (name.length > 256 || name.contains('\u0000')) {
    errors.add('$tag tiene un nombre no válido.');
  }
  final allowedTypes = tableColumnTypes[type];
  final dataType = column.dataType.trim().toUpperCase();
  if (dataType.isEmpty) {
    errors.add('$tag: elige un tipo de dato.');
  } else if (allowedTypes == null || !allowedTypes.contains(dataType)) {
    errors.add(
      '$tag: el tipo «${column.dataType}» no está permitido en este motor.',
    );
  }
  final length = column.length.trim();
  final scale = column.scale.trim();
  if (scale.isNotEmpty && length.isEmpty) {
    errors.add('$tag: indica la longitud si defines una escala.');
  }
  if (length.isNotEmpty && !_positiveInt.hasMatch(length)) {
    errors.add('$tag: la longitud debe ser un entero positivo.');
  }
  if (scale.isNotEmpty && !_nonNegativeInt.hasMatch(scale)) {
    errors.add('$tag: la escala debe ser un entero no negativo.');
  }
  if (_positiveInt.hasMatch(length) &&
      _nonNegativeInt.hasMatch(scale) &&
      int.parse(scale) > int.parse(length)) {
    errors.add('$tag: la escala no puede superar la longitud.');
  }
  if (column.autoIncrement) {
    final allowedAuto = autoIncrementColumnTypes[type] ?? const {};
    if (!allowedAuto.contains(dataType)) {
      errors.add(
        '$tag: el tipo «${column.dataType}» no admite autoincremento.',
      );
    }
  }
  if (column.defaultMode == 'literal') {
    if (column.defaultLiteralType == 'number' &&
        num.tryParse(column.defaultValue.trim()) == null) {
      errors.add('$tag: el valor predeterminado numérico no es válido.');
    }
    if (column.defaultLiteralType == 'boolean' &&
        _parseBoolLiteral(column.defaultValue) == null) {
      errors.add('$tag: elige verdadero o falso para el valor predeterminado.');
    }
    if (column.defaultLiteralType == 'text' &&
        column.defaultValue.contains('\u0000')) {
      errors.add('$tag: el valor predeterminado de texto no es válido.');
    }
  }
  if (column.defaultMode == 'expression' &&
      column.defaultValue.trim().isEmpty) {
    errors.add('$tag: escribe la expresión predeterminada o elige «Ninguno».');
  }
  return errors;
}

/// Valida un borrador completo de `CREATE TABLE`: nombres, duplicados sin
/// distinguir mayúsculas, columnas de índices/FK existentes y nombres de
/// restricción únicos.
List<String> validateCreateTableDraft(CreateTableDraft draft, String type) {
  final errors = <String>[];
  if (!supportsTableDesigner(type)) {
    errors.add('Este motor no admite todavía el diseñador visual de tablas.');
    return errors;
  }
  final name = draft.name.trim();
  if (name.isEmpty) {
    errors.add('Escribe el nombre de la tabla.');
  } else if (name.length > 256 || name.contains('\u0000')) {
    errors.add('El nombre de la tabla no es válido.');
  }
  if (draft.columns.isEmpty) {
    errors.add('Añade al menos una columna.');
  }
  final columnNames = <String>{};
  for (var i = 0; i < draft.columns.length; i++) {
    final column = draft.columns[i];
    final trimmed = column.name.trim();
    final label = trimmed.isEmpty
        ? 'La columna ${i + 1}'
        : 'La columna «$trimmed»';
    errors.addAll(validateColumnDraft(column, type, label: label));
    if (trimmed.isNotEmpty) {
      final key = trimmed.toLowerCase();
      if (columnNames.contains(key)) {
        errors.add('El nombre de columna «$trimmed» está repetido.');
      }
      columnNames.add(key);
    }
  }
  final objectNames = <String>{};
  for (var i = 0; i < draft.indexes.length; i++) {
    final index = draft.indexes[i];
    final trimmed = index.name.trim();
    final label = trimmed.isEmpty
        ? 'El índice ${i + 1}'
        : 'El índice «$trimmed»';
    if (trimmed.isEmpty) errors.add('$label: escribe un nombre.');
    if (index.columns.isEmpty) {
      errors.add('$label: elige al menos una columna.');
    }
    for (final column in index.columns) {
      if (!columnNames.contains(column.toLowerCase())) {
        errors.add('$label: la columna «$column» no existe en la tabla.');
      }
    }
    if (trimmed.isNotEmpty) {
      final key = trimmed.toLowerCase();
      if (objectNames.contains(key)) {
        errors.add('El nombre de restricción «$trimmed» está repetido.');
      }
      objectNames.add(key);
    }
  }
  for (var i = 0; i < draft.foreignKeys.length; i++) {
    final fk = draft.foreignKeys[i];
    final trimmed = fk.name.trim();
    final label = trimmed.isEmpty
        ? 'La clave foránea ${i + 1}'
        : 'La clave foránea «$trimmed»';
    errors.addAll(
      validateForeignKeyDraft(fk, label: label, tableColumns: columnNames),
    );
    if (trimmed.isNotEmpty) {
      final key = trimmed.toLowerCase();
      if (objectNames.contains(key)) {
        errors.add('El nombre de restricción «$trimmed» está repetido.');
      }
      objectNames.add(key);
    }
  }
  if (type == 'mysql') {
    for (final entry in {
      'motor de almacenamiento': draft.engine,
      'juego de caracteres': draft.charset,
      'colación': draft.collation,
    }.entries) {
      final value = entry.value.trim();
      if (value.isNotEmpty && !_mysqlOptionWord.hasMatch(value)) {
        errors.add('El ${entry.key} solo admite letras, números y guion bajo.');
      }
    }
  }
  return errors.toSet().toList();
}

/// Literal de texto con `'` duplicada y, en MySQL, `\` también duplicada
/// (evita que una barra invertida final rompa el escape de la comilla).
String sqlTextLiteral(String value, String type) {
  var escaped = value;
  if (type == 'mysql') escaped = escaped.replaceAll('\\', '\\\\');
  escaped = escaped.replaceAll("'", "''");
  return "'$escaped'";
}

String? _defaultClause(ColumnDraft column, String type) {
  switch (column.defaultMode) {
    case 'literal':
      switch (column.defaultLiteralType) {
        case 'number':
          return column.defaultValue.trim();
        case 'boolean':
          return _parseBoolLiteral(column.defaultValue) == true
              ? 'TRUE'
              : 'FALSE';
        default:
          return sqlTextLiteral(column.defaultValue, type);
      }
    case 'expression':
      return column.defaultValue.trim();
    default:
      return null;
  }
}

/// MySQL solo admite en estos tipos un predeterminado como expresión entre
/// paréntesis (`DEFAULT ('texto')`, MySQL 8.0.13+ y MariaDB 10.2+); el
/// literal sin paréntesis se rechaza.
const _mysqlExpressionDefaultTypes = {'TEXT', 'LONGTEXT', 'BLOB', 'JSON'};

String _columnType(ColumnDraft column, String type) {
  final base = column.dataType.trim().toUpperCase();
  final length = column.length.trim();
  final scale = column.scale.trim();
  if (length.isEmpty) return base;
  return scale.isEmpty ? '$base($length)' : '$base($length, $scale)';
}

String _columnDefinition(ColumnDraft column, String type) {
  final name = quoteTableIdentifier(column.name.trim(), type);
  final parts = <String>[name, _columnType(column, type)];
  if (column.autoIncrement) {
    if (type == 'postgres') parts.add('GENERATED BY DEFAULT AS IDENTITY');
    if (type == 'mysql') parts.add('AUTO_INCREMENT');
  }
  if (!column.nullable || column.primaryKey) parts.add('NOT NULL');
  if (column.unique && !column.primaryKey) parts.add('UNIQUE');
  final defaultClause = _defaultClause(column, type);
  if (defaultClause != null && defaultClause.isNotEmpty) {
    final wrap =
        type == 'mysql' &&
        column.defaultMode == 'literal' &&
        _mysqlExpressionDefaultTypes.contains(
          column.dataType.trim().toUpperCase(),
        );
    parts.add(wrap ? 'DEFAULT ($defaultClause)' : 'DEFAULT $defaultClause');
  }
  if (type == 'mysql' && column.comment.trim().isNotEmpty) {
    parts.add('COMMENT ${sqlTextLiteral(column.comment.trim(), type)}');
  }
  return parts.join(' ');
}

String _foreignKeyDefinition(ForeignKeyDraft fk, String type) {
  final name = quoteTableIdentifier(fk.name.trim(), type);
  String columnList(List<String> names) => names
      .map((column) => quoteTableIdentifier(column.trim(), type))
      .join(', ');
  final column = columnList(fk.columns);
  final target = qualifiedTableName(
    type,
    fk.referenceSchema.trim(),
    fk.referenceTable.trim(),
  );
  final refColumn = columnList(fk.referenceColumns);
  final actions = [
    if (fk.onDelete.isNotEmpty) 'ON DELETE ${fk.onDelete}',
    if (fk.onUpdate.isNotEmpty) 'ON UPDATE ${fk.onUpdate}',
  ].join(' ');
  return 'CONSTRAINT $name FOREIGN KEY ($column) REFERENCES $target ($refColumn)'
      '${actions.isEmpty ? '' : ' $actions'}';
}

/// Genera las sentencias `CREATE TABLE` (con columnas, clave primaria y
/// claves foráneas embebidas), `CREATE INDEX` y, si corresponde, los
/// comentarios de tabla/columna, como una lista de sentencias separadas sin
/// `;` final. Lanza [DatabaseException] si el borrador no es válido: la
/// interfaz debe llamar primero a [validateCreateTableDraft] y no invocar
/// esta función mientras haya errores.
List<String> buildCreateTableStatements(CreateTableDraft draft, String type) {
  final errors = validateCreateTableDraft(draft, type);
  if (errors.isNotEmpty) {
    throw DatabaseException(errors.join(' '));
  }
  final target = qualifiedTableName(type, draft.schema, draft.name);
  final definitions = draft.columns
      .map((column) => _columnDefinition(column, type))
      .toList();
  final primaryColumns = draft.columns.where((column) => column.primaryKey);
  if (primaryColumns.isNotEmpty) {
    final pkName = quoteTableIdentifier('pk_${draft.name.trim()}', type);
    final cols = primaryColumns
        .map((column) => quoteTableIdentifier(column.name.trim(), type))
        .join(', ');
    definitions.add('CONSTRAINT $pkName PRIMARY KEY ($cols)');
  }
  for (final fk in draft.foreignKeys) {
    definitions.add(_foreignKeyDefinition(fk, type));
  }
  var statement =
      'CREATE TABLE $target (\n  '
      '${definitions.join(',\n  ')}\n)';
  if (type == 'mysql') {
    final options = <String>[];
    if (draft.engine.trim().isNotEmpty) {
      options.add('ENGINE=${draft.engine.trim()}');
    }
    options.add(
      'DEFAULT CHARSET=${draft.charset.trim().isEmpty ? 'utf8mb4' : draft.charset.trim()}',
    );
    if (draft.collation.trim().isNotEmpty) {
      options.add('COLLATE=${draft.collation.trim()}');
    }
    if (draft.comment.trim().isNotEmpty) {
      options.add('COMMENT ${sqlTextLiteral(draft.comment.trim(), type)}');
    }
    statement += ' ${options.join(' ')}';
  }
  final statements = <String>[statement];
  for (final index in draft.indexes) {
    final cols = index.columns
        .map((column) => quoteTableIdentifier(column, type))
        .join(', ');
    statements.add(
      'CREATE ${index.unique ? 'UNIQUE ' : ''}INDEX '
      '${quoteTableIdentifier(index.name.trim(), type)} ON $target ($cols)',
    );
  }
  if (type == 'postgres') {
    if (draft.comment.trim().isNotEmpty) {
      statements.add(
        'COMMENT ON TABLE $target IS ${sqlTextLiteral(draft.comment.trim(), type)}',
      );
    }
    for (final column in draft.columns.where(
      (column) => column.comment.trim().isNotEmpty,
    )) {
      statements.add(
        'COMMENT ON COLUMN $target.${quoteTableIdentifier(column.name.trim(), type)} '
        'IS ${sqlTextLiteral(column.comment.trim(), type)}',
      );
    }
  }
  return statements;
}

/// Une sentencias sin `;` final (como las que produce este archivo) en un
/// único texto de script para abrir en la consola.
String joinStatementsForConsole(List<String> statements) =>
    '${statements.join(';\n\n')};';

// --- Operaciones sobre una tabla ya existente ------------------------------

/// `ALTER TABLE ... ADD COLUMN ...`, más el comentario en PostgreSQL si se
/// indicó uno (sentencia separada).
List<String> buildAddColumnStatements({
  required String type,
  required String schema,
  required String table,
  required ColumnDraft column,
}) {
  final errors = validateColumnDraft(column, type);
  if (errors.isNotEmpty) throw DatabaseException(errors.join(' '));
  final target = qualifiedTableName(type, schema, table);
  final statements = [
    'ALTER TABLE $target ADD COLUMN ${_columnDefinition(column, type)}',
  ];
  if (type == 'postgres' && column.comment.trim().isNotEmpty) {
    statements.add(
      'COMMENT ON COLUMN $target.${quoteTableIdentifier(column.name.trim(), type)} '
      'IS ${sqlTextLiteral(column.comment.trim(), type)}',
    );
  }
  return statements;
}

/// Estado actual de una columna existente, tal como lo publican los
/// metadatos (`columns`) enriquecidos por el puente con `column_type` y, según
/// el motor, identidad (PostgreSQL) o `default_sql`, colación, `ON UPDATE` e
/// invisibilidad (MySQL/MariaDB).
class ExistingColumn {
  ExistingColumn.fromMetadata(Json column)
    : name = '${column['name'] ?? ''}',
      columnType = '${column['column_type'] ?? ''}',
      nullable = column['is_nullable'] == true,
      primaryKey = column['is_primary_key'] == true,
      autoIncrement = columnAutoGenerates(column),
      identity = '${column['identity'] ?? ''}',
      rawDefault = '${column['column_default'] ?? ''}',
      defaultSql = column['default_sql'] as String?,
      collation = '${column['collation'] ?? ''}',
      onUpdate = '${column['on_update'] ?? ''}',
      invisible = column['invisible'] == true,
      generated = column['generated'] == true,
      comment = '${column['comment'] ?? ''}';

  final String name, columnType, identity, rawDefault, collation, onUpdate;
  final String comment;
  final String? defaultSql;
  final bool nullable, primaryKey, autoIncrement, invisible, generated;

  /// Valor predeterminado visible, sin contar la secuencia de un autoincremento.
  String defaultLabel(String type) {
    if (type == 'mysql') {
      final value = defaultSql ?? '';
      return value.toUpperCase() == 'NULL' ? '' : value;
    }
    return autoIncrement ? '' : rawDefault;
  }
}

/// Se puede modificar si el puente aportó el tipo completo y no es una
/// columna generada (su definición es una expresión: se cambia en consola).
bool canModifyColumn(Json column, String type) =>
    supportsTableDesigner(type) &&
    '${column['column_type'] ?? ''}'.isNotEmpty &&
    column['generated'] != true;

/// Borrador de cambios para una columna existente. Usa [ColumnDraft]:
/// `dataType` vacío conserva el tipo actual y `defaultMode == 'keep'`, el
/// valor predeterminado actual.
ColumnDraft columnChangeDraft(ExistingColumn column) => ColumnDraft()
  ..name = column.name
  ..nullable = column.nullable
  ..primaryKey = column.primaryKey
  ..autoIncrement = column.autoIncrement
  ..defaultMode = 'keep'
  ..comment = column.comment;

final _integerColumnType = RegExp(
  r'^((tiny|small|medium|big)?int(eger)?|int[248]|(small|big)?serial)\b',
  caseSensitive: false,
);
final _textualColumnType = RegExp(
  r'^(var)?char|^(tiny|medium|long)?text|^enum|^set\b',
  caseSensitive: false,
);
final _mysqlParenthesizedDefault = RegExp(
  r'^((tiny|medium|long)?(text|blob)|json|geometry)\b',
  caseSensitive: false,
);
final _temporalColumnType = RegExp(
  r'^(datetime|timestamp)\b',
  caseSensitive: false,
);

String _effectiveType(
  ExistingColumn original,
  ColumnDraft draft,
  String type,
) => draft.dataType.trim().isEmpty
    ? original.columnType
    : _columnType(draft, type);

/// Errores del borrador de cambios, o `No hay cambios.` si coincide con la
/// columna actual. Comprueba tipo, longitud, autoincremento, NULL en clave
/// primaria y valor predeterminado.
List<String> validateColumnChange(
  ExistingColumn original,
  ColumnDraft draft,
  String type,
) {
  final errors = <String>[];
  final tag = 'La columna «${original.name}»';
  if (original.generated) {
    errors.add('$tag es generada: modifícala desde la consola.');
    return errors;
  }
  if (draft.dataType.trim().isNotEmpty) {
    final copy = ColumnDraft(dataType: draft.dataType)
      ..name = original.name
      ..length = draft.length
      ..scale = draft.scale;
    errors.addAll(validateColumnDraft(copy, type, label: tag));
  } else if (draft.length.trim().isNotEmpty || draft.scale.trim().isNotEmpty) {
    errors.add('$tag: elige un tipo para cambiar la longitud o la escala.');
  }
  final effective = _effectiveType(original, draft, type);
  if (draft.autoIncrement && !_integerColumnType.hasMatch(effective)) {
    errors.add('$tag: solo una columna entera admite autoincremento.');
  }
  if (draft.autoIncrement && draft.nullable) {
    errors.add('$tag: una columna autoincremental no admite NULL.');
  }
  if (draft.primaryKey && draft.nullable) {
    errors.add('$tag: la clave primaria no admite NULL.');
  }
  final setsDefault =
      draft.defaultMode == 'literal' || draft.defaultMode == 'expression';
  final keepsPlainDefault =
      draft.defaultMode == 'keep' &&
      original.defaultLabel(type).isNotEmpty &&
      !original.autoIncrement;
  if (draft.autoIncrement && (setsDefault || keepsPlainDefault)) {
    errors.add(
      '$tag: una columna autoincremental no admite valor predeterminado; elige «Ninguno».',
    );
  }
  if (setsDefault) {
    final copy = ColumnDraft(dataType: 'TEXT')
      ..name = original.name
      ..defaultMode = draft.defaultMode
      ..defaultLiteralType = draft.defaultLiteralType
      ..defaultValue = draft.defaultValue;
    errors.addAll(validateColumnDraft(copy, type, label: tag));
  }
  if (draft.comment.contains('\u0000')) {
    errors.add('$tag: el comentario no es válido.');
  }
  if (errors.isEmpty && !_columnChanged(original, draft, type)) {
    errors.add('No hay cambios.');
  }
  return errors.toSet().toList();
}

bool _columnChanged(ExistingColumn original, ColumnDraft draft, String type) =>
    draft.dataType.trim().isNotEmpty ||
    draft.nullable != original.nullable ||
    draft.autoIncrement != original.autoIncrement ||
    (draft.defaultMode == 'none' && original.defaultLabel(type).isNotEmpty) ||
    draft.defaultMode == 'literal' ||
    draft.defaultMode == 'expression' ||
    draft.comment.trim() != original.comment.trim();

/// Sentencias para modificar una columna existente.
///
/// PostgreSQL usa `ALTER COLUMN` por atributo (el script corre en una
/// transacción). Al hacerla autoincremental añade una identidad y sitúa la
/// secuencia tras el máximo actual para que las filas nuevas no choquen con
/// las existentes.
///
/// MySQL/MariaDB exige `MODIFY COLUMN` con la definición completa: se
/// conservan el tipo exacto, la colación, el valor predeterminado,
/// `ON UPDATE`, la invisibilidad y el comentario que no se cambien.
List<String> buildModifyColumnStatements({
  required String type,
  required String schema,
  required String table,
  required ExistingColumn original,
  required ColumnDraft draft,
}) {
  if (!supportsTableDesigner(type)) {
    throw const DatabaseException(
      'Este motor no admite todavía el diseñador visual de tablas.',
    );
  }
  final errors = validateColumnChange(original, draft, type);
  if (errors.isNotEmpty) throw DatabaseException(errors.join(' '));
  final target = qualifiedTableName(type, schema, table);
  final column = quoteTableIdentifier(original.name, type);
  final newType = draft.dataType.trim().isEmpty
      ? null
      : _columnType(draft, type);
  final defaultClause =
      draft.defaultMode == 'literal' || draft.defaultMode == 'expression'
      ? _defaultClause(draft, type)
      : null;
  if (type == 'mysql') {
    final effective = newType ?? original.columnType;
    final parts = <String>[column, effective];
    if (original.collation.isNotEmpty &&
        _textualColumnType.hasMatch(effective)) {
      parts.add('COLLATE ${original.collation}');
    }
    parts.add(draft.nullable ? 'NULL' : 'NOT NULL');
    if (draft.defaultMode == 'keep') {
      final kept = original.defaultSql;
      final keptNull = kept?.toUpperCase() == 'NULL';
      if (kept != null && !(keptNull && !draft.nullable)) {
        parts.add('DEFAULT $kept');
      }
    } else if (defaultClause != null && defaultClause.isNotEmpty) {
      final wrap =
          draft.defaultMode == 'literal' &&
          _mysqlParenthesizedDefault.hasMatch(effective);
      parts.add(wrap ? 'DEFAULT ($defaultClause)' : 'DEFAULT $defaultClause');
    }
    if (original.onUpdate.isNotEmpty &&
        _temporalColumnType.hasMatch(effective)) {
      parts.add('ON UPDATE ${original.onUpdate}');
    }
    if (draft.autoIncrement) parts.add('AUTO_INCREMENT');
    if (original.invisible) parts.add('INVISIBLE');
    if (draft.comment.trim().isNotEmpty) {
      parts.add('COMMENT ${sqlTextLiteral(draft.comment.trim(), type)}');
    }
    return ['ALTER TABLE $target MODIFY COLUMN ${parts.join(' ')}'];
  }
  String alter(String action) =>
      'ALTER TABLE $target ALTER COLUMN $column $action';
  final statements = <String>[];
  final removesAuto = original.autoIncrement && !draft.autoIncrement;
  final addsAuto = !original.autoIncrement && draft.autoIncrement;
  if (removesAuto) {
    statements.add(
      alter(original.identity.isNotEmpty ? 'DROP IDENTITY' : 'DROP DEFAULT'),
    );
  }
  final hasPlainDefault =
      original.rawDefault.isNotEmpty && !original.autoIncrement;
  if (hasPlainDefault && (draft.defaultMode != 'keep' || addsAuto)) {
    statements.add(alter('DROP DEFAULT'));
  }
  if (newType != null) {
    statements.add(alter('TYPE $newType USING $column::$newType'));
  }
  if (draft.nullable != original.nullable) {
    statements.add(alter(draft.nullable ? 'DROP NOT NULL' : 'SET NOT NULL'));
  }
  if (addsAuto) {
    statements
      ..add(alter('ADD GENERATED BY DEFAULT AS IDENTITY'))
      ..add(
        'SELECT setval(pg_get_serial_sequence('
        '${sqlTextLiteral(target, type)}, ${sqlTextLiteral(original.name, type)}), '
        'COALESCE((SELECT MAX($column) FROM $target), 0) + 1, false)',
      );
  }
  if (defaultClause != null && defaultClause.isNotEmpty) {
    statements.add(alter('SET DEFAULT $defaultClause'));
  }
  if (draft.comment.trim() != original.comment.trim()) {
    final comment = draft.comment.trim();
    statements.add(
      'COMMENT ON COLUMN $target.$column IS '
      '${comment.isEmpty ? 'NULL' : sqlTextLiteral(comment, type)}',
    );
  }
  return statements;
}

/// `ALTER TABLE ... RENAME COLUMN old TO new` (compatible con PostgreSQL 16,
/// MySQL 8.4 y MariaDB 11).
String buildRenameColumnStatement({
  required String type,
  required String schema,
  required String table,
  required String oldName,
  required String newName,
}) {
  final target = qualifiedTableName(type, schema, table);
  return 'ALTER TABLE $target RENAME COLUMN '
      '${quoteTableIdentifier(oldName, type)} TO ${quoteTableIdentifier(newName.trim(), type)}';
}

/// `ALTER TABLE ... DROP COLUMN ...`.
String buildDropColumnStatement({
  required String type,
  required String schema,
  required String table,
  required String column,
}) {
  final target = qualifiedTableName(type, schema, table);
  return 'ALTER TABLE $target DROP COLUMN ${quoteTableIdentifier(column, type)}';
}

/// `CREATE [UNIQUE] INDEX ...` sobre una tabla existente.
String buildAddIndexStatement({
  required String type,
  required String schema,
  required String table,
  required IndexDraft index,
}) {
  final target = qualifiedTableName(type, schema, table);
  final cols = index.columns
      .map((column) => quoteTableIdentifier(column, type))
      .join(', ');
  return 'CREATE ${index.unique ? 'UNIQUE ' : ''}INDEX '
      '${quoteTableIdentifier(index.name.trim(), type)} ON $target ($cols)';
}

/// `DROP INDEX i ON t` en MySQL/MariaDB; `DROP INDEX esquema.i` en
/// PostgreSQL (los índices no cuelgan de la tabla en su sintaxis).
String buildDropIndexStatement({
  required String type,
  required String schema,
  required String table,
  required String index,
}) {
  if (type == 'mysql') {
    final target = qualifiedTableName(type, schema, table);
    return 'DROP INDEX ${quoteTableIdentifier(index, type)} ON $target';
  }
  final qualified = qualifiedTableName(type, schema, index);
  return 'DROP INDEX $qualified';
}

/// `ALTER TABLE ... ADD CONSTRAINT ... FOREIGN KEY ...` sobre una tabla
/// existente.
String buildAddForeignKeyStatement({
  required String type,
  required String schema,
  required String table,
  required ForeignKeyDraft foreignKey,
}) {
  final errors = validateForeignKeyDraft(foreignKey, label: 'La clave foránea');
  if (errors.isNotEmpty) throw DatabaseException(errors.join(' '));
  final target = qualifiedTableName(type, schema, table);
  return 'ALTER TABLE $target ADD ${_foreignKeyDefinition(foreignKey, type)}';
}

/// `ALTER TABLE t DROP FOREIGN KEY fk` en MySQL/MariaDB; `ALTER TABLE t
/// DROP CONSTRAINT fk` en PostgreSQL.
String buildDropForeignKeyStatement({
  required String type,
  required String schema,
  required String table,
  required String foreignKey,
}) {
  final target = qualifiedTableName(type, schema, table);
  return type == 'mysql'
      ? 'ALTER TABLE $target DROP FOREIGN KEY ${quoteTableIdentifier(foreignKey, type)}'
      : 'ALTER TABLE $target DROP CONSTRAINT ${quoteTableIdentifier(foreignKey, type)}';
}

/// `ALTER TABLE esquema.t RENAME TO nuevo`; funciona igual en MySQL (sin
/// esquema real) y en PostgreSQL (el nuevo nombre no lleva esquema: `RENAME
/// TO` no admite mover de esquema).
String buildRenameTableStatement({
  required String type,
  required String schema,
  required String table,
  required String newName,
}) {
  final target = qualifiedTableName(type, schema, table);
  return 'ALTER TABLE $target RENAME TO ${quoteTableIdentifier(newName.trim(), type)}';
}

/// `DROP TABLE esquema.t`. La confirmación del nombre completo la exige la
/// interfaz antes de llamar a esta función.
String buildDropTableStatement({
  required String type,
  required String schema,
  required String table,
}) {
  final target = qualifiedTableName(type, schema, table);
  return 'DROP TABLE $target';
}

/// `esquema.tabla` (o solo `tabla`) sin delimitar, para mostrar en mensajes
/// y exigir su confirmación exacta antes de eliminar una tabla.
String tableDisplayName(String schema, String table) =>
    [schema, table].where((value) => value.isNotEmpty).join('.');
