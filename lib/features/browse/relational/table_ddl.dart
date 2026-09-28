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

/// Borrador de una clave foránea (nueva o de una tabla existente).
class ForeignKeyDraft {
  String name = '';
  String column = '';
  String referenceSchema = '';
  String referenceTable = '';
  String referenceColumn = '';
  String onUpdate = '';
  String onDelete = '';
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
    if ([
      fk.name,
      fk.column,
      fk.referenceTable,
      fk.referenceColumn,
    ].any((value) => value.trim().isEmpty)) {
      errors.add(
        '$label: completa nombre, columna, tabla referenciada y columna referenciada.',
      );
    }
    if (fk.column.trim().isNotEmpty &&
        !columnNames.contains(fk.column.trim().toLowerCase())) {
      errors.add('$label: la columna «${fk.column}» no existe en la tabla.');
    }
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
  final column = quoteTableIdentifier(fk.column.trim(), type);
  final target = qualifiedTableName(
    type,
    fk.referenceSchema.trim(),
    fk.referenceTable.trim(),
  );
  final refColumn = quoteTableIdentifier(fk.referenceColumn.trim(), type);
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
