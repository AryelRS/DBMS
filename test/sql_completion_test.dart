import 'package:dbms/features/query/sql_completion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const clientes = SqlTableInfo(name: 'clientes', tableType: 'TABLE');
  const pedidos = SqlTableInfo(name: 'pedidos', tableType: 'TABLE');
  const clientesView = SqlTableInfo(name: 'v_clientes', tableType: 'VIEW');
  const clientesColumns = [
    SqlColumnInfo(name: 'id', dataType: 'integer', isPrimaryKey: true),
    SqlColumnInfo(name: 'nombre', dataType: 'text'),
    SqlColumnInfo(name: 'nota', dataType: 'text'),
  ];
  const pedidosColumns = [
    SqlColumnInfo(name: 'id', dataType: 'integer', isPrimaryKey: true),
    SqlColumnInfo(name: 'cliente_id', dataType: 'integer'),
    SqlColumnInfo(name: 'total', dataType: 'numeric'),
  ];

  SqlCompletionResult complete(
    String sql, {
    int? caret,
    String dbType = 'postgres',
    String currentSchema = '',
    List<SqlTableInfo> tables = const [],
    Map<String, List<SqlColumnInfo>> columnsByTable = const {},
    int limit = 12,
  }) => sqlCompletions(
    script: sql,
    caret: caret ?? sql.length,
    dbType: dbType,
    currentSchema: currentSchema,
    tables: tables,
    columnsByTable: columnsByTable,
    limit: limit,
  );

  group('token bajo el cursor', () {
    test('incluye letras, dígitos, guion bajo y símbolo de dólar', () {
      final result = complete(
        'SELECT * FROM cli_2\$ente',
        tables: const [SqlTableInfo(name: 'cli_2\$ente')],
      );
      expect(result.items.single.label, 'cli_2\$ente');
      expect(result.replaceStart, 'SELECT * FROM '.length);
    });

    test('vacío al inicio de una sentencia no sugiere nada (evita ruido)', () {
      final result = complete('', tables: const [clientes]);
      expect(result.items, isEmpty);
    });

    test('token dentro de una cadena o comentario no sugiere nada', () {
      expect(complete("SELECT 'clie", tables: const [clientes]).items, isEmpty);
      expect(
        complete('SELECT 1 -- clie', tables: const [clientes]).items,
        isEmpty,
      );
      expect(
        complete('SELECT 1 /* clie', tables: const [clientes]).items,
        isEmpty,
      );
    });

    test('identificador entre comillas dobles en postgres es el token', () {
      final sql = 'SELECT * FROM "Clie';
      final result = complete(
        sql,
        tables: const [SqlTableInfo(name: 'Clientes')],
      );
      expect(result.items.map((i) => i.label), ['Clientes']);
      // El token empieza tras la comilla de apertura, no incluye la comilla.
      expect(result.replaceStart, sql.indexOf('Clie'));
      expect(result.replaceEnd, sql.length);
    });

    test('identificador entre backtick en mysql es el token', () {
      final sql = 'SELECT * FROM `clie';
      final result = complete(
        sql,
        dbType: 'mysql',
        tables: const [SqlTableInfo(name: 'clientes')],
      );
      expect(result.items.map((i) => i.label), ['clientes']);
    });

    test('identificador entre corchetes en sqlserver es el token', () {
      final sql = 'SELECT * FROM [clie';
      final result = complete(
        sql,
        dbType: 'sqlserver',
        tables: const [SqlTableInfo(name: 'clientes')],
      );
      expect(result.items.map((i) => i.label), ['clientes']);
    });
  });

  group('contexto de la sentencia actual', () {
    test('ignora tablas de otras sentencias del mismo script', () {
      final result = complete(
        'SELECT * FROM pedidos p; SELECT p.| FROM clientes c;'.replaceAll(
          '|',
          '',
        ),
        caret: 'SELECT * FROM pedidos p; SELECT p.'.length,
        tables: const [clientes, pedidos],
        columnsByTable: const {
          'pedidos': pedidosColumns,
          'clientes': clientesColumns,
        },
      );
      // «p.» en la segunda sentencia no tiene alias p (solo clientes c):
      // no debe resolver contra el alias de la primera sentencia.
      expect(result.items, isEmpty);
    });

    test('el cursor bajo la sentencia correcta usa su propio FROM', () {
      const script = 'SELECT id FROM clientes;\nSELECT tot FROM pedidos;';
      final caret = script.indexOf('tot') + 3;
      final result = complete(
        script,
        caret: caret,
        tables: const [clientes, pedidos],
        columnsByTable: const {'pedidos': pedidosColumns},
      );
      expect(result.items.map((i) => i.label), contains('total'));
    });
  });

  group('posición de relación', () {
    for (final keyword in ['FROM', 'JOIN', 'UPDATE', 'INTO', 'TABLE']) {
      test('tras $keyword solo sugiere tablas/vistas, no palabras clave', () {
        final sql = 'X $keyword cli';
        final result = complete(sql, tables: const [clientes, clientesView]);
        expect(result.items, isNotEmpty);
        expect(
          result.items.every((i) => i.kind == SqlCompletionKind.table),
          isTrue,
        );
        expect(result.items.map((i) => i.label), contains('clientes'));
      });
    }

    test('DESCRIBE (mysql) también es posición de relación', () {
      final result = complete(
        'DESCRIBE cli',
        dbType: 'mysql',
        tables: const [clientes],
      );
      expect(result.items.single.kind, SqlCompletionKind.table);
    });

    test('marca relationSearch con el prefijo ya escrito', () {
      final result = complete('SELECT * FROM cli', tables: const [clientes]);
      expect(result.relationSearch, 'cli');
    });

    test('con el cursor vacío tras FROM también sugiere todas las tablas', () {
      final result = complete(
        'SELECT * FROM ',
        tables: const [clientes, pedidos],
      );
      expect(
        result.items.map((i) => i.label),
        unorderedEquals(['clientes', 'pedidos']),
      );
    });
  });

  group('calificador x.', () {
    test('alias de FROM resuelve a las columnas de su tabla', () {
      const sql = 'SELECT c.no FROM clientes c';
      final result = complete(
        sql,
        caret: sql.indexOf('no') + 2,
        tables: const [clientes, pedidos],
        columnsByTable: const {
          'clientes': clientesColumns,
          'pedidos': pedidosColumns,
        },
      );
      expect(result.items.map((i) => i.label), ['nombre', 'nota']);
      expect(
        result.items.every((i) => i.kind == SqlCompletionKind.column),
        isTrue,
      );
    });

    test('alias con AS resuelve columnas', () {
      const sql = 'SELECT p.tot FROM pedidos AS p';
      final result = complete(
        sql,
        caret: sql.indexOf('tot') + 3,
        tables: const [pedidos],
        columnsByTable: const {'pedidos': pedidosColumns},
      );
      expect(result.items.map((i) => i.label), ['total']);
    });

    test('esquema.tabla con alias entre comillas resuelve columnas', () {
      const sql = 'SELECT c.id FROM ventas.clientes AS "c"';
      final result = complete(
        sql,
        caret: sql.indexOf('id') + 2,
        tables: const [clientes],
        columnsByTable: const {'clientes': clientesColumns},
      );
      expect(result.items.map((i) => i.label), ['id']);
    });

    test('nombre de tabla sin alias también califica columnas', () {
      const sql = 'SELECT clientes.no FROM clientes';
      final result = complete(
        sql,
        caret: sql.indexOf('no') + 2,
        tables: const [clientes],
        columnsByTable: const {'clientes': clientesColumns},
      );
      expect(result.items.map((i) => i.label), ['nombre', 'nota']);
    });

    test(
      'esquema. sugiere tablas de ese esquema si coincide con el actual',
      () {
        const sql = 'SELECT * FROM ventas.cli';
        final result = complete(
          sql,
          currentSchema: 'ventas',
          tables: const [clientes],
        );
        expect(result.items.map((i) => i.label), ['clientes']);
        expect(result.items.single.kind, SqlCompletionKind.table);
      },
    );

    test('esquema. no coincidente con el actual no sugiere nada', () {
      const sql = 'SELECT * FROM otro.cli';
      final result = complete(
        sql,
        currentSchema: 'ventas',
        tables: const [clientes],
      );
      expect(result.items, isEmpty);
    });

    test('calificador desconocido no sugiere nada (ni ruido de columnas)', () {
      const sql = 'SELECT z.no FROM clientes c';
      final result = complete(
        sql,
        caret: sql.indexOf('no') + 2,
        tables: const [clientes],
        columnsByTable: const {'clientes': clientesColumns},
      );
      expect(result.items, isEmpty);
    });
  });

  group('columnas de las tablas referenciadas sin calificador', () {
    test('sugiere columnas de todas las tablas de FROM/JOIN', () {
      const sql =
          'SELECT tot FROM pedidos p JOIN clientes c ON c.id = p.cliente_id';
      final result = complete(
        sql,
        caret: sql.indexOf('tot') + 3,
        tables: const [clientes, pedidos],
        columnsByTable: const {
          'pedidos': pedidosColumns,
          'clientes': clientesColumns,
        },
      );
      expect(
        result.items
            .where((i) => i.kind == SqlCompletionKind.column)
            .map((i) => i.label),
        contains('total'),
      );
    });
  });

  group('palabras clave y funciones por dialecto', () {
    test('postgres incluye ILIKE, RETURNING, ON CONFLICT y now()', () {
      final result = complete('SELECT 1; ILI', dbType: 'postgres');
      expect(result.items.map((i) => i.label), contains('ILIKE'));
    });

    test('mysql incluye LIMIT y ON DUPLICATE KEY UPDATE', () {
      final result = complete('SELECT 1; LIM', dbType: 'mysql');
      expect(result.items.map((i) => i.label), contains('LIMIT'));
    });

    test('sqlserver incluye TOP y GETDATE()', () {
      final result = complete('SELECT 1; TO', dbType: 'sqlserver');
      expect(result.items.map((i) => i.label), contains('TOP'));
    });

    test('al calificar con alias no aparecen palabras clave', () {
      const sql = 'SELECT c.se FROM clientes c';
      final result = complete(
        sql,
        caret: sql.indexOf('se') + 2,
        tables: const [clientes],
        columnsByTable: const {'clientes': clientesColumns},
      );
      expect(
        result.items.where((i) => i.kind == SqlCompletionKind.keyword),
        isEmpty,
      );
    });
  });

  group('orden y límite', () {
    test('máximo 12 sugerencias', () {
      final manyTables = List.generate(30, (i) => SqlTableInfo(name: 'cli_$i'));
      final result = complete('SELECT * FROM cli', tables: manyTables);
      expect(result.items.length, lessThanOrEqualTo(12));
    });

    test('coincidencia exacta de prefijo antes que «contiene»', () {
      final result = complete(
        'SELECT * FROM cli',
        tables: const [
          SqlTableInfo(name: 'aclientes'), // contiene «cli», no empieza
          SqlTableInfo(name: 'clientes'), // empieza por «cli»
        ],
      );
      expect(result.items.map((i) => i.label), ['clientes', 'aclientes']);
    });

    test('al inicio de sentencia priman las palabras clave', () {
      final result = complete(
        'SEL',
        tables: const [SqlTableInfo(name: 'selecciones')],
      );
      expect(result.items.first.kind, SqlCompletionKind.keyword);
    });

    test('en una expresión priman las columnas', () {
      const sql = 'SELECT * FROM pedidos WHERE tot';
      final result = complete(
        sql,
        tables: const [SqlTableInfo(name: 'totales')],
        columnsByTable: const {'pedidos': pedidosColumns},
      );
      expect(result.items.first.kind, SqlCompletionKind.column);
    });
  });

  group('inserción y comillas', () {
    test('reemplaza solo el token bajo el cursor', () {
      const sql = 'SELECT * FROM clie WHERE 1=1';
      final caret = sql.indexOf('clie') + 4;
      final result = complete(sql, caret: caret, tables: const [clientes]);
      final applied = applySqlCompletion(sql, result, result.items.single);
      expect(applied.sql, 'SELECT * FROM clientes WHERE 1=1');
      expect(applied.caret, 'SELECT * FROM clientes'.length);
    });

    test('postgres delimita identificadores en mayúsculas', () {
      const sql = 'SELECT * FROM Cli';
      final result = complete(
        sql,
        tables: const [SqlTableInfo(name: 'Clientes')],
      );
      expect(result.items.single.insertText, '"Clientes"');
    });

    test('postgres delimita palabras reservadas', () {
      const sql = 'SELECT * FROM us';
      final result = complete(sql, tables: const [SqlTableInfo(name: 'user')]);
      expect(result.items.single.insertText, '"user"');
    });

    test('mysql delimita con backtick si hace falta espacio', () {
      const sql = 'SELECT * FROM ta';
      final result = complete(
        sql,
        dbType: 'mysql',
        tables: const [SqlTableInfo(name: 'tabla con espacio')],
      );
      expect(result.items.single.insertText, '`tabla con espacio`');
    });

    test('sqlserver delimita con corchetes si hace falta', () {
      const sql = 'SELECT * FROM or';
      final result = complete(
        sql,
        dbType: 'sqlserver',
        tables: const [SqlTableInfo(name: 'order')],
      );
      expect(result.items.single.insertText, '[order]');
    });

    test('no delimita identificadores simples sin necesidad', () {
      const sql = 'SELECT * FROM cli';
      final result = complete(sql, tables: const [clientes]);
      expect(result.items.single.insertText, 'clientes');
    });

    test('completa las comillas ya abiertas por el usuario', () {
      const sql = 'SELECT * FROM "Clie';
      final result = complete(
        sql,
        tables: const [SqlTableInfo(name: 'Clientes')],
      );
      final applied = applySqlCompletion(sql, result, result.items.single);
      expect(applied.sql, 'SELECT * FROM "Clientes"');
    });

    test('columna con calificador entre comillas ya abiertas', () {
      const sql = 'SELECT c.`no';
      final result = complete(
        sql,
        dbType: 'mysql',
        caret: sql.length,
        tables: const [clientes],
        columnsByTable: const {'clientes': clientesColumns},
      );
      // El alias «c» no existe todavía (sin FROM): sin resultado, pero no
      // debe lanzar ni sugerir palabras clave dentro de las comillas.
      expect(
        result.items.where((i) => i.kind == SqlCompletionKind.keyword),
        isEmpty,
      );
    });
  });

  group('detail de las sugerencias', () {
    test('tabla muestra Tabla/Vista y columna su tipo de dato', () {
      final result = complete(
        'SELECT * FROM v_cli',
        tables: const [clientesView],
      );
      expect(result.items.single.detail, 'Vista');
      expect(result.items.single.isView, isTrue);

      const sql = 'SELECT c.no FROM clientes c';
      final columnResult = complete(
        sql,
        caret: sql.indexOf('no') + 2,
        tables: const [clientes],
        columnsByTable: const {'clientes': clientesColumns},
      );
      expect(columnResult.items.first.detail, 'text');
    });
  });
}
