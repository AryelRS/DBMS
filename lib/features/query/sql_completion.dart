/// Autocompletado SQL: lógica pura, sin estado ni acceso a red.
///
/// Entiende el token bajo el cursor (incluidos identificadores entre
/// comillas), aísla la sentencia actual dentro de un script con
/// [splitSqlScript]/[statementAt], resuelve alias y calificadores de esquema
/// definidos en `FROM`/`JOIN` de esa sentencia, y decide si corresponde
/// sugerir palabras clave, tablas o columnas según la posición del cursor.
/// No conoce el puente: [SqlMetadataCache] (`sql_metadata_cache.dart`) se
/// encarga de cargar y cachear los metadatos que aquí solo se consultan.
library;

import '../../core/database_gateway.dart' show Json;
import 'sql_script.dart';

/// Tipo de sugerencia, usado para el icono y la prioridad.
enum SqlCompletionKind { keyword, table, column }

/// Una tabla o vista disponible para completar, tal como llega de
/// `metadata` (`kind: 'tables'`).
class SqlTableInfo {
  const SqlTableInfo({
    required this.name,
    this.tableType = 'TABLE',
    this.comment,
  });
  final String name;
  final String tableType;
  final String? comment;

  factory SqlTableInfo.fromJson(Json json) => SqlTableInfo(
    name: '${json['name'] ?? ''}',
    tableType: '${json['table_type'] ?? 'TABLE'}',
    comment: json['comment'] as String?,
  );

  bool get isView => tableType.toUpperCase().contains('VIEW');
}

/// Una columna disponible para completar, tal como llega de `metadata`
/// (`kind: 'columns'`).
class SqlColumnInfo {
  const SqlColumnInfo({
    required this.name,
    this.dataType = '',
    this.isPrimaryKey = false,
  });
  final String name;
  final String dataType;
  final bool isPrimaryKey;

  factory SqlColumnInfo.fromJson(Json json) => SqlColumnInfo(
    name: '${json['name'] ?? ''}',
    dataType: '${json['data_type'] ?? ''}',
    isPrimaryKey: json['is_primary_key'] == true,
  );
}

/// Una sugerencia lista para mostrar como chip e insertar.
class SqlCompletionItem {
  const SqlCompletionItem({
    required this.kind,
    required this.label,
    required this.insertText,
    this.detail,
    this.isView = false,
  });
  final SqlCompletionKind kind;

  /// Texto visible en el chip (nombre sin comillas).
  final String label;

  /// Texto que reemplaza el token; puede llevar comillas del dialecto.
  final String insertText;

  /// Tipo de dato, TABLE/VIEW o dialecto, según [kind].
  final String? detail;

  /// Solo para [SqlCompletionKind.table]: si es una vista.
  final bool isView;
}

/// Resultado de calcular sugerencias en una posición del editor: el rango a
/// reemplazar (compartido por todas las sugerencias) y la lista ya limitada
/// y ordenada por relevancia.
class SqlCompletionResult {
  const SqlCompletionResult({
    required this.items,
    required this.replaceStart,
    required this.replaceEnd,
    this.referencedTables = const [],
    this.relationSearch,
  });
  final List<SqlCompletionItem> items;
  final int replaceStart;
  final int replaceEnd;

  /// Nombres (sin comillas) de las tablas referenciadas por `FROM`/`JOIN`/
  /// `UPDATE`/`INTO` en la sentencia actual: quien llama puede usarlos para
  /// pedir sus columnas al caché bajo demanda.
  final List<String> referencedTables;

  /// Si el cursor está en posición de relación (tras `FROM`/`JOIN`/...),
  /// el texto ya escrito: quien llama puede repetir la búsqueda de tablas
  /// contra el motor con este prefijo cuando la carga inicial se truncó.
  final String? relationSearch;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;

  static const empty = SqlCompletionResult(
    items: [],
    replaceStart: 0,
    replaceEnd: 0,
  );
}

/// Aplica [item] sobre [sql]: reemplaza [SqlCompletionResult.replaceStart]-
/// [SqlCompletionResult.replaceEnd] por su texto de inserción y devuelve el
/// SQL resultante junto con la posición del cursor tras lo insertado.
({String sql, int caret}) applySqlCompletion(
  String sql,
  SqlCompletionResult result,
  SqlCompletionItem item,
) {
  final start = result.replaceStart.clamp(0, sql.length);
  final end = result.replaceEnd.clamp(start, sql.length);
  final next = sql.replaceRange(start, end, item.insertText);
  return (sql: next, caret: start + item.insertText.length);
}

const _identifierChars = r'[A-Za-z0-9_$]';
final _identifierCharPattern = RegExp(_identifierChars);
bool _isIdentChar(String ch) => _identifierCharPattern.hasMatch(ch);

/// Calcula las sugerencias para el cursor en `caret` dentro de `script`.
/// `tables` son las tablas ya cargadas para `currentSchema`; `columnsByTable`
/// las columnas ya cargadas, indexadas por nombre de tabla en minúsculas
/// (sin calificar). Ambos pueden llegar incompletos: sin metadatos, solo se
/// sugieren palabras clave.
SqlCompletionResult sqlCompletions({
  required String script,
  required int caret,
  required String dbType,
  String currentSchema = '',
  List<SqlTableInfo> tables = const [],
  Map<String, List<SqlColumnInfo>> columnsByTable = const {},
  int limit = 12,
}) {
  final safeCaret = caret.clamp(0, script.length);
  final bounds = _currentStatementBounds(script, safeCaret, dbType);
  // `statement.sql` está recortado: si el cursor está en el espacio en
  // blanco final (sentencia todavía sin `;`), se extiende el límite hasta el
  // cursor para no «retroceder» el token a la última palabra escrita.
  final extendedEnd = (safeCaret > bounds.end ? safeCaret : bounds.end).clamp(
    bounds.start,
    script.length,
  );
  final stmt = script.substring(bounds.start, extendedEnd);
  final relCaret = (safeCaret - bounds.start).clamp(0, stmt.length);
  final context = _scanCursor(stmt, relCaret, dbType);
  if (context.suppressed) return SqlCompletionResult.empty;

  final refs = _extractRefs(_tokenizeForRefs(stmt, dbType));
  final referencedNames = <String>{for (final ref in refs) ref.name}.toList();

  final hasQualifier = context.qualifier != null;
  final outerStart = hasQualifier
      ? context.qualifierStart!
      : (context.quoted ? context.tokenStart - 1 : context.tokenStart);
  final prefix = stmt.substring(0, outerStart.clamp(0, stmt.length));
  final relationPosition =
      !hasQualifier && _relationKeywordAtEnd.hasMatch(prefix);
  final statementStart = !hasQualifier && prefix.trim().isEmpty;

  final token = context.token;
  final tokenLower = token.toLowerCase();
  bool matchesToken(String label) =>
      token.isEmpty || label.toLowerCase().contains(tokenLower);

  List<SqlCompletionItem> tableItems(Iterable<SqlTableInfo> source) => [
    for (final table in source)
      if (matchesToken(table.name))
        SqlCompletionItem(
          kind: SqlCompletionKind.table,
          label: table.name,
          insertText: _insertionFor(table.name, dbType, context),
          detail: _tableTypeLabel(table.tableType),
          isView: table.isView,
        ),
  ];

  List<SqlCompletionItem> columnItems(Iterable<SqlColumnInfo> source) {
    final seen = <String>{};
    return [
      for (final column in source)
        if (seen.add(column.name.toLowerCase()) && matchesToken(column.name))
          SqlCompletionItem(
            kind: SqlCompletionKind.column,
            label: column.name,
            insertText: _insertionFor(column.name, dbType, context),
            detail: _columnDetail(column),
          ),
    ];
  }

  List<SqlCompletionItem> items;
  String? relationSearch;
  Map<SqlCompletionKind, int>? kindPriority;

  if (hasQualifier) {
    final qualifierLower = context.qualifier!.toLowerCase();
    final resolved = _resolveQualifier(refs, qualifierLower);
    if (resolved != null) {
      items = columnItems(
        columnsByTable[resolved.name.toLowerCase()] ?? const [],
      );
    } else if (currentSchema.isNotEmpty &&
        qualifierLower == currentSchema.toLowerCase()) {
      items = tableItems(tables);
    } else {
      items = const [];
    }
  } else if (relationPosition) {
    items = tableItems(tables);
    relationSearch = token;
  } else if (token.isEmpty) {
    items = const [];
  } else {
    final columnSource = <SqlColumnInfo>[
      for (final name in referencedNames)
        ...?columnsByTable[name.toLowerCase()],
    ];
    items = [
      if (!context.quoted) ..._keywordItems(dbType, token),
      ...tableItems(tables),
      ...columnItems(columnSource),
    ];
    kindPriority = statementStart
        ? const {
            SqlCompletionKind.keyword: 0,
            SqlCompletionKind.table: 1,
            SqlCompletionKind.column: 2,
          }
        : const {
            SqlCompletionKind.column: 0,
            SqlCompletionKind.table: 1,
            SqlCompletionKind.keyword: 2,
          };
  }

  return SqlCompletionResult(
    items: _rank(items, token, limit, kindPriority: kindPriority),
    replaceStart: bounds.start + context.tokenStart,
    replaceEnd: safeCaret,
    referencedTables: referencedNames,
    relationSearch: relationSearch,
  );
}

// --- Orden y relevancia -----------------------------------------------

List<SqlCompletionItem> _rank(
  List<SqlCompletionItem> items,
  String token,
  int limit, {
  Map<SqlCompletionKind, int>? kindPriority,
}) {
  final tokenLower = token.toLowerCase();
  int matchRank(String label) =>
      label.toLowerCase().startsWith(tokenLower) ? 0 : 1;
  final sorted = [...items]
    ..sort((a, b) {
      final pa = kindPriority?[a.kind] ?? 0;
      final pb = kindPriority?[b.kind] ?? 0;
      if (pa != pb) return pa.compareTo(pb);
      final ma = matchRank(a.label);
      final mb = matchRank(b.label);
      if (ma != mb) return ma.compareTo(mb);
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
  return sorted.take(limit).toList();
}

// --- Palabras clave y funciones por dialecto ---------------------------

const _baseKeywords = [
  'SELECT',
  'INSERT INTO',
  'UPDATE',
  'DELETE FROM',
  'FROM',
  'WHERE',
  'AND',
  'OR',
  'AS',
  'JOIN',
  'LEFT JOIN',
  'INNER JOIN',
  'ON',
  'GROUP BY',
  'ORDER BY',
  'HAVING',
  'LIMIT',
  'OFFSET',
  'DISTINCT',
  'CREATE TABLE',
  'ALTER TABLE',
  'DROP TABLE',
  'TRUNCATE TABLE',
  'UNION ALL',
  'WITH',
  'EXISTS',
  'IN',
  'IS NULL',
  'IS NOT NULL',
  'BETWEEN',
  'LIKE',
  'VALUES',
  'SET',
  'COUNT',
  'SUM',
  'AVG',
  'MIN',
  'MAX',
  'CASE',
  'WHEN',
  'THEN',
  'ELSE',
  'END',
];

const _dialectKeywords = {
  'postgres': [
    'ILIKE',
    'RETURNING',
    'ON CONFLICT',
    'DO NOTHING',
    'DO UPDATE SET',
    'now()',
    'jsonb_build_object',
    'jsonb_agg',
    'generate_series',
    'VACUUM',
    'ANALYZE',
  ],
  'mysql': [
    'ON DUPLICATE KEY UPDATE',
    'IFNULL',
    'NOW()',
    'SHOW DATABASES',
    'SHOW TABLES',
    'DESCRIBE',
    'USE',
    'REPLACE INTO',
    'STRAIGHT_JOIN',
    'EXPLAIN',
  ],
  'sqlserver': [
    'TOP',
    'GETDATE()',
    'ISNULL',
    'EXEC',
    'MERGE',
    'OUTPUT',
    'CROSS APPLY',
    'OUTER APPLY',
  ],
};

List<String> _keywordsFor(String dbType) => [
  ..._baseKeywords,
  ...?_dialectKeywords[dbType],
];

List<SqlCompletionItem> _keywordItems(String dbType, String token) {
  final tokenLower = token.toLowerCase();
  return [
    for (final word in _keywordsFor(dbType))
      if (word.toLowerCase().contains(tokenLower))
        SqlCompletionItem(
          kind: SqlCompletionKind.keyword,
          label: word,
          insertText: word,
          detail: dbType.toUpperCase(),
        ),
  ];
}

/// Superconjunto de palabras reservadas: se usa solo para decidir si un
/// identificador nuevo necesita comillas al insertarse, no exhaustivo.
final _reservedWords = {
  for (final phrase in [
    ..._baseKeywords,
    ..._dialectKeywords.values.expand((w) => w),
  ])
    for (final word in phrase.split(' '))
      word.toUpperCase().replaceAll('()', ''),
  'USER',
  'KEY',
  'INDEX',
  'PRIMARY',
  'FOREIGN',
  'REFERENCES',
  'DEFAULT',
  'TRUE',
  'FALSE',
  'CHECK',
  'UNIQUE',
  'CONSTRAINT',
  'COLUMN',
  'DATABASE',
  'SCHEMA',
  'VIEW',
  'TRIGGER',
  'PROCEDURE',
  'FUNCTION',
  'RETURN',
  'DECLARE',
  'BEGIN',
  'COMMIT',
  'ROLLBACK',
  'GRANT',
  'REVOKE',
  'NULL',
  'NOT',
};

// --- Inserción y comillas ------------------------------------------------

final _bareIdentifierPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

bool _needsQuoting(String name, String dbType) {
  if (name.isEmpty) return true;
  if (!_bareIdentifierPattern.hasMatch(name)) return true;
  if (_reservedWords.contains(name.toUpperCase())) return true;
  if (dbType == 'postgres' && name != name.toLowerCase()) return true;
  return false;
}

String _quoteIdentifier(String name, String dbType) => switch (dbType) {
  'mysql' => '`${name.replaceAll('`', '``')}`',
  'sqlserver' => '[${name.replaceAll(']', ']]')}]',
  _ => '"${name.replaceAll('"', '""')}"',
};

String _closeCharFor(String openChar) => openChar == '[' ? ']' : openChar;

String _insertionFor(String name, String dbType, _CursorContext context) {
  if (context.quoted) {
    final closeChar = _closeCharFor(context.quoteChar!);
    final escaped = name.replaceAll(closeChar, closeChar + closeChar);
    return context.quoteTerminated ? escaped : '$escaped$closeChar';
  }
  return _needsQuoting(name, dbType) ? _quoteIdentifier(name, dbType) : name;
}

String _tableTypeLabel(String raw) {
  final upper = raw.toUpperCase();
  if (upper.contains('VIEW')) return 'Vista';
  if (upper.contains('TABLE')) return 'Tabla';
  return raw.isEmpty ? 'Tabla' : raw;
}

String? _columnDetail(SqlColumnInfo column) {
  if (column.dataType.isEmpty) {
    return column.isPrimaryKey ? 'clave primaria' : null;
  }
  return column.isPrimaryKey
      ? '${column.dataType} · clave primaria'
      : column.dataType;
}

// --- Posición de relación ------------------------------------------------

final _relationKeywordAtEnd = RegExp(
  r'(?:^|[^A-Za-z0-9_])(FROM|JOIN|UPDATE|INTO|TABLE|DESCRIBE)\s*$',
  caseSensitive: false,
);

// --- Sentencia actual dentro del script ----------------------------------

({int start, int end}) _currentStatementBounds(
  String script,
  int caret,
  String dbType,
) {
  try {
    final statements = splitSqlScript(script, dbType: dbType);
    if (statements.isEmpty) return (start: 0, end: script.length);
    final statement = statementAt(statements, caret) ?? statements.first;
    return (start: statement.start, end: statement.end);
  } on FormatException {
    // El script completo no analiza (por ejemplo, una cadena sin cerrar en
    // otra sentencia mientras se escribe): aislamiento best-effort por `;`
    // de nivel superior, sin lanzar.
    return _fallbackStatementBounds(script, caret, dbType);
  }
}

({int start, int end}) _fallbackStatementBounds(
  String script,
  int caret,
  String dbType,
) {
  final n = script.length;
  final boundaries = <int>[0];
  var i = 0;
  while (i < n) {
    final region = _protectedRegionAt(script, i, dbType);
    if (region != null) {
      i = region.end;
      continue;
    }
    if (script[i] == ';') boundaries.add(i + 1);
    i++;
  }
  boundaries.add(n + 1);
  var start = 0;
  for (final boundary in boundaries) {
    if (boundary <= caret) {
      start = boundary;
    } else {
      break;
    }
  }
  var end = n;
  for (final boundary in boundaries) {
    if (boundary - 1 >= caret) {
      end = (boundary - 1).clamp(0, n);
      break;
    }
  }
  return (start: start.clamp(0, n), end: end.clamp(start, n));
}

// --- Regiones protegidas: cadenas, comentarios e identificadores ---------
//
// Reimplementa, sin lanzar y clasificando cadena/identificador, la misma
// detección de regiones protegidas de `sql_script.dart` (comillas simples,
// dobles, backtick, corchetes, comentarios de línea/bloque y bloques `$$`
// de PostgreSQL). Aquí interesa distinguir cadenas y comentarios — que
// suprimen sugerencias — de identificadores entre comillas, donde el
// contenido escrito hasta el cursor es el token a completar.

enum _RegionKind { comment, string, ident }

class _Region {
  const _Region(
    this.kind,
    this.start,
    this.end,
    this.terminated, [
    this.quoteChar,
  ]);
  final _RegionKind kind;
  final int start;

  /// Exclusivo; si no terminó, es el final del texto analizado.
  final int end;
  final bool terminated;
  final String? quoteChar;
}

bool _isIdentQuoteChar(String ch, String dbType) {
  if (ch == '"') return dbType == 'postgres' || dbType == 'sqlserver';
  if (ch == '`') return dbType == 'mysql';
  if (ch == '[') return dbType == 'sqlserver';
  return false;
}

bool _isStringQuoteChar(String ch, String dbType) {
  if (ch == "'") return true;
  if (ch == '"') return dbType == 'mysql';
  return false;
}

/// En PostgreSQL, `E'...'` admite escapes con barra invertida (igual que
/// `sql_script.dart`).
bool _isEscapeString(String text, int quote) {
  if (text[quote] != "'" || quote == 0) return false;
  final prefix = text[quote - 1];
  if (prefix != 'E' && prefix != 'e') return false;
  return quote < 2 || !_identifierCharPattern.hasMatch(text[quote - 2]);
}

final _dollarTag = RegExp(r'\$([A-Za-z_][A-Za-z0-9_]*)?\$');

_Region? _protectedRegionAt(String text, int i, String dbType) {
  final n = text.length;
  final ch = text[i];
  if (text.startsWith('--', i) || (dbType == 'mysql' && ch == '#')) {
    final end = text.indexOf('\n', i);
    return _Region(_RegionKind.comment, i, end < 0 ? n : end, end >= 0);
  }
  if (text.startsWith('/*', i)) {
    var j = i + 2;
    var depth = 1;
    while (j < n && depth > 0) {
      if (dbType == 'postgres' && text.startsWith('/*', j)) {
        depth++;
        j += 2;
      } else if (text.startsWith('*/', j)) {
        depth--;
        j += 2;
      } else {
        j++;
      }
    }
    return _Region(_RegionKind.comment, i, j, depth == 0);
  }
  if (dbType == 'postgres' && ch == r'$') {
    final match = _dollarTag.matchAsPrefix(text, i);
    if (match != null) {
      final tag = match.group(0)!;
      final end = text.indexOf(tag, i + tag.length);
      return _Region(
        _RegionKind.string,
        i,
        end < 0 ? n : end + tag.length,
        end >= 0,
      );
    }
  }
  final isIdent = _isIdentQuoteChar(ch, dbType);
  final isString = !isIdent && _isStringQuoteChar(ch, dbType);
  if (!isIdent && !isString) return null;
  final closeChar = ch == '[' ? ']' : ch;
  final escapes =
      closeChar != ']' &&
      (dbType == 'mysql' || (dbType == 'postgres' && _isEscapeString(text, i)));
  var j = i + 1;
  while (j < n) {
    if (escapes && text[j] == r'\' && j + 1 < n) {
      j += 2;
      continue;
    }
    if (text[j] == closeChar) {
      j++;
      if (closeChar != ']' && j < n && text[j] == closeChar) {
        j++;
        continue;
      }
      return _Region(
        isIdent ? _RegionKind.ident : _RegionKind.string,
        i,
        j,
        true,
        ch,
      );
    }
    j++;
  }
  return _Region(
    isIdent ? _RegionKind.ident : _RegionKind.string,
    i,
    n,
    false,
    ch,
  );
}

// --- Token y calificador bajo el cursor -----------------------------------

class _CursorContext {
  const _CursorContext({
    required this.suppressed,
    required this.quoted,
    required this.token,
    required this.tokenStart,
    this.quoteChar,
    this.quoteTerminated = false,
    this.qualifier,
    this.qualifierStart,
  });
  final bool suppressed;
  final bool quoted;
  final String token;
  final int tokenStart;
  final String? quoteChar;
  final bool quoteTerminated;
  final String? qualifier;
  final int? qualifierStart;
}

_CursorContext _scanCursor(String stmt, int caret, String dbType) {
  var i = 0;
  while (i < caret) {
    final region = _protectedRegionAt(stmt, i, dbType);
    if (region != null) {
      final containsCaret = !region.terminated || caret < region.end;
      if (containsCaret) {
        if (region.kind == _RegionKind.ident) {
          return _CursorContext(
            suppressed: false,
            quoted: true,
            quoteChar: region.quoteChar,
            quoteTerminated: region.terminated,
            token: stmt.substring(region.start + 1, caret),
            tokenStart: region.start + 1,
          );
        }
        return const _CursorContext(
          suppressed: true,
          quoted: false,
          token: '',
          tokenStart: 0,
        );
      }
      i = region.end;
      continue;
    }
    i++;
  }
  var start = caret;
  while (start > 0 && _isIdentChar(stmt[start - 1])) {
    start--;
  }
  final token = stmt.substring(start, caret);
  String? qualifier;
  int? qualifierStart;
  if (start > 0 && stmt[start - 1] == '.') {
    final dot = start - 1;
    if (dot > 0) {
      final before = stmt[dot - 1];
      if (before == '"' || before == '`' || before == ']') {
        final openChar = before == ']' ? '[' : before;
        var k = dot - 2;
        while (k >= 0 && stmt[k] != openChar) {
          k--;
        }
        if (k >= 0) {
          qualifier = stmt.substring(k + 1, dot - 1);
          qualifierStart = k;
        }
      } else if (_isIdentChar(before)) {
        var qs = dot;
        while (qs > 0 && _isIdentChar(stmt[qs - 1])) {
          qs--;
        }
        qualifier = stmt.substring(qs, dot);
        qualifierStart = qs;
      }
    }
  }
  return _CursorContext(
    suppressed: false,
    quoted: false,
    token: token,
    tokenStart: start,
    qualifier: qualifier,
    qualifierStart: qualifierStart,
  );
}

// --- Tablas referenciadas por FROM/JOIN/UPDATE/INTO -----------------------

class _ParsedRef {
  const _ParsedRef({this.schema, required this.name, this.alias});
  final String? schema;
  final String name;
  final String? alias;
}

_ParsedRef? _resolveQualifier(List<_ParsedRef> refs, String qualifierLower) {
  for (final ref in refs) {
    if (ref.alias != null && ref.alias!.toLowerCase() == qualifierLower) {
      return ref;
    }
  }
  for (final ref in refs) {
    if (ref.alias == null && ref.name.toLowerCase() == qualifierLower) {
      return ref;
    }
  }
  return null;
}

class _PTok {
  const _PTok(this.kind, this.text);
  final String kind; // word, dot, comma, lparen, rparen, ident
  final String text;
}

List<_PTok> _tokenizeForRefs(String stmt, String dbType) {
  final tokens = <_PTok>[];
  final n = stmt.length;
  var i = 0;
  while (i < n) {
    final region = _protectedRegionAt(stmt, i, dbType);
    if (region != null) {
      if (region.kind == _RegionKind.ident) {
        final closeChar = _closeCharFor(region.quoteChar!);
        final content = region.terminated
            ? stmt.substring(region.start + 1, region.end - 1)
            : stmt.substring(region.start + 1, region.end);
        tokens.add(
          _PTok('ident', content.replaceAll(closeChar + closeChar, closeChar)),
        );
      }
      i = region.end;
      continue;
    }
    final ch = stmt[i];
    if (ch == '.') {
      tokens.add(const _PTok('dot', '.'));
      i++;
      continue;
    }
    if (ch == ',') {
      tokens.add(const _PTok('comma', ','));
      i++;
      continue;
    }
    if (ch == '(') {
      tokens.add(const _PTok('lparen', '('));
      i++;
      continue;
    }
    if (ch == ')') {
      tokens.add(const _PTok('rparen', ')'));
      i++;
      continue;
    }
    if (_isIdentChar(ch)) {
      var j = i + 1;
      while (j < n && _isIdentChar(stmt[j])) {
        j++;
      }
      tokens.add(_PTok('word', stmt.substring(i, j)));
      i = j;
      continue;
    }
    i++;
  }
  return tokens;
}

const _refStopWords = {
  'WHERE',
  'GROUP',
  'ORDER',
  'HAVING',
  'LIMIT',
  'OFFSET',
  'JOIN',
  'LEFT',
  'RIGHT',
  'INNER',
  'FULL',
  'CROSS',
  'NATURAL',
  'ON',
  'UNION',
  'SET',
  'VALUES',
  'WINDOW',
  'FETCH',
  'FOR',
  'RETURNING',
  'USING',
};

int _skipBalanced(List<_PTok> tokens, int lparenIndex) {
  var depth = 0;
  var i = lparenIndex;
  while (i < tokens.length) {
    if (tokens[i].kind == 'lparen') depth++;
    if (tokens[i].kind == 'rparen') {
      depth--;
      if (depth == 0) return i + 1;
    }
    i++;
  }
  return i;
}

int _skipAlias(List<_PTok> tokens, int start) {
  var i = start;
  if (i < tokens.length &&
      tokens[i].kind == 'word' &&
      tokens[i].text.toUpperCase() == 'AS') {
    i++;
    if (i < tokens.length &&
        (tokens[i].kind == 'word' || tokens[i].kind == 'ident')) {
      i++;
    }
  } else if (i < tokens.length &&
      (tokens[i].kind == 'word' || tokens[i].kind == 'ident') &&
      !(tokens[i].kind == 'word' &&
          _refStopWords.contains(tokens[i].text.toUpperCase()))) {
    i++;
  }
  return i;
}

({int next, _ParsedRef? ref}) _parseOneRef(List<_PTok> tokens, int start) {
  var i = start;
  if (i >= tokens.length) return (next: i, ref: null);
  if (tokens[i].kind == 'lparen') {
    i = _skipBalanced(tokens, i);
    i = _skipAlias(tokens, i);
    return (next: i, ref: null);
  }
  if (tokens[i].kind != 'word' && tokens[i].kind != 'ident') {
    return (next: i, ref: null);
  }
  final name1 = tokens[i].text;
  i++;
  String? schema;
  var name = name1;
  if (i < tokens.length &&
      tokens[i].kind == 'dot' &&
      i + 1 < tokens.length &&
      (tokens[i + 1].kind == 'word' || tokens[i + 1].kind == 'ident')) {
    schema = name1;
    name = tokens[i + 1].text;
    i += 2;
  }
  if (i < tokens.length && tokens[i].kind == 'lparen') {
    // Función de tabla (por ejemplo `generate_series(...)`): no es tabla.
    i = _skipBalanced(tokens, i);
    i = _skipAlias(tokens, i);
    return (next: i, ref: null);
  }
  String? alias;
  if (i < tokens.length &&
      tokens[i].kind == 'word' &&
      tokens[i].text.toUpperCase() == 'AS') {
    i++;
    if (i < tokens.length &&
        (tokens[i].kind == 'word' || tokens[i].kind == 'ident')) {
      alias = tokens[i].text;
      i++;
    }
  } else if (i < tokens.length &&
      (tokens[i].kind == 'word' || tokens[i].kind == 'ident') &&
      !(tokens[i].kind == 'word' &&
          _refStopWords.contains(tokens[i].text.toUpperCase()))) {
    alias = tokens[i].text;
    i++;
  }
  return (next: i, ref: _ParsedRef(schema: schema, name: name, alias: alias));
}

List<_ParsedRef> _extractRefs(List<_PTok> tokens) {
  final refs = <_ParsedRef>[];
  var i = 0;
  while (i < tokens.length) {
    final tok = tokens[i];
    if (tok.kind == 'word') {
      final upper = tok.text.toUpperCase();
      if (upper == 'FROM' || upper == 'JOIN') {
        i++;
        var more = true;
        while (more && i <= tokens.length) {
          final parsed = _parseOneRef(tokens, i);
          i = parsed.next;
          if (parsed.ref != null) refs.add(parsed.ref!);
          more =
              upper == 'FROM' && i < tokens.length && tokens[i].kind == 'comma';
          if (more) i++;
        }
        continue;
      }
      if (upper == 'UPDATE' || upper == 'INTO') {
        i++;
        final parsed = _parseOneRef(tokens, i);
        i = parsed.next;
        if (parsed.ref != null) refs.add(parsed.ref!);
        continue;
      }
    }
    i++;
  }
  return refs;
}
