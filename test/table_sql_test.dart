import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/features/browse/relational/table_sql.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('quoteTableIdentifier', () {
    test('delimita cada motor y rechaza identificadores peligrosos', () {
      expect(quoteTableIdentifier('a"b', 'postgres'), '"a""b"');
      expect(quoteTableIdentifier('a`b', 'mysql'), '`a``b`');
      expect(quoteTableIdentifier('a]b', 'sqlserver'), '[a]]b]');
      expect(
        () => quoteTableIdentifier('', 'postgres'),
        throwsA(isA<DatabaseException>()),
      );
      expect(
        () => quoteTableIdentifier('a\u0000b', 'postgres'),
        throwsA(isA<DatabaseException>()),
      );
      expect(
        () => quoteTableIdentifier('a' * 257, 'postgres'),
        throwsA(isA<DatabaseException>()),
      );
      expect(
        () => quoteTableIdentifier('t', 'redis'),
        throwsA(isA<DatabaseException>()),
      );
    });
  });

  group('buildFilterClause', () {
    final numericColumn = {'name': 'saldo', 'data_type': 'numeric'};
    final textColumn = {'name': 'nota', 'data_type': 'text'};
    final boolColumn = {'name': 'activo', 'data_type': 'boolean'};

    test('isNull/notNull no usan parámetros', () {
      final isNull = buildFilterClause(
        filter: const ColumnFilter(column: 'nota', operator: 'isNull'),
        type: 'postgres',
        column: textColumn,
      );
      expect(isNull.sql, '"nota" IS NULL');
      expect(isNull.parameters, isEmpty);
      final notNull = buildFilterClause(
        filter: const ColumnFilter(column: 'nota', operator: 'notNull'),
        type: 'mysql',
        column: textColumn,
      );
      expect(notNull.sql, '`nota` IS NOT NULL');
      expect(notNull.parameters, isEmpty);
    });

    test('contains/starts/ends escapan !, % y _ con ESCAPE \'!\'', () {
      final contains = buildFilterClause(
        filter: const ColumnFilter(
          column: 'nota',
          operator: 'contains',
          value: '100%_seguro!',
        ),
        type: 'postgres',
        column: textColumn,
      );
      expect(contains.sql, "\"nota\" LIKE ? ESCAPE '!'");
      expect(contains.parameters, ['%100!%!_seguro!!%']);
      final starts = buildFilterClause(
        filter: const ColumnFilter(
          column: 'nota',
          operator: 'starts',
          value: 'ab',
        ),
        type: 'mysql',
        column: textColumn,
      );
      expect(starts.parameters, ['ab%']);
      final ends = buildFilterClause(
        filter: const ColumnFilter(
          column: 'nota',
          operator: 'ends',
          value: 'ab',
        ),
        type: 'sqlserver',
        column: textColumn,
      );
      expect(ends.parameters, ['%ab']);
    });

    test('postgres: LIKE sobre columna numérica hace CAST a texto', () {
      final clause = buildFilterClause(
        filter: const ColumnFilter(
          column: 'saldo',
          operator: 'contains',
          value: '5',
        ),
        type: 'postgres',
        column: numericColumn,
      );
      expect(clause.sql, "CAST(\"saldo\" AS TEXT) LIKE ? ESCAPE '!'");
    });

    test('postgres: comparación numérica válida envía num', () {
      final clause = buildFilterClause(
        filter: const ColumnFilter(
          column: 'saldo',
          operator: 'gt',
          value: '600',
        ),
        type: 'postgres',
        column: numericColumn,
      );
      expect(clause.sql, '"saldo" > ?');
      expect(clause.parameters, [600]);
      expect(clause.parameters.single, isA<num>());
    });

    test('postgres: numérico con valor no numérico cae a CAST AS TEXT', () {
      final clause = buildFilterClause(
        filter: const ColumnFilter(
          column: 'saldo',
          operator: 'eq',
          value: 'abc',
        ),
        type: 'postgres',
        column: numericColumn,
      );
      expect(clause.sql, 'CAST("saldo" AS TEXT) = ?');
      expect(clause.parameters, ['abc']);
    });

    test('postgres: columna booleana envía bool cuando el texto es válido', () {
      final clause = buildFilterClause(
        filter: const ColumnFilter(
          column: 'activo',
          operator: 'eq',
          value: 'true',
        ),
        type: 'postgres',
        column: boolColumn,
      );
      expect(clause.sql, '"activo" = ?');
      expect(clause.parameters, [true]);
      final invalid = buildFilterClause(
        filter: const ColumnFilter(
          column: 'activo',
          operator: 'ne',
          value: 'tal vez',
        ),
        type: 'postgres',
        column: boolColumn,
      );
      expect(invalid.sql, 'CAST("activo" AS TEXT) <> ?');
      expect(invalid.parameters, ['tal vez']);
    });

    test('postgres: columna de texto se compara sin CAST', () {
      final clause = buildFilterClause(
        filter: const ColumnFilter(
          column: 'nota',
          operator: 'eq',
          value: 'hola',
        ),
        type: 'postgres',
        column: textColumn,
      );
      expect(clause.sql, '"nota" = ?');
      expect(clause.parameters, ['hola']);
    });

    test('postgres: fecha, uuid o json usan CAST AS TEXT', () {
      for (final dataType in ['date', 'uuid', 'jsonb', 'timestamp']) {
        final column = {'name': 'dato', 'data_type': dataType};
        final equals = buildFilterClause(
          filter: const ColumnFilter(
            column: 'dato',
            operator: 'eq',
            value: '2026-01-02',
          ),
          type: 'postgres',
          column: column,
        );
        expect(equals.sql, 'CAST("dato" AS TEXT) = ?', reason: dataType);
        final like = buildFilterClause(
          filter: const ColumnFilter(
            column: 'dato',
            operator: 'contains',
            value: '01',
          ),
          type: 'postgres',
          column: column,
        );
        expect(
          like.sql,
          "CAST(\"dato\" AS TEXT) LIKE ? ESCAPE '!'",
          reason: dataType,
        );
      }
    });

    test('mysql y sqlserver comparan siempre con texto', () {
      for (final type in ['mysql', 'sqlserver']) {
        final clause = buildFilterClause(
          filter: const ColumnFilter(
            column: 'saldo',
            operator: 'le',
            value: '10',
          ),
          type: type,
          column: numericColumn,
        );
        expect(clause.parameters, ['10']);
        expect(clause.parameters.single, isA<String>());
      }
    });
  });

  group('buildTableQuery', () {
    final columns = [
      {'name': 'id', 'is_primary_key': true},
      {'name': 'nombre', 'is_primary_key': false, 'data_type': 'text'},
    ];

    test('delimita identificadores, pagina por PK y usa centinela', () {
      for (final type in ['postgres', 'mysql', 'sqlserver']) {
        final query = buildTableQuery(
          type: type,
          schema: 'esq',
          table: 'a"`];DROP TABLE x;--',
          columns: [
            {'name': 'id', 'is_primary_key': true},
          ],
          offset: 30,
        );
        expect(
          query.sql,
          contains('ORDER BY ${quoteTableIdentifier('id', type)}'),
        );
        expect(
          query.sql,
          contains(quoteTableIdentifier('a"`];DROP TABLE x;--', type)),
        );
        expect(
          query.sql,
          endsWith(
            type == 'sqlserver'
                ? 'OFFSET 30 ROWS FETCH NEXT 31 ROWS ONLY;'
                : 'LIMIT 31 OFFSET 30;',
          ),
        );
        expect(query.parameters, isEmpty);
      }
      expect(
        () => buildTableQuery(
          type: 'postgres',
          schema: '',
          table: 't',
          columns: const [],
          offset: -1,
        ),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('sin clave primaria, sqlserver usa ORDER BY (SELECT NULL)', () {
      final query = buildTableQuery(
        type: 'sqlserver',
        schema: '',
        table: 't',
        columns: const [],
        offset: 0,
      );
      expect(query.sql, contains('ORDER BY (SELECT NULL)'));
    });

    test('orden por columna elegida desempata con la clave primaria', () {
      final query = buildTableQuery(
        type: 'postgres',
        schema: '',
        table: 'personas',
        columns: columns,
        sortColumn: 'nombre',
        sortDirection: 'desc',
        offset: 0,
      );
      expect(query.sql, contains('ORDER BY "nombre" DESC, "id"'));
    });

    test('ordenar por la propia clave primaria no la repite', () {
      final query = buildTableQuery(
        type: 'postgres',
        schema: '',
        table: 'personas',
        columns: columns,
        sortColumn: 'id',
        sortDirection: 'asc',
        offset: 0,
      );
      expect('ORDER BY "id" ASC'.allMatches(query.sql).length, 1);
      expect(query.sql, isNot(contains('"id" ASC, "id"')));
    });

    test('combina filtros con AND y expone parámetros en orden', () {
      final query = buildTableQuery(
        type: 'mysql',
        schema: '',
        table: 'clientes',
        columns: [
          {'name': 'id', 'is_primary_key': true},
          {'name': 'saldo', 'data_type': 'decimal', 'is_primary_key': false},
          {'name': 'nota', 'data_type': 'text', 'is_primary_key': false},
        ],
        filters: const [
          ColumnFilter(column: 'saldo', operator: 'gt', value: '100'),
          ColumnFilter(column: 'nota', operator: 'notNull'),
        ],
        offset: 0,
      );
      expect(query.sql, contains('WHERE `saldo` > ? AND `nota` IS NOT NULL'));
      expect(query.parameters, ['100']);
    });

    test('filtro con columna desconocida se rechaza', () {
      expect(
        () => buildTableQuery(
          type: 'postgres',
          schema: '',
          table: 't',
          columns: columns,
          filters: const [
            ColumnFilter(column: 'inexistente', operator: 'eq', value: '1'),
          ],
          offset: 0,
        ),
        throwsA(isA<DatabaseException>()),
      );
    });
  });

  group('buildTableExportQuery', () {
    final columns = [
      {'name': 'id', 'is_primary_key': true},
      {'name': 'nombre', 'is_primary_key': false, 'data_type': 'text'},
    ];

    test('sin filtros ni orden: solo SELECT y ORDER BY por PK, sin LIMIT', () {
      final query = buildTableExportQuery(
        type: 'postgres',
        schema: 'public',
        table: 'personas',
        columns: columns,
      );
      expect(query.sql, 'SELECT * FROM "public"."personas" ORDER BY "id";');
      expect(query.sql, isNot(contains('LIMIT')));
      expect(query.sql, isNot(contains('OFFSET')));
      expect(query.parameters, isEmpty);
    });

    test('mismos filtros y orden que la página, sin paginar', () {
      final query = buildTableExportQuery(
        type: 'mysql',
        schema: '',
        table: 'clientes',
        columns: [
          {'name': 'id', 'is_primary_key': true},
          {'name': 'saldo', 'data_type': 'decimal', 'is_primary_key': false},
          {'name': 'nota', 'data_type': 'text', 'is_primary_key': false},
        ],
        filters: const [
          ColumnFilter(column: 'saldo', operator: 'gt', value: '100'),
        ],
        sortColumn: 'nota',
        sortDirection: 'desc',
      );
      expect(
        query.sql,
        'SELECT * FROM `clientes` WHERE `saldo` > ? ORDER BY `nota` DESC, `id`;',
      );
      expect(query.parameters, ['100']);
      expect(query.sql, isNot(contains('LIMIT')));
    });

    test('sqlserver tampoco pagina: sin TOP/OFFSET', () {
      final query = buildTableExportQuery(
        type: 'sqlserver',
        schema: 'dbo',
        table: 't',
        columns: const [],
      );
      expect(query.sql, 'SELECT * FROM [dbo].[t];');
    });

    test('filtro con columna desconocida se rechaza', () {
      expect(
        () => buildTableExportQuery(
          type: 'postgres',
          schema: '',
          table: 't',
          columns: columns,
          filters: const [
            ColumnFilter(column: 'inexistente', operator: 'eq', value: '1'),
          ],
        ),
        throwsA(isA<DatabaseException>()),
      );
    });
  });

  group('changeSqlPreview y changeSummary', () {
    test('insert con valores genera columnas y parámetros aparte', () {
      final preview = changeSqlPreview(
        type: 'postgres',
        schema: 'public',
        table: 'clientes',
        change: {
          'kind': 'insert',
          'values': {'nombre': 'Ada', 'nota': null},
        },
      );
      expect(
        preview.sql,
        'INSERT INTO "public"."clientes" ("nombre", "nota") VALUES (?, ?);',
      );
      expect(preview.parameters, ['Ada', null]);
      expect(
        changeSummary({
          'kind': 'insert',
          'values': {'nombre': 'Ada'},
        }),
        contains('Ada'),
      );
    });

    test('insert sin valores usa DEFAULT VALUES salvo en mysql', () {
      final pg = changeSqlPreview(
        type: 'postgres',
        schema: '',
        table: 't',
        change: const {'kind': 'insert', 'values': {}},
      );
      expect(pg.sql, 'INSERT INTO "t" DEFAULT VALUES;');
      final mysql = changeSqlPreview(
        type: 'mysql',
        schema: '',
        table: 't',
        change: const {'kind': 'insert', 'values': {}},
      );
      expect(mysql.sql, 'INSERT INTO `t` () VALUES ();');
    });

    test('update combina SET y WHERE con parámetros separados', () {
      final preview = changeSqlPreview(
        type: 'mysql',
        schema: '',
        table: 'clientes',
        change: {
          'kind': 'update',
          'values': {'nombre': 'Nuevo'},
          'primaryKey': {'id': 5},
        },
      );
      expect(preview.sql, 'UPDATE `clientes` SET `nombre` = ? WHERE `id` = ?;');
      expect(preview.parameters, ['Nuevo', 5]);
      expect(
        changeSummary({
          'kind': 'update',
          'values': {'nombre': 'Nuevo'},
          'primaryKey': {'id': 5},
        }),
        'Actualizar fila (id = 5): nombre → Nuevo',
      );
    });

    test('delete usa solo la clave primaria como parámetros', () {
      final preview = changeSqlPreview(
        type: 'sqlserver',
        schema: 'dbo',
        table: 'clientes',
        change: const {
          'kind': 'delete',
          'primaryKey': {'id': 7},
        },
      );
      expect(preview.sql, 'DELETE FROM [dbo].[clientes] WHERE [id] = ?;');
      expect(preview.parameters, [7]);
      expect(
        changeSummary(const {
          'kind': 'delete',
          'primaryKey': {'id': 7},
        }),
        'Eliminar fila (id = 7)',
      );
    });
  });

  group('inserción: modo inicial y aviso', () {
    test('autoincremento y secuencias empiezan en omitir', () {
      final autoIncrement = {'extra': 'YES', 'is_nullable': false};
      expect(initialInsertMode(autoIncrement), 'omit');
      expect(insertModeHint(autoIncrement), 'La base genera el valor.');
      final sequence = {
        'column_default': 'nextval(\'clientes_id_seq\'::regclass)',
        'is_nullable': false,
      };
      expect(initialInsertMode(sequence), 'omit');
      expect(insertModeHint(sequence), isNotNull);
    });

    test('columna con predeterminado empieza en omitir con el valor', () {
      final withDefault = {'column_default': "'activo'", 'is_nullable': false};
      expect(initialInsertMode(withDefault), 'omit');
      expect(insertModeHint(withDefault), 'Predeterminado: \'activo\'');
    });

    test('NOT NULL sin predeterminado empieza en asignar valor', () {
      final required = {'is_nullable': false};
      expect(initialInsertMode(required), 'value');
      expect(insertModeHint(required), isNull);
    });

    test('columna anulable sin predeterminado empieza en omitir', () {
      final optional = {'is_nullable': true};
      expect(initialInsertMode(optional), 'omit');
    });

    test('solo exige valor la columna NOT NULL que la base no completa', () {
      expect(columnRequiresValue({'is_nullable': false}), isTrue);
      expect(columnRequiresValue({'is_nullable': true}), isFalse);
      expect(
        columnRequiresValue({'is_nullable': false, 'extra': 'YES'}),
        isFalse,
      );
      expect(
        columnRequiresValue({'is_nullable': false, 'column_default': '0'}),
        isFalse,
      );
    });

    test('texto vacío solo vale en columnas de texto', () {
      for (final type in ['int4', 'BIGINT', 'numeric', 'DECIMAL', 'bool']) {
        expect(columnAcceptsEmptyText({'data_type': type}), isFalse);
      }
      for (final type in ['date', 'timestamptz', 'DATETIME', 'uuid', 'jsonb']) {
        expect(columnAcceptsEmptyText({'data_type': type}), isFalse);
      }
      for (final type in ['text', 'varchar', 'VARCHAR', 'bpchar', 'LONGTEXT']) {
        expect(columnAcceptsEmptyText({'data_type': type}), isTrue);
      }
    });

    test('rowDraftErrors: obligatoria omitida y número vacío', () {
      const columns = [
        {'name': 'id', 'data_type': 'int4', 'is_nullable': false},
        {'name': 'texto', 'data_type': 'text', 'is_nullable': false},
        {'name': 'nota', 'data_type': 'text', 'is_nullable': true},
      ];
      // El caso real: `notas.id` sin predeterminado, omitida al insertar.
      expect(
        rowDraftErrors(
          columns: columns,
          modes: {'id': 'omit', 'texto': 'value', 'nota': 'omit'},
          texts: {'texto': 'prueba'},
          inserting: true,
        ),
        {'id': 'Obligatoria: no admite NULL ni tiene valor predeterminado.'},
      );
      expect(
        rowDraftErrors(
          columns: columns,
          modes: {'id': 'value', 'texto': 'value', 'nota': 'omit'},
          texts: {'id': ' ', 'texto': ''},
          inserting: true,
        ),
        {'id': 'Escribe un valor para int4.'},
      );
      // Texto vacío en una columna de texto es un valor válido.
      expect(
        rowDraftErrors(
          columns: columns,
          modes: {'id': 'value', 'texto': 'value', 'nota': 'omit'},
          texts: {'id': '3', 'texto': ''},
          inserting: true,
        ),
        isEmpty,
      );
      // Al actualizar, «Conservar» nunca es un error.
      expect(
        rowDraftErrors(
          columns: columns,
          modes: {'id': 'omit', 'texto': 'omit', 'nota': 'value'},
          texts: {'nota': ''},
          inserting: false,
        ),
        isEmpty,
      );
    });
  });

  test('tableTypeLabel e isViewType distinguen tablas y vistas', () {
    expect(tableTypeLabel('TABLE'), 'Tabla');
    expect(tableTypeLabel('BASE TABLE'), 'Tabla');
    expect(tableTypeLabel('VIEW'), 'Vista');
    expect(tableTypeLabel('MATERIALIZED VIEW'), 'Vista');
    expect(isViewType('VIEW'), isTrue);
    expect(isViewType('TABLE'), isFalse);
  });

  test('openTableConsoleSql usa TOP en sqlserver y LIMIT en los demás', () {
    expect(
      openTableConsoleSql('sqlserver', 'dbo', 'clientes'),
      'SELECT TOP 100 * FROM [dbo].[clientes];',
    );
    expect(
      openTableConsoleSql('postgres', 'public', 'clientes'),
      'SELECT * FROM "public"."clientes" LIMIT 100;',
    );
    expect(
      openTableConsoleSql('mysql', '', 'clientes'),
      'SELECT * FROM `clientes` LIMIT 100;',
    );
  });
}
