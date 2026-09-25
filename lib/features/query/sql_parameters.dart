import 'dart:convert';

class PreparedSql {
  const PreparedSql(this.sql, this.values);
  final String sql;
  final List<Object?> values;
}

/// Sustituye nombres por marcadores JDBC; los valores nunca se concatenan al SQL.
PreparedSql prepareSql(String sql, String source) {
  final dynamic decoded;
  try {
    decoded = source.trim().isEmpty ? <String, dynamic>{} : jsonDecode(source);
  } on FormatException {
    throw const FormatException(
      'Los parámetros deben ser un objeto JSON válido.',
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Los parámetros deben ser un objeto JSON.');
  }
  for (final entry in decoded.entries) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(entry.key) ||
        !(entry.value == null ||
            entry.value is String ||
            entry.value is bool ||
            entry.value is num)) {
      throw FormatException(
        'Parámetro «${entry.key}» no válido: usa un valor simple.',
      );
    }
    if (entry.value is num && !(entry.value as num).isFinite) {
      throw FormatException('El parámetro «${entry.key}» debe ser finito.');
    }
  }
  final result = StringBuffer();
  final values = <Object?>[];
  var i = 0;
  var rawQuestion = false;
  while (i < sql.length) {
    final rest = sql.substring(i);
    if (rest.startsWith('--') || rest.startsWith('#')) {
      final end = sql.indexOf('\n', i);
      final stop = end < 0 ? sql.length : end + 1;
      result.write(sql.substring(i, stop));
      i = stop;
      continue;
    }
    if (rest.startsWith('/*')) {
      final start = i;
      i += 2;
      var depth = 1;
      while (i < sql.length && depth > 0) {
        if (sql.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (sql.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      if (depth != 0) throw const FormatException('Comentario SQL sin cerrar.');
      result.write(sql.substring(start, i));
      continue;
    }
    final char = sql[i];
    if (char == "'" || char == '"' || char == '`' || char == '[') {
      final endChar = char == '[' ? ']' : char;
      final start = i++;
      var closed = false;
      while (i < sql.length) {
        if (sql[i] == endChar) {
          i++;
          if (i < sql.length && sql[i] == endChar) {
            i++;
            continue;
          }
          closed = true;
          break;
        }
        if (sql[i] == r'\' && char != '[' && i + 1 < sql.length) i++;
        i++;
      }
      if (!closed) {
        throw const FormatException('Cadena o identificador SQL sin cerrar.');
      }
      result.write(sql.substring(start, i));
      continue;
    }
    final dollar = RegExp(r'^\$(?:[A-Za-z_][A-Za-z0-9_]*)?\$').firstMatch(rest);
    if (dollar != null) {
      final delimiter = dollar.group(0)!;
      final end = sql.indexOf(delimiter, i + delimiter.length);
      if (end < 0) {
        throw const FormatException('Bloque SQL entre dólares sin cerrar.');
      }
      final stop = end + delimiter.length;
      result.write(sql.substring(i, stop));
      i = stop;
      continue;
    }
    if (rest.startsWith('::')) {
      result.write('::');
      i += 2;
      continue;
    }
    final parameter = RegExp(
      r'^(?::([A-Za-z_][A-Za-z0-9_]*)|\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\{\{([A-Za-z_][A-Za-z0-9_]*)\}\})',
    ).firstMatch(rest);
    if (parameter != null) {
      final name =
          parameter.group(1) ?? parameter.group(2) ?? parameter.group(3)!;
      if (!decoded.containsKey(name)) {
        throw FormatException('Falta el parámetro «$name».');
      }
      result.write('?');
      values.add(decoded[name]);
      i += parameter.group(0)!.length;
      continue;
    }
    if (char == '?') rawQuestion = true;
    result.write(char);
    i++;
  }
  if (values.isNotEmpty && rawQuestion) {
    throw const FormatException(
      'No mezcles parámetros con nombre y signos ? fuera de cadenas.',
    );
  }
  return PreparedSql(result.toString(), values);
}
