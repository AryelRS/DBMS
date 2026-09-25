import 'package:dbms/features/query/sql_parameters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('valores hostiles se separan del SQL y se reutilizan por posición', () {
    final query = prepareSql(
      'SELECT :x, :x, {{n}}, \${v}',
      '{"x":"\u0027; DROP TABLE t; --","n":null,"v":true}',
    );
    expect(query.sql, 'SELECT ?, ?, ?, ?');
    expect(query.values, [
      "'; DROP TABLE t; --",
      "'; DROP TABLE t; --",
      null,
      true,
    ]);
  });
  test('respeta cadenas, casts, identificadores y comentarios anidados', () {
    const sql =
        'SELECT :value::text, ":missing", \'it\'\'s :missing\', [a:missing] /* outer /* :missing */ end */ -- :missing\n';
    final query = prepareSql(sql, '{"value":42}');
    expect(query.sql, sql.replaceFirst(':value', '?'));
    expect(query.values, [42]);
  });
  test('respeta bloques PostgreSQL entre dólares', () {
    const sql = r'SELECT $$:missing$$, $body${{missing}}$body$, :value';
    expect(prepareSql(sql, '{"value":2}').values, [2]);
  });
  test('rechaza parámetro faltante, JSON anidado y SQL sin cerrar', () {
    for (final pair in [
      ('SELECT :x', '{}'),
      ('SELECT :x', '{"x":[]}'),
      ("SELECT 'sin cerrar", '{}'),
    ]) {
      expect(() => prepareSql(pair.$1, pair.$2), throwsFormatException);
    }
  });
  test('no confunde interrogantes de operadores con parámetros JDBC', () {
    expect(prepareSql("SELECT datos ? 'key'", '{}').values, isEmpty);
    expect(
      () => prepareSql("SELECT datos ? :key", '{"key":"a"}'),
      throwsFormatException,
    );
  });
}
