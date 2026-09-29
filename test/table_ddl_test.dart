import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/features/browse/relational/table_ddl.dart';
import 'package:flutter_test/flutter_test.dart';

CreateTableDraft _draft({String schema = 'public', String name = 'personas'}) =>
    CreateTableDraft(schema: schema)..name = name;

ColumnDraft _column(
  String name,
  String dataType, {
  bool nullable = true,
  bool primaryKey = false,
  bool autoIncrement = false,
  bool unique = false,
}) => ColumnDraft(dataType: dataType)
  ..name = name
  ..nullable = nullable
  ..primaryKey = primaryKey
  ..autoIncrement = autoIncrement
  ..unique = unique;

void main() {
  group('validateColumnDraft', () {
    test('columna sin nombre ni tipo reporta ambos errores', () {
      final column = ColumnDraft();
      final errors = validateColumnDraft(column, 'postgres');
      expect(errors, contains('Escribe el nombre de la columna.'));
      expect(errors.any((e) => e.contains('elige un tipo de dato')), isTrue);
    });

    test('tipo fuera de la lista cerrada se rechaza', () {
      final column = _column('c', 'DROP TABLE x');
      final errors = validateColumnDraft(column, 'postgres');
      expect(errors.any((e) => e.contains('no está permitido')), isTrue);
    });

    test('longitud y escala deben ser enteras y coherentes', () {
      final base = _column('c', 'VARCHAR');
      expect(
        validateColumnDraft(base..length = 'abc', 'postgres'),
        contains('La columna «c»: la longitud debe ser un entero positivo.'),
      );
      final negativeLength = _column('c', 'VARCHAR')..length = '-1';
      expect(
        validateColumnDraft(
          negativeLength,
          'postgres',
        ).any((e) => e.contains('longitud debe ser un entero positivo')),
        isTrue,
      );
      final scaleWithoutLength = _column('c', 'NUMERIC')..scale = '2';
      expect(
        validateColumnDraft(scaleWithoutLength, 'postgres'),
        contains('La columna «c»: indica la longitud si defines una escala.'),
      );
      final scaleNotInt = _column('c', 'NUMERIC')
        ..length = '10'
        ..scale = '-1';
      expect(
        validateColumnDraft(
          scaleNotInt,
          'postgres',
        ).any((e) => e.contains('escala debe ser un entero no negativo')),
        isTrue,
      );
      final scaleTooBig = _column('c', 'NUMERIC')
        ..length = '4'
        ..scale = '10';
      expect(
        validateColumnDraft(scaleTooBig, 'postgres'),
        contains('La columna «c»: la escala no puede superar la longitud.'),
      );
      final ok = _column('c', 'NUMERIC')
        ..length = '10'
        ..scale = '2';
      expect(validateColumnDraft(ok, 'postgres'), isEmpty);
    });

    test('autoincremento solo en tipos enteros por motor', () {
      final textAuto = _column('c', 'TEXT', autoIncrement: true);
      expect(
        validateColumnDraft(
          textAuto,
          'postgres',
        ).any((e) => e.contains('no admite autoincremento')),
        isTrue,
      );
      final intAuto = _column('c', 'BIGINT', autoIncrement: true);
      expect(validateColumnDraft(intAuto, 'postgres'), isEmpty);
      final tinyintMysql = _column('c', 'TINYINT', autoIncrement: true);
      expect(validateColumnDraft(tinyintMysql, 'mysql'), isEmpty);
      final tinyintPostgres = _column('c', 'TINYINT', autoIncrement: true);
      expect(
        validateColumnDraft(
          tinyintPostgres,
          'postgres',
        ).any((e) => e.contains('no está permitido')),
        isTrue,
      );
    });

    test('valor predeterminado literal numérico y booleano se valida', () {
      final badNumber = _column('c', 'INTEGER')
        ..defaultMode = 'literal'
        ..defaultLiteralType = 'number'
        ..defaultValue = 'no-es-numero';
      expect(
        validateColumnDraft(badNumber, 'postgres'),
        contains(
          'La columna «c»: el valor predeterminado numérico no es válido.',
        ),
      );
      final goodNumber = _column('c', 'INTEGER')
        ..defaultMode = 'literal'
        ..defaultLiteralType = 'number'
        ..defaultValue = '42';
      expect(validateColumnDraft(goodNumber, 'postgres'), isEmpty);
      final badBool = _column('c', 'BOOLEAN')
        ..defaultMode = 'literal'
        ..defaultLiteralType = 'boolean'
        ..defaultValue = 'tal vez';
      expect(
        validateColumnDraft(badBool, 'postgres'),
        contains(
          'La columna «c»: elige verdadero o falso para el valor predeterminado.',
        ),
      );
    });

    test('expresión avanzada vacía exige texto o «Ninguno»', () {
      final empty = _column('c', 'TIMESTAMP')..defaultMode = 'expression';
      expect(
        validateColumnDraft(empty, 'postgres'),
        contains(
          'La columna «c»: escribe la expresión predeterminada o elige «Ninguno».',
        ),
      );
    });
  });

  group('validateCreateTableDraft', () {
    test('SQL Server no está admitido por el diseñador todavía', () {
      final draft = _draft()..columns.add(_column('id', 'BIGINT'));
      expect(
        validateCreateTableDraft(draft, 'sqlserver'),
        contains('Este motor no admite todavía el diseñador visual de tablas.'),
      );
    });

    test('nombre de tabla y al menos una columna son obligatorios', () {
      final draft = CreateTableDraft(schema: 'public');
      final errors = validateCreateTableDraft(draft, 'postgres');
      expect(errors, contains('Escribe el nombre de la tabla.'));
      expect(errors, contains('Añade al menos una columna.'));
    });

    test('nombres de columna duplicados sin distinguir mayúsculas', () {
      final draft = _draft()
        ..columns.addAll([
          _column('Id', 'BIGINT', primaryKey: true, nullable: false),
          _column('id', 'INTEGER'),
        ]);
      expect(
        validateCreateTableDraft(draft, 'postgres'),
        contains('El nombre de columna «id» está repetido.'),
      );
    });

    test('índice y clave foránea referencian columnas inexistentes', () {
      final draft = _draft()
        ..columns.add(
          _column('id', 'BIGINT', primaryKey: true, nullable: false),
        )
        ..indexes.add(
          IndexDraft()
            ..name = 'idx_x'
            ..columns.add('fantasma'),
        )
        ..foreignKeys.add(
          ForeignKeyDraft()
            ..name = 'fk_x'
            ..column = 'otro_fantasma'
            ..referenceTable = 'otra'
            ..referenceColumn = 'id',
        );
      final errors = validateCreateTableDraft(draft, 'postgres');
      expect(
        errors.any((e) => e.contains('la columna «fantasma» no existe')),
        isTrue,
      );
      expect(
        errors.any((e) => e.contains('la columna «otro_fantasma» no existe')),
        isTrue,
      );
    });

    test(
      'nombres de restricción repetidos entre índices y claves foráneas',
      () {
        final draft = _draft()
          ..columns.add(
            _column('id', 'BIGINT', primaryKey: true, nullable: false),
          )
          ..indexes.add(
            IndexDraft()
              ..name = 'dup'
              ..columns.add('id'),
          )
          ..foreignKeys.add(
            ForeignKeyDraft()
              ..name = 'dup'
              ..column = 'id'
              ..referenceTable = 'otra'
              ..referenceColumn = 'id',
          );
        expect(
          validateCreateTableDraft(draft, 'postgres'),
          contains('El nombre de restricción «dup» está repetido.'),
        );
      },
    );

    test('opciones de MySQL solo admiten letras, números y guion bajo', () {
      final draft = _draft(name: 't')
        ..columns.add(
          _column('id', 'BIGINT', primaryKey: true, nullable: false),
        )
        ..engine = 'InnoDB; DROP TABLE x'
        ..charset = 'utf8mb4';
      expect(
        validateCreateTableDraft(
          draft,
          'mysql',
        ).any((e) => e.contains('motor de almacenamiento')),
        isTrue,
      );
    });
  });

  group('buildCreateTableStatements: casos de inyección en nombres', () {
    test('postgres delimita nombres peligrosos en todas las sentencias', () {
      final draft = _draft(name: 'a"; DROP TABLE secretos;--')
        ..columns.add(
          _column(
            'id"; DROP TABLE secretos;--',
            'BIGINT',
            primaryKey: true,
            nullable: false,
            autoIncrement: true,
          ),
        )
        ..indexes.add(
          IndexDraft()
            ..name = 'idx"; DROP TABLE secretos;--'
            ..columns.add('id"; DROP TABLE secretos;--'),
        );
      final statements = buildCreateTableStatements(draft, 'postgres');
      expect(validateCreateTableDraft(draft, 'postgres'), isEmpty);
      // El nombre peligroso produce exactamente dos sentencias (tabla e
      // índice): la comilla doblada lo mantiene dentro de un único
      // identificador citado, sin abrir una sentencia adicional.
      expect(statements.length, 2);
      expect(
        statements.first,
        contains('CREATE TABLE "public"."a""; DROP TABLE secretos;--" ('),
      );
      expect(
        statements.first,
        contains('"id""; DROP TABLE secretos;--" BIGINT'),
      );
      expect(statements.first, contains('GENERATED BY DEFAULT AS IDENTITY'));
      expect(
        statements[1],
        contains(
          'CREATE INDEX "idx""; DROP TABLE secretos;--" ON '
          '"public"."a""; DROP TABLE secretos;--" '
          '("id""; DROP TABLE secretos;--")',
        ),
      );
    });

    test('mysql delimita con comillas invertidas dobladas', () {
      final draft = _draft(name: 'a`b')
        ..columns.add(
          _column('id`x', 'BIGINT', primaryKey: true, nullable: false),
        );
      final statements = buildCreateTableStatements(draft, 'mysql');
      expect(statements.first, contains('CREATE TABLE `public`.`a``b` ('));
      expect(statements.first, contains('`id``x` BIGINT'));
      expect(
        statements.first,
        contains('ENGINE=InnoDB DEFAULT CHARSET=utf8mb4'),
      );
    });
  });

  group('buildCreateTableStatements: columnas, PK, índices y comentarios', () {
    test('postgres genera columnas, PK compuesta, índice único y comentarios '
        'como sentencias separadas sin ; final', () {
      final draft = _draft()
        ..comment = "Tabla de personas con comilla ' incluida"
        ..columns.addAll([
          _column(
            'id',
            'BIGINT',
            primaryKey: true,
            nullable: false,
            autoIncrement: true,
          ),
          _column('codigo', 'INTEGER', primaryKey: true, nullable: false)
            ..comment = "Código único con ' comilla",
          _column('nombre', 'VARCHAR')
            ..length = '80'
            ..nullable = false,
        ])
        ..indexes.add(
          IndexDraft()
            ..name = 'idx_nombre'
            ..unique = true
            ..columns.add('nombre'),
        );
      final statements = buildCreateTableStatements(draft, 'postgres');
      // create table, índice, comentario de tabla, comentario de columna.
      expect(statements.length, 4);
      for (final statement in statements) {
        expect(statement.endsWith(';'), isFalse);
      }
      expect(
        statements[0],
        contains('"id" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL'),
      );
      expect(statements[0], contains('"nombre" VARCHAR(80) NOT NULL'));
      expect(
        statements[0],
        contains('CONSTRAINT "pk_personas" PRIMARY KEY ("id", "codigo")'),
      );
      expect(
        statements[1],
        'CREATE UNIQUE INDEX "idx_nombre" ON "public"."personas" ("nombre")',
      );
      expect(
        statements[2],
        "COMMENT ON TABLE \"public\".\"personas\" IS 'Tabla de personas con comilla '' incluida'",
      );
      expect(
        statements[3],
        "COMMENT ON COLUMN \"public\".\"personas\".\"codigo\" IS 'Código único con '' comilla'",
      );
    });

    test(
      'mysql agrega AUTO_INCREMENT, COMMENT y opciones de motor/charset',
      () {
        final draft = _draft()
          ..comment = 'Tabla'
          ..columns.add(
            _column(
              'id',
              'BIGINT',
              primaryKey: true,
              nullable: false,
              autoIncrement: true,
            )..comment = 'Identificador',
          );
        final statements = buildCreateTableStatements(draft, 'mysql');
        expect(statements.length, 1);
        expect(
          statements.single,
          contains('`id` BIGINT AUTO_INCREMENT NOT NULL'),
        );
        expect(statements.single, contains("COMMENT 'Identificador'"));
        expect(
          statements.single,
          contains('ENGINE=InnoDB DEFAULT CHARSET=utf8mb4'),
        );
        expect(
          statements.single,
          endsWith(") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT 'Tabla'"),
        );
      },
    );

    test('claves foráneas quedan embebidas con ON UPDATE/ON DELETE', () {
      final draft = _draft(name: 'pedidos')
        ..columns.addAll([
          _column('id', 'BIGINT', primaryKey: true, nullable: false),
          _column('cliente_id', 'BIGINT', nullable: false),
        ])
        ..foreignKeys.add(
          ForeignKeyDraft()
            ..name = 'fk_cliente'
            ..column = 'cliente_id'
            ..referenceSchema = 'public'
            ..referenceTable = 'clientes'
            ..referenceColumn = 'id'
            ..onDelete = 'CASCADE'
            ..onUpdate = 'RESTRICT',
        );
      final statements = buildCreateTableStatements(draft, 'postgres');
      expect(
        statements.first,
        contains(
          'CONSTRAINT "fk_cliente" FOREIGN KEY ("cliente_id") REFERENCES '
          '"public"."clientes" ("id") ON DELETE CASCADE ON UPDATE RESTRICT',
        ),
      );
    });

    test('valor predeterminado literal de texto duplica comillas y, en '
        'mysql, también la barra invertida', () {
      final pgColumn = _column('nota', 'TEXT')
        ..defaultMode = 'literal'
        ..defaultLiteralType = 'text'
        ..defaultValue = "O'Brien\\camino";
      final pgDraft = _draft()..columns.add(pgColumn);
      final pgStatement = buildCreateTableStatements(pgDraft, 'postgres').first;
      expect(pgStatement, contains(r"DEFAULT 'O''Brien\camino'"));

      final mysqlColumn = _column('nota', 'VARCHAR')
        ..length = '40'
        ..defaultMode = 'literal'
        ..defaultLiteralType = 'text'
        ..defaultValue = "O'Brien\\camino";
      final mysqlDraft = _draft()..columns.add(mysqlColumn);
      final mysqlStatement = buildCreateTableStatements(
        mysqlDraft,
        'mysql',
      ).first;
      expect(mysqlStatement, contains(r"DEFAULT 'O''Brien\\camino'"));
    });

    test('mysql rodea con paréntesis el literal de TEXT, BLOB y JSON', () {
      final draft = _draft()
        ..columns.addAll([
          _column('nota', 'TEXT')
            ..defaultMode = 'literal'
            ..defaultValue = "sin'nota",
          _column('ficha', 'JSON')
            ..defaultMode = 'literal'
            ..defaultValue = '{}',
          _column('nombre', 'VARCHAR')
            ..length = '20'
            ..defaultMode = 'literal'
            ..defaultValue = 'x',
        ]);
      final mysql = buildCreateTableStatements(draft, 'mysql').first;
      expect(mysql, contains("`nota` TEXT DEFAULT ('sin''nota')"));
      expect(mysql, contains("`ficha` JSON DEFAULT ('{}')"));
      expect(mysql, contains("`nombre` VARCHAR(20) DEFAULT 'x'"));
      final pg = buildCreateTableStatements(
        _draft()
          ..columns.add(
            _column('nota', 'TEXT')
              ..defaultMode = 'literal'
              ..defaultValue = 'x',
          ),
        'postgres',
      ).first;
      expect(pg, contains("\"nota\" TEXT DEFAULT 'x'"));
    });

    test('valor predeterminado numérico y booleano no se citan', () {
      final draft = _draft()
        ..columns.addAll([
          _column('activo', 'BOOLEAN')
            ..defaultMode = 'literal'
            ..defaultLiteralType = 'boolean'
            ..defaultValue = 'true',
          _column('saldo', 'NUMERIC')
            ..length = '10'
            ..scale = '2'
            ..defaultMode = 'literal'
            ..defaultLiteralType = 'number'
            ..defaultValue = '0',
        ]);
      final statement = buildCreateTableStatements(draft, 'postgres').first;
      expect(statement, contains('"activo" BOOLEAN DEFAULT TRUE'));
      expect(statement, contains('"saldo" NUMERIC(10, 2) DEFAULT 0'));
    });

    test('expresión avanzada se inserta tal cual, sin citar', () {
      final draft = _draft()
        ..columns.add(
          _column('creado', 'TIMESTAMP')
            ..defaultMode = 'expression'
            ..defaultValue = 'CURRENT_TIMESTAMP',
        );
      final statement = buildCreateTableStatements(draft, 'postgres').first;
      expect(
        statement,
        contains('"creado" TIMESTAMP DEFAULT CURRENT_TIMESTAMP'),
      );
    });

    test('nunca genera SQL si la validación falla', () {
      final draft = CreateTableDraft(schema: 'public');
      expect(
        () => buildCreateTableStatements(draft, 'postgres'),
        throwsA(isA<DatabaseException>()),
      );
    });
  });

  group('operaciones sobre una tabla existente', () {
    test(
      'añadir columna genera ADD COLUMN y, en postgres, COMMENT ON aparte',
      () {
        final column = _column('activo', 'BOOLEAN')
          ..comment = "Activo ('sí'/'no')";
        final statements = buildAddColumnStatements(
          type: 'postgres',
          schema: 'public',
          table: 'personas',
          column: column,
        );
        expect(statements.length, 2);
        expect(
          statements[0],
          'ALTER TABLE "public"."personas" ADD COLUMN "activo" BOOLEAN',
        );
        expect(statements[1], contains('COMMENT ON COLUMN'));
      },
    );

    test('añadir columna inválida lanza DatabaseException', () {
      expect(
        () => buildAddColumnStatements(
          type: 'postgres',
          schema: 'public',
          table: 'personas',
          column: ColumnDraft(),
        ),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('renombrar y eliminar columna delimitan los nombres', () {
      expect(
        buildRenameColumnStatement(
          type: 'postgres',
          schema: 'public',
          table: 't',
          oldName: 'a"b',
          newName: 'c"d',
        ),
        'ALTER TABLE "public"."t" RENAME COLUMN "a""b" TO "c""d"',
      );
      expect(
        buildDropColumnStatement(
          type: 'mysql',
          schema: '',
          table: 't',
          column: 'a`b',
        ),
        'ALTER TABLE `t` DROP COLUMN `a``b`',
      );
    });

    test(
      'índices: mysql usa DROP INDEX ... ON t; postgres usa esquema.índice',
      () {
        expect(
          buildDropIndexStatement(
            type: 'mysql',
            schema: '',
            table: 't',
            index: 'idx',
          ),
          'DROP INDEX `idx` ON `t`',
        );
        expect(
          buildDropIndexStatement(
            type: 'mysql',
            schema: 'basedatos',
            table: 't',
            index: 'idx',
          ),
          'DROP INDEX `idx` ON `basedatos`.`t`',
        );
        expect(
          buildDropIndexStatement(
            type: 'postgres',
            schema: 'public',
            table: 'ignorado',
            index: 'idx',
          ),
          'DROP INDEX "public"."idx"',
        );
      },
    );

    test(
      'claves foráneas: mysql DROP FOREIGN KEY; postgres DROP CONSTRAINT',
      () {
        expect(
          buildDropForeignKeyStatement(
            type: 'mysql',
            schema: '',
            table: 't',
            foreignKey: 'fk',
          ),
          'ALTER TABLE `t` DROP FOREIGN KEY `fk`',
        );
        expect(
          buildDropForeignKeyStatement(
            type: 'postgres',
            schema: 'public',
            table: 't',
            foreignKey: 'fk',
          ),
          'ALTER TABLE "public"."t" DROP CONSTRAINT "fk"',
        );
      },
    );

    test('renombrar y eliminar tabla', () {
      expect(
        buildRenameTableStatement(
          type: 'postgres',
          schema: 'public',
          table: 'vieja',
          newName: 'nueva',
        ),
        'ALTER TABLE "public"."vieja" RENAME TO "nueva"',
      );
      expect(
        buildDropTableStatement(type: 'mysql', schema: '', table: 't'),
        'DROP TABLE `t`',
      );
    });

    test('tableDisplayName concatena esquema y tabla sin delimitar', () {
      expect(tableDisplayName('public', 'personas'), 'public.personas');
      expect(tableDisplayName('', 'personas'), 'personas');
    });
  });

  test('joinStatementsForConsole une sentencias con ; y salto de línea', () {
    expect(
      joinStatementsForConsole([
        'CREATE TABLE a (id INT)',
        'CREATE INDEX i ON a (id)',
      ]),
      'CREATE TABLE a (id INT);\n\nCREATE INDEX i ON a (id);',
    );
  });

  group('modificar columna', () {
    ExistingColumn pgColumn(Map<String, Object?> extra) =>
        ExistingColumn.fromMetadata({
          'name': 'id',
          'data_type': 'int4',
          'column_type': 'integer',
          'is_nullable': false,
          'is_primary_key': true,
          'column_default': null,
          'extra': 'NO',
          'identity': '',
          'generated': false,
          'comment': null,
          ...extra,
        });

    test(
      'PostgreSQL: hacer autoincremental añade identidad y ajusta la secuencia',
      () {
        final original = pgColumn({});
        final draft = columnChangeDraft(original)..autoIncrement = true;
        expect(
          buildModifyColumnStatements(
            type: 'postgres',
            schema: 'public',
            table: 'notas',
            original: original,
            draft: draft,
          ),
          [
            'ALTER TABLE "public"."notas" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY',
            "SELECT setval(pg_get_serial_sequence('\"public\".\"notas\"', 'id'), "
                'COALESCE((SELECT MAX("id") FROM "public"."notas"), 0) + 1, false)',
          ],
        );
      },
    );

    test('PostgreSQL: quitar identidad o serial usa la sentencia correcta', () {
      final identity = pgColumn({'extra': 'YES', 'identity': 'd'});
      expect(
        buildModifyColumnStatements(
          type: 'postgres',
          schema: 'public',
          table: 't',
          original: identity,
          draft: columnChangeDraft(identity)..autoIncrement = false,
        ),
        ['ALTER TABLE "public"."t" ALTER COLUMN "id" DROP IDENTITY'],
      );
      final serial = pgColumn({
        'extra': 'YES',
        'column_default': "nextval('t_id_seq'::regclass)",
      });
      expect(
        buildModifyColumnStatements(
          type: 'postgres',
          schema: 'public',
          table: 't',
          original: serial,
          draft: columnChangeDraft(serial)..autoIncrement = false,
        ),
        ['ALTER TABLE "public"."t" ALTER COLUMN "id" DROP DEFAULT'],
      );
    });

    test('PostgreSQL: tipo, NULL, predeterminado y comentario en orden', () {
      final original = ExistingColumn.fromMetadata({
        'name': 'nota',
        'column_type': 'text',
        'is_nullable': true,
        'is_primary_key': false,
        'column_default': "'x'::text",
        'comment': 'vieja',
      });
      final draft = columnChangeDraft(original)
        ..dataType = 'VARCHAR'
        ..length = '40'
        ..nullable = false
        ..defaultMode = 'literal'
        ..defaultValue = "it's"
        ..comment = '';
      expect(
        buildModifyColumnStatements(
          type: 'postgres',
          schema: 'ventas',
          table: 'clientes',
          original: original,
          draft: draft,
        ),
        [
          'ALTER TABLE "ventas"."clientes" ALTER COLUMN "nota" DROP DEFAULT',
          'ALTER TABLE "ventas"."clientes" ALTER COLUMN "nota" TYPE VARCHAR(40) USING "nota"::VARCHAR(40)',
          'ALTER TABLE "ventas"."clientes" ALTER COLUMN "nota" SET NOT NULL',
          "ALTER TABLE \"ventas\".\"clientes\" ALTER COLUMN \"nota\" SET DEFAULT 'it''s'",
          'COMMENT ON COLUMN "ventas"."clientes"."nota" IS NULL',
        ],
      );
    });

    test(
      'MySQL: MODIFY conserva tipo exacto, colación, predeterminado, ON UPDATE e invisible',
      () {
        final original = ExistingColumn.fromMetadata({
          'name': 'd',
          'column_type': 'datetime(3)',
          'is_nullable': true,
          'is_primary_key': false,
          'default_sql': 'CURRENT_TIMESTAMP(3)',
          'on_update': 'CURRENT_TIMESTAMP(3)',
          'invisible': true,
          'comment': 'momento',
        });
        final draft = columnChangeDraft(original)..nullable = false;
        expect(
          buildModifyColumnStatements(
            type: 'mysql',
            schema: '',
            table: 'sonda',
            original: original,
            draft: draft,
          ),
          [
            "ALTER TABLE `sonda` MODIFY COLUMN `d` datetime(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) "
                "ON UPDATE CURRENT_TIMESTAMP(3) INVISIBLE COMMENT 'momento'",
          ],
        );
        final text = ExistingColumn.fromMetadata({
          'name': 't',
          'column_type': 'varchar(20)',
          'is_nullable': false,
          'default_sql': "'a''b'",
          'collation': 'utf8mb4_bin',
        });
        expect(
          buildModifyColumnStatements(
            type: 'mysql',
            schema: '',
            table: 'sonda',
            original: text,
            draft: columnChangeDraft(text)..nullable = true,
          ),
          [
            "ALTER TABLE `sonda` MODIFY COLUMN `t` varchar(20) COLLATE utf8mb4_bin NULL DEFAULT 'a''b'",
          ],
        );
      },
    );

    test('MySQL: autoincremento y literal en TEXT entre paréntesis', () {
      final id = ExistingColumn.fromMetadata({
        'name': 'id',
        'column_type': 'int',
        'is_nullable': false,
        'is_primary_key': true,
        'extra': 'NO',
      });
      expect(
        buildModifyColumnStatements(
          type: 'mysql',
          schema: '',
          table: 'notas',
          original: id,
          draft: columnChangeDraft(id)..autoIncrement = true,
        ),
        ['ALTER TABLE `notas` MODIFY COLUMN `id` int NOT NULL AUTO_INCREMENT'],
      );
      final nota = ExistingColumn.fromMetadata({
        'name': 'nota',
        'column_type': 'text',
        'is_nullable': true,
        'default_sql': null,
      });
      expect(
        buildModifyColumnStatements(
          type: 'mysql',
          schema: '',
          table: 't',
          original: nota,
          draft: columnChangeDraft(nota)
            ..defaultMode = 'literal'
            ..defaultValue = 'hola',
        ),
        ["ALTER TABLE `t` MODIFY COLUMN `nota` text NULL DEFAULT ('hola')"],
      );
    });

    test(
      'validación: sin cambios, NULL en clave, autoincremento no entero o con predeterminado',
      () {
        final id = pgColumn({});
        expect(validateColumnChange(id, columnChangeDraft(id), 'postgres'), [
          'No hay cambios.',
        ]);
        expect(
          validateColumnChange(
            id,
            columnChangeDraft(id)..nullable = true,
            'postgres',
          ),
          contains('La columna «id»: la clave primaria no admite NULL.'),
        );
        final text = ExistingColumn.fromMetadata({
          'name': 'c',
          'column_type': 'text',
          'is_nullable': false,
          'column_default': "'x'::text",
        });
        final errors = validateColumnChange(
          text,
          columnChangeDraft(text)..autoIncrement = true,
          'postgres',
        );
        expect(
          errors.any((e) => e.contains('solo una columna entera')),
          isTrue,
        );
        expect(
          errors.any((e) => e.contains('no admite valor predeterminado')),
          isTrue,
        );
        expect(
          validateColumnChange(
            id,
            columnChangeDraft(id)..length = '10',
            'postgres',
          ),
          contains(
            'La columna «id»: elige un tipo para cambiar la longitud o la escala.',
          ),
        );
      },
    );

    test('columnas generadas o sin detalle del puente no se modifican', () {
      expect(
        canModifyColumn({'column_type': 'int', 'generated': true}, 'mysql'),
        isFalse,
      );
      expect(canModifyColumn({'data_type': 'int4'}, 'postgres'), isFalse);
      expect(canModifyColumn({'column_type': 'integer'}, 'postgres'), isTrue);
      expect(canModifyColumn({'column_type': 'int'}, 'sqlserver'), isFalse);
    });
  });

  group('claves foráneas compuestas', () {
    test('genera la lista de pares y valida repetidos o incompletos', () {
      final fk = ForeignKeyDraft()
        ..name = 'fk_linea'
        ..column = 'pedido_id'
        ..referenceTable = 'lineas'
        ..referenceColumn = 'pedido_id';
      fk
        ..addPair()
        ..columns[1] = 'linea'
        ..referenceColumns[1] = 'linea';
      expect(
        buildAddForeignKeyStatement(
          type: 'postgres',
          schema: 'ventas',
          table: 'envios',
          foreignKey: fk..referenceSchema = 'ventas',
        ),
        'ALTER TABLE "ventas"."envios" ADD CONSTRAINT "fk_linea" FOREIGN KEY ("pedido_id", "linea") '
        'REFERENCES "ventas"."lineas" ("pedido_id", "linea")',
      );
      fk.columns[1] = 'pedido_id';
      expect(
        validateForeignKeyDraft(fk, label: 'La clave'),
        contains('La clave: una columna no puede repetirse en la clave.'),
      );
      fk
        ..addPair()
        ..removePair(1);
      expect(fk.columns, ['pedido_id', '']);
      expect(
        () => buildAddForeignKeyStatement(
          type: 'mysql',
          schema: '',
          table: 't',
          foreignKey: fk,
        ),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('CREATE TABLE embebe la clave compuesta y valida sus columnas', () {
      final draft = _draft(name: 'envios')
        ..columns.addAll([
          _column('pedido_id', 'INTEGER', nullable: false),
          _column('linea', 'INTEGER', nullable: false),
        ]);
      final fk = ForeignKeyDraft()
        ..name = 'fk_envio_linea'
        ..column = 'pedido_id'
        ..referenceSchema = 'public'
        ..referenceTable = 'lineas'
        ..referenceColumn = 'pedido_id'
        ..addPair();
      fk
        ..columns[1] = 'linea'
        ..referenceColumns[1] = 'linea';
      draft.foreignKeys.add(fk);
      expect(
        buildCreateTableStatements(draft, 'postgres').single,
        contains(
          'CONSTRAINT "fk_envio_linea" FOREIGN KEY ("pedido_id", "linea") '
          'REFERENCES "public"."lineas" ("pedido_id", "linea")',
        ),
      );
      fk.columns[1] = 'fantasma';
      expect(
        validateCreateTableDraft(draft, 'postgres'),
        contains(
          'La clave foránea «fk_envio_linea»: la columna «fantasma» no existe en la tabla.',
        ),
      );
    });

    test('agrupa filas de metadatos por nombre y orden de columna', () {
      final keys = groupForeignKeys([
        {
          'name': 'fk_b',
          'column': 'x',
          'ref_table': 'u',
          'ref_column': 'id',
          'seq': 1,
          'on_delete': 'NO ACTION',
          'on_update': 'NO ACTION',
        },
        {
          'name': 'fk_a',
          'column': 'linea',
          'ref_schema': 'ventas',
          'ref_table': 'lineas',
          'ref_column': 'linea',
          'seq': 2,
          'on_delete': 'CASCADE',
          'on_update': 'NO ACTION',
        },
        {
          'name': 'fk_a',
          'column': 'pedido',
          'ref_schema': 'ventas',
          'ref_table': 'lineas',
          'ref_column': 'pedido_id',
          'seq': 1,
          'on_delete': 'CASCADE',
          'on_update': 'NO ACTION',
        },
      ]);
      expect(keys.map((key) => key.name), ['fk_b', 'fk_a']);
      expect(keys[1].columns, ['pedido', 'linea']);
      expect(
        keys[1].summary,
        'pedido, linea → ventas.lineas (pedido_id, linea) · ON DELETE CASCADE',
      );
      expect(keys[0].summary, 'x → u (id)');
    });
  });
}
