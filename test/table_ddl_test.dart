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
}
