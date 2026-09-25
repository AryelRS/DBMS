/// Divide un script SQL en sentencias y ofrece un formateador ligero.
///
/// No ejecuta nada ni conoce el puente: solo analiza texto. `splitSqlScript`
/// entiende las particularidades de cada motor (cadenas, comentarios,
/// identificadores entre comillas y el separador de sentencias) para que la
/// consola pueda enviar cada sentencia por separado con el método `script`.
library;

/// Una sentencia dentro de un script, con su posición en el texto original.
///
/// [start] y [end] delimitan `sql` (ya recortado de espacios) dentro del
/// texto que se analizó; [line] es la línea 1-based donde comienza.
class SqlStatement {
  const SqlStatement({
    required this.sql,
    required this.start,
    required this.end,
    required this.line,
  });
  final String sql;
  final int start;
  final int end;
  final int line;

  @override
  bool operator ==(Object other) =>
      other is SqlStatement &&
      other.sql == sql &&
      other.start == start &&
      other.end == end &&
      other.line == line;

  @override
  int get hashCode => Object.hash(sql, start, end, line);

  @override
  String toString() =>
      'SqlStatement(línea $line, $start-$end): ${sql.length > 40 ? '${sql.substring(0, 40)}…' : sql}';
}

/// En PostgreSQL, `E'...'` admite escapes con barra invertida.
bool _isEscapeString(String sql, int quote) {
  if (sql[quote] != "'" || quote == 0) return false;
  final prefix = sql[quote - 1];
  if (prefix != 'E' && prefix != 'e') return false;
  return quote < 2 || !RegExp(r'[A-Za-z0-9_$]').hasMatch(sql[quote - 2]);
}

bool _isWhitespace(String ch) =>
    ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '\f';

List<int> _newlineOffsets(String text) => [
  for (var i = 0; i < text.length; i++)
    if (text.codeUnitAt(i) == 0x0A) i,
];

int _lineAt(List<int> newlineOffsets, int offset) {
  var lo = 0;
  var hi = newlineOffsets.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (newlineOffsets[mid] < offset) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo + 1;
}

// Sin ancla `^`: matchAsPrefix ya exige que el resultado comience en `start`,
// e incluir `^` lo ataría a la posición 0 del texto completo.
final RegExp _dollarTag = RegExp(r'\$([A-Za-z_][A-Za-z0-9_]*)?\$');
final RegExp _mysqlDelimiterLine = RegExp(
  r'^[ \t]*[Dd][Ee][Ll][Ii][Mm][Ii][Tt][Ee][Rr][ \t]+(\S+)[ \t]*\r?$',
);
final RegExp _sqlServerGoLine = RegExp(
  r'^[ \t]*[Gg][Oo](?:[ \t]+\d+)?[ \t]*\r?$',
);

/// Separa [script] en sentencias según las reglas de `dbType`
/// (`postgres`, `mysql` o `sqlserver`). Descarta sentencias vacías o que
/// solo contienen comentarios y retira el delimitador final de cada una.
List<SqlStatement> splitSqlScript(String script, {required String dbType}) {
  if (dbType == 'sqlserver') return _splitSqlServer(script);
  return _splitDelimited(script, dbType: dbType);
}

void _addStatement(
  List<SqlStatement> statements,
  String script,
  List<int> newlineOffsets,
  int segmentStart,
  int segmentEnd, {
  required bool hasCode,
}) {
  if (!hasCode || segmentEnd <= segmentStart) return;
  final raw = script.substring(segmentStart, segmentEnd);
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return;
  final leadingWhitespace = raw.length - raw.trimLeft().length;
  final start = segmentStart + leadingWhitespace;
  statements.add(
    SqlStatement(
      sql: trimmed,
      start: start,
      end: start + trimmed.length,
      line: _lineAt(newlineOffsets, start),
    ),
  );
}

List<SqlStatement> _splitDelimited(String script, {required String dbType}) {
  final mysql = dbType == 'mysql';
  final postgres = dbType == 'postgres';
  final newlineOffsets = _newlineOffsets(script);
  final statements = <SqlStatement>[];
  final n = script.length;
  var delimiter = ';';
  var i = 0;
  var segmentStart = 0;
  var hasCode = false;

  while (i < n) {
    if (mysql && !hasCode && (i == 0 || script.codeUnitAt(i - 1) == 0x0A)) {
      final lineEnd = script.indexOf('\n', i);
      final lineStop = lineEnd < 0 ? n : lineEnd;
      final match = _mysqlDelimiterLine.firstMatch(
        script.substring(i, lineStop),
      );
      if (match != null) {
        delimiter = match.group(1)!;
        segmentStart = lineEnd < 0 ? n : lineEnd + 1;
        i = segmentStart;
        continue;
      }
    }
    if (script.startsWith('--', i) || (mysql && script.startsWith('#', i))) {
      final end = script.indexOf('\n', i);
      i = end < 0 ? n : end + 1;
      continue;
    }
    if (script.startsWith('/*', i)) {
      i += 2;
      var depth = 1;
      while (i < n && depth > 0) {
        if (postgres && script.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (script.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      if (depth != 0) {
        throw const FormatException('Comentario SQL sin cerrar.');
      }
      continue;
    }
    final ch = script[i];
    if (ch == "'" || ch == '"' || (mysql && ch == '`')) {
      final quote = ch;
      final escapes = mysql || (postgres && _isEscapeString(script, i));
      i++;
      hasCode = true;
      var closed = false;
      while (i < n) {
        if (escapes && script[i] == r'\' && i + 1 < n) {
          i += 2;
          continue;
        }
        if (script[i] == quote) {
          i++;
          if (i < n && script[i] == quote) {
            i++;
            continue;
          }
          closed = true;
          break;
        }
        i++;
      }
      if (!closed) {
        throw const FormatException('Cadena o identificador SQL sin cerrar.');
      }
      continue;
    }
    if (postgres && ch == r'$') {
      final match = _dollarTag.matchAsPrefix(script, i);
      if (match != null) {
        final tag = match.group(0)!;
        hasCode = true;
        final end = script.indexOf(tag, i + tag.length);
        if (end < 0) {
          throw const FormatException('Bloque SQL entre dólares sin cerrar.');
        }
        i = end + tag.length;
        continue;
      }
    }
    if (script.startsWith(delimiter, i)) {
      _addStatement(
        statements,
        script,
        newlineOffsets,
        segmentStart,
        i,
        hasCode: hasCode,
      );
      i += delimiter.length;
      segmentStart = i;
      hasCode = false;
      continue;
    }
    if (!_isWhitespace(ch)) hasCode = true;
    i++;
  }
  _addStatement(
    statements,
    script,
    newlineOffsets,
    segmentStart,
    n,
    hasCode: hasCode,
  );
  return statements;
}

List<SqlStatement> _splitSqlServer(String script) {
  final newlineOffsets = _newlineOffsets(script);
  final statements = <SqlStatement>[];
  final n = script.length;
  var i = 0;
  var segmentStart = 0;
  var hasCode = false;

  while (i < n) {
    if (i == 0 || script.codeUnitAt(i - 1) == 0x0A) {
      final lineEnd = script.indexOf('\n', i);
      final lineStop = lineEnd < 0 ? n : lineEnd;
      if (_sqlServerGoLine.hasMatch(script.substring(i, lineStop))) {
        _addStatement(
          statements,
          script,
          newlineOffsets,
          segmentStart,
          i,
          hasCode: hasCode,
        );
        segmentStart = lineEnd < 0 ? n : lineEnd + 1;
        i = segmentStart;
        hasCode = false;
        continue;
      }
    }
    if (script.startsWith('--', i)) {
      final end = script.indexOf('\n', i);
      i = end < 0 ? n : end + 1;
      continue;
    }
    if (script.startsWith('/*', i)) {
      i += 2;
      var depth = 1;
      while (i < n && depth > 0) {
        if (script.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      if (depth != 0) {
        throw const FormatException('Comentario SQL sin cerrar.');
      }
      continue;
    }
    final ch = script[i];
    if (ch == "'" || ch == '"' || ch == '[') {
      final closeChar = ch == '[' ? ']' : ch;
      i++;
      hasCode = true;
      var closed = false;
      while (i < n) {
        if (script[i] == closeChar) {
          i++;
          if (closeChar != ']' && i < n && script[i] == closeChar) {
            i++;
            continue;
          }
          closed = true;
          break;
        }
        i++;
      }
      if (!closed) {
        throw const FormatException('Cadena o identificador SQL sin cerrar.');
      }
      continue;
    }
    if (!_isWhitespace(ch)) hasCode = true;
    i++;
  }
  _addStatement(
    statements,
    script,
    newlineOffsets,
    segmentStart,
    n,
    hasCode: hasCode,
  );
  return statements;
}

/// Sentencia bajo el cursor en `offset`. Si el cursor cae entre sentencias,
/// devuelve la anterior más cercana; si está antes de la primera, `null`.
SqlStatement? statementAt(List<SqlStatement> statements, int offset) {
  SqlStatement? previous;
  for (final statement in statements) {
    if (offset >= statement.start && offset <= statement.end) {
      return statement;
    }
    if (statement.end <= offset) previous = statement;
  }
  return previous;
}

class _Token {
  const _Token(this.text, {required this.protected, this.attached = false});
  final String text;
  final bool protected;

  /// Pegado al token anterior en el original (sin espacio entre ambos).
  final bool attached;
}

const _punctuation = {'(', ')', ',', ';'};

bool _looksProtected(String sql, int i, String dbType) {
  final ch = sql[i];
  if (ch == "'" || ch == '"') return true;
  if (ch == '`' && dbType == 'mysql') return true;
  if (ch == '[' && dbType == 'sqlserver') return true;
  if (sql.startsWith('--', i) || sql.startsWith('/*', i)) return true;
  if (ch == '#' && dbType == 'mysql') return true;
  if (ch == r'$' && dbType == 'postgres') {
    return _dollarTag.matchAsPrefix(sql, i) != null;
  }
  return false;
}

/// Extremo (exclusivo) de la región protegida (cadena, identificador entre
/// comillas o comentario) que comienza en `i`. Lanza si no está cerrada.
int _protectedEnd(String sql, int i, String dbType) {
  final n = sql.length;
  final ch = sql[i];
  if (ch == "'" || ch == '"' || ch == '`' || ch == '[') {
    final closeChar = ch == '[' ? ']' : ch;
    final escapes =
        closeChar != ']' &&
        (dbType == 'mysql' ||
            (dbType == 'postgres' && _isEscapeString(sql, i)));
    var j = i + 1;
    while (j < n) {
      if (escapes && sql[j] == r'\' && j + 1 < n) {
        j += 2;
        continue;
      }
      if (sql[j] == closeChar) {
        j++;
        if (closeChar != ']' && j < n && sql[j] == closeChar) {
          j++;
          continue;
        }
        return j;
      }
      j++;
    }
    throw const FormatException('Cadena o identificador SQL sin cerrar.');
  }
  if (sql.startsWith('--', i) || sql.startsWith('#', i)) {
    final end = sql.indexOf('\n', i);
    return end < 0 ? n : end;
  }
  if (sql.startsWith('/*', i)) {
    var j = i + 2;
    var depth = 1;
    while (j < n && depth > 0) {
      if (dbType == 'postgres' && sql.startsWith('/*', j)) {
        depth++;
        j += 2;
      } else if (sql.startsWith('*/', j)) {
        depth--;
        j += 2;
      } else {
        j++;
      }
    }
    if (depth != 0) throw const FormatException('Comentario SQL sin cerrar.');
    return j;
  }
  final match = _dollarTag.matchAsPrefix(sql, i)!;
  final tag = match.group(0)!;
  final end = sql.indexOf(tag, i + tag.length);
  if (end < 0) {
    throw const FormatException('Bloque SQL entre dólares sin cerrar.');
  }
  return end + tag.length;
}

bool _isLineComment(_Token token) =>
    token.protected &&
    (token.text.startsWith('--') || token.text.startsWith('#'));

List<_Token> _tokenize(String sql, String dbType) {
  final tokens = <_Token>[];
  final n = sql.length;
  var i = 0;
  var wordStart = -1;
  var lastEnd = -1;
  void add(int start, int end, {required bool protected}) {
    tokens.add(
      _Token(
        sql.substring(start, end),
        protected: protected,
        attached: start == lastEnd,
      ),
    );
    lastEnd = end;
  }

  void flushWord(int end) {
    if (wordStart >= 0 && end > wordStart) {
      add(wordStart, end, protected: false);
    }
    wordStart = -1;
  }

  while (i < n) {
    if (_looksProtected(sql, i, dbType)) {
      flushWord(i);
      final end = _protectedEnd(sql, i, dbType);
      add(i, end, protected: true);
      i = end;
      continue;
    }
    final ch = sql[i];
    if (_punctuation.contains(ch)) {
      flushWord(i);
      add(i, i + 1, protected: false);
      i++;
      continue;
    }
    if (_isWhitespace(ch)) {
      flushWord(i);
      i++;
      continue;
    }
    if (wordStart == -1) wordStart = i;
    i++;
  }
  flushWord(n);
  return tokens;
}

const _breakKeywords = [
  ['LEFT', 'OUTER', 'JOIN'],
  ['RIGHT', 'OUTER', 'JOIN'],
  ['FULL', 'OUTER', 'JOIN'],
  ['INNER', 'JOIN'],
  ['LEFT', 'JOIN'],
  ['RIGHT', 'JOIN'],
  ['FULL', 'JOIN'],
  ['CROSS', 'JOIN'],
  ['GROUP', 'BY'],
  ['ORDER', 'BY'],
  ['UNION', 'ALL'],
  ['JOIN'],
  ['SELECT'],
  ['FROM'],
  ['WHERE'],
  ['ON'],
  ['HAVING'],
  ['LIMIT'],
  ['OFFSET'],
  ['UNION'],
  ['VALUES'],
  ['SET'],
];
const _indentKeywords = ['AND', 'OR'];

bool _matchesGroup(List<_Token> tokens, int start, List<String> group) {
  if (start + group.length > tokens.length) return false;
  for (var k = 0; k < group.length; k++) {
    final token = tokens[start + k];
    if (token.protected || token.text.toUpperCase() != group[k]) return false;
  }
  return true;
}

int _matchKeyword(List<_Token> tokens, int i) {
  for (final group in _breakKeywords) {
    if (_matchesGroup(tokens, i, group)) return group.length;
  }
  if (!tokens[i].protected &&
      _indentKeywords.contains(tokens[i].text.toUpperCase())) {
    return 1;
  }
  return 0;
}

String _formatTokens(List<_Token> tokens) {
  final buffer = StringBuffer();
  var atLineStart = true;
  var suppressSpace = false;
  void write(String text, {bool noSpace = false}) {
    if (buffer.isNotEmpty && !atLineStart && !suppressSpace && !noSpace) {
      buffer.write(' ');
    }
    buffer.write(text);
    atLineStart = false;
    suppressSpace = false;
  }

  void newLine([String indent = '']) {
    buffer.write('\n$indent');
    atLineStart = true;
  }

  // Un identificador pegado a `(` (por ejemplo `count(`) no lleva espacio;
  // tras una palabra clave o puntuación sí, como en `IN (` o `VALUES (`.
  var afterBareWord = false;
  var i = 0;
  while (i < tokens.length) {
    final token = tokens[i];
    if (!token.protected && (token.text == ',' || token.text == ';')) {
      write(token.text, noSpace: true);
      afterBareWord = false;
      i++;
      continue;
    }
    if (!token.protected && token.text == ')') {
      write(token.text, noSpace: true);
      afterBareWord = false;
      i++;
      continue;
    }
    if (!token.protected && token.text == '(') {
      write(token.text, noSpace: afterBareWord);
      suppressSpace = true;
      afterBareWord = false;
      i++;
      continue;
    }
    if (!token.protected) {
      final matched = _matchKeyword(tokens, i);
      if (matched > 0) {
        final text = List.generate(
          matched,
          (k) => tokens[i + k].text,
        ).join(' ');
        final isAndOr =
            matched == 1 && _indentKeywords.contains(token.text.toUpperCase());
        if (isAndOr) {
          if (atLineStart) {
            buffer.write('  ');
          } else {
            newLine('  ');
          }
        } else if (buffer.isNotEmpty && !atLineStart) {
          newLine();
        }
        write(text, noSpace: true);
        afterBareWord = false;
        i += matched;
        continue;
      }
    }
    // Prefijos y calificadores pegados (E'…', N'…', "esquema"."tabla") no se
    // separan: un espacio cambiaría el significado.
    final previous = i > 0 ? tokens[i - 1] : null;
    write(
      token.text,
      noSpace:
          token.attached &&
          previous != null &&
          !_isLineComment(previous) &&
          (token.protected || previous.protected),
    );
    afterBareWord = !token.protected;
    // Lo que sigue a un comentario de línea no puede quedar dentro de él.
    if (_isLineComment(token) && i + 1 < tokens.length) newLine();
    i++;
  }
  return buffer.toString();
}

/// Formateador ligero: no altera cadenas, identificadores entre comillas ni
/// comentarios, que se conservan. Normaliza espacios y separa con salto de
/// línea las cláusulas principales; sangra AND/OR. Varias sentencias quedan
/// separadas por una línea en blanco. Lanza [FormatException] si una cadena o
/// comentario no está cerrado.
String formatSql(String sql, {String dbType = 'postgres'}) {
  final tokens = _tokenize(sql, dbType);
  final statements = <List<_Token>>[];
  var current = <_Token>[];
  for (final token in tokens) {
    current.add(token);
    if (!token.protected && token.text == ';') {
      statements.add(current);
      current = [];
    }
  }
  if (current.isNotEmpty) statements.add(current);
  final formatted = [
    for (final statement in statements)
      if (statement.isNotEmpty) _formatTokens(statement),
  ];
  return formatted.join('\n\n');
}
