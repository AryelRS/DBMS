import 'package:dbms/features/query/sql_script.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('splitSqlScript postgres', () {
    test('separa por punto y coma fuera de cadenas y comentarios', () {
      const script = "SELECT 1; SELECT 'a;b'; SELECT 2 -- comentario ;\n;";
      final statements = splitSqlScript(script, dbType: 'postgres');
      expect(statements.map((s) => s.sql).toList(), [
        'SELECT 1',
        "SELECT 'a;b'",
        'SELECT 2 -- comentario ;',
      ]);
    });

    test('conserva bloques entre dólares con ; dentro', () {
      const script = r'''
CREATE FUNCTION f() RETURNS int AS $$
BEGIN
  RETURN 1;
END;
$$ LANGUAGE plpgsql;
SELECT f();
''';
      final statements = splitSqlScript(script, dbType: 'postgres');
      expect(statements.length, 2);
      expect(statements[0].sql, contains('BEGIN\n  RETURN 1;\nEND;\n\$\$'));
      expect(statements[1].sql, 'SELECT f()');
    });

    test('bloque entre dólares con etiqueta', () {
      const script = r'SELECT $tag$valor; con ;$tag$;';
      final statements = splitSqlScript(script, dbType: 'postgres');
      expect(statements.single.sql, r'SELECT $tag$valor; con ;$tag$');
    });

    test('comentarios de bloque anidados no cierran antes de tiempo', () {
      const script = 'SELECT /* externo /* interno ; */ fin */ 1; SELECT 2;';
      final statements = splitSqlScript(script, dbType: 'postgres');
      expect(statements.map((s) => s.sql).toList(), [
        'SELECT /* externo /* interno ; */ fin */ 1',
        'SELECT 2',
      ]);
    });

    test('descarta sentencias vacías o solo comentarios', () {
      const script = '''
-- solo un comentario
;
SELECT 1;

/* otro comentario */
;
''';
      final statements = splitSqlScript(script, dbType: 'postgres');
      expect(statements.map((s) => s.sql).toList(), ['SELECT 1']);
    });

    test('offsets y líneas apuntan al texto original', () {
      const script = 'SELECT 1;\nSELECT 2;\n  SELECT 3;';
      final statements = splitSqlScript(script, dbType: 'postgres');
      expect(statements[0].line, 1);
      expect(statements[1].line, 2);
      expect(statements[2].line, 3);
      for (final statement in statements) {
        expect(script.substring(statement.start, statement.end), statement.sql);
      }
      expect(statements[2].start, script.indexOf('SELECT 3'));
    });

    test('cadena sin cerrar lanza FormatException', () {
      expect(
        () => splitSqlScript("SELECT 'sin cerrar", dbType: 'postgres'),
        throwsFormatException,
      );
    });
  });

  group('splitSqlScript mysql', () {
    test(
      'comentarios # protegen su ; y quedan unidos a la sentencia siguiente',
      () {
        const script = 'SELECT 1; # línea con ;\nSELECT "a;b";';
        final statements = splitSqlScript(script, dbType: 'mysql');
        expect(statements.map((s) => s.sql).toList(), [
          'SELECT 1',
          '# línea con ;\nSELECT "a;b"',
        ]);
      },
    );

    test('escape de barra invertida dentro de cadenas', () {
      const script = r"SELECT 'a\'; b';";
      final statements = splitSqlScript(script, dbType: 'mysql');
      expect(statements.single.sql, r"SELECT 'a\'; b'");
    });

    test('identificadores con acento grave', () {
      const script = 'SELECT `a;b` FROM `t;u`;';
      final statements = splitSqlScript(script, dbType: 'mysql');
      expect(statements.single.sql, 'SELECT `a;b` FROM `t;u`');
    });

    test('DELIMITER cambia el separador y no se envía', () {
      const script = '''
DELIMITER //
CREATE PROCEDURE p()
BEGIN
  SELECT 1;
  SELECT 2;
END//
DELIMITER ;
SELECT 3;
''';
      final statements = splitSqlScript(script, dbType: 'mysql');
      expect(statements.length, 2);
      expect(statements[0].sql, contains('CREATE PROCEDURE p()'));
      expect(statements[0].sql, contains('SELECT 1;'));
      expect(statements[0].sql, contains('SELECT 2;'));
      expect(statements[0].sql, isNot(contains('DELIMITER')));
      expect(statements[1].sql, 'SELECT 3');
    });
  });

  group('splitSqlScript sqlserver', () {
    test('separa por líneas GO y conserva ; dentro del lote', () {
      const script = '''
SELECT 1;
SELECT 2;
GO
CREATE PROCEDURE p AS
BEGIN
  SELECT 3;
END
GO
SELECT 4;
''';
      final statements = splitSqlScript(script, dbType: 'sqlserver');
      expect(statements.length, 3);
      expect(statements[0].sql, 'SELECT 1;\nSELECT 2;');
      expect(statements[1].sql, contains('CREATE PROCEDURE p AS'));
      expect(statements[1].sql, contains('SELECT 3;'));
      expect(statements[2].sql, 'SELECT 4;');
    });

    test('GO no distingue mayúsculas y admite contador', () {
      const script = 'SELECT 1\ngo 3\nSELECT 2';
      final statements = splitSqlScript(script, dbType: 'sqlserver');
      expect(statements.map((s) => s.sql).toList(), ['SELECT 1', 'SELECT 2']);
    });

    test('GO dentro de una cadena no separa', () {
      const script = "SELECT 'línea1\nGO\nlínea2' AS texto;\nGO\nSELECT 2;";
      final statements = splitSqlScript(script, dbType: 'sqlserver');
      expect(statements.length, 2);
      expect(statements[0].sql, contains('GO'));
      expect(statements[1].sql, 'SELECT 2;');
    });

    test('identificadores entre corchetes', () {
      const script = 'SELECT [a;b] FROM [dbo].[t];\nGO';
      final statements = splitSqlScript(script, dbType: 'sqlserver');
      expect(statements.single.sql, 'SELECT [a;b] FROM [dbo].[t];');
    });
  });

  test('postgres: E-strings admiten comillas escapadas con barra', () {
    final statements = splitSqlScript(
      r"select E'a\';b'; select 'c:\'; select 3",
      dbType: 'postgres',
    );
    expect(statements.map((s) => s.sql), [
      r"select E'a\';b'",
      r"select 'c:\'",
      'select 3',
    ]);
  });

  group('statementAt', () {
    test('cursor dentro de una sentencia', () {
      const script = 'SELECT 1;\nSELECT 2;\nSELECT 3;';
      final statements = splitSqlScript(script, dbType: 'postgres');
      final offset = script.indexOf('SELECT 2') + 3;
      expect(statementAt(statements, offset), statements[1]);
    });

    test('cursor entre sentencias devuelve la anterior más cercana', () {
      const script = 'SELECT 1;\n\nSELECT 2;';
      final statements = splitSqlScript(script, dbType: 'postgres');
      final gapOffset = script.indexOf('\n\n') + 1;
      expect(statementAt(statements, gapOffset), statements[0]);
    });

    test('cursor antes de la primera sentencia no devuelve nada', () {
      const script = '\n  SELECT 1;';
      final statements = splitSqlScript(script, dbType: 'postgres');
      expect(statementAt(statements, 0), isNull);
    });

    test('lista vacía devuelve null', () {
      expect(statementAt(const [], 5), isNull);
    });
  });

  group('formatSql', () {
    test('separa cláusulas principales en líneas propias', () {
      final formatted = formatSql(
        'select a, b from t where x = 1 and y = 2 or z = 3 group by a having count(*) > 1 order by a limit 10 offset 5',
      );
      expect(
        formatted,
        'select a, b\n'
        'from t\n'
        'where x = 1\n'
        '  and y = 2\n'
        '  or z = 3\n'
        'group by a\n'
        'having count(*) > 1\n'
        'order by a\n'
        'limit 10\n'
        'offset 5',
      );
    });

    test('reconoce variantes de JOIN y UNION ALL', () {
      final formatted = formatSql(
        'select 1 from a left outer join b on a.id = b.id union all select 2',
      );
      expect(
        formatted,
        'select 1\n'
        'from a\n'
        'left outer join b\n'
        'on a.id = b.id\n'
        'union all\n'
        'select 2',
      );
    });

    test('no altera cadenas, identificadores ni comentarios', () {
      const sql =
          'SELECT "from", \'and or select\', `where` /* FROM WHERE */ FROM t';
      final formatted = formatSql(sql, dbType: 'mysql');
      expect(formatted, contains('"from"'));
      expect(formatted, contains("'and or select'"));
      expect(formatted, contains('`where`'));
      expect(formatted, contains('/* FROM WHERE */'));
      expect(formatted, startsWith('SELECT "from", \'and or select\''));
    });

    test('varias sentencias quedan separadas por línea en blanco', () {
      final formatted = formatSql('select 1; select 2;');
      expect(formatted, 'select 1;\n\nselect 2;');
    });

    test('normaliza espacios repetidos', () {
      final formatted = formatSql('select   1,   2   from    t');
      expect(formatted, 'select 1, 2\nfrom t');
    });

    test('texto vacío queda vacío y los comentarios sueltos se conservan', () {
      expect(formatSql(''), '');
      expect(formatSql('   '), '');
      expect(formatSql('-- solo comentario'), '-- solo comentario');
      expect(formatSql('select 1;\n-- fin'), 'select 1;\n\n-- fin');
    });

    test('lo que sigue a un comentario de línea no queda comentado', () {
      final formatted = formatSql('select 1 -- uno\n, 2 from t');
      expect(formatted, 'select 1 -- uno\n, 2\nfrom t');
      expect(formatSql('-- cabecera\nselect 1'), '-- cabecera\nselect 1');
    });

    test('respeta las reglas de cadenas de cada motor', () {
      // PostgreSQL: la barra invertida solo escapa en E'...'.
      expect(formatSql(r"select 'C:\'   ,   2"), r"select 'C:\', 2");
      expect(
        formatSql(r"select E'it\'s  ;  ok'   from t"),
        "select E'it\\'s  ;  ok'\nfrom t",
      );
      expect(
        formatSql('select "ventas"."clientes".id from "ventas"."clientes"'),
        'select "ventas"."clientes".id\nfrom "ventas"."clientes"',
      );
      expect(
        formatSql("select N'año'  from [dbo].[t]", dbType: 'sqlserver'),
        "select N'año'\nfrom [dbo].[t]",
      );
      // En PostgreSQL # es un operador, no un comentario.
      expect(formatSql('select 5 # 3 from t'), 'select 5 # 3\nfrom t');
      expect(
        formatSql(r"select 'a\'b  c' from t", dbType: 'mysql'),
        r"select 'a\'b  c'"
        '\nfrom t',
      );
      expect(
        () => formatSql("select 'sin cerrar"),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
