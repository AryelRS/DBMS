// Pruebas de manipulación de datos en un dispositivo Android real.
//
// Usa bases desechables creadas por `scripts/pruebas_datos.py iniciar`
// (PostgreSQL 16 y MariaDB 11.4 en Docker, expuestas al teléfono con
// `adb reverse`). `scripts/pruebas_datos.py ejecutar -d <id>` entrega la
// configuración por `run-as` y esta prueba la borra al leerla. Las
// credenciales son aleatorias, efímeras y no se guardan en el repositorio.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbms/app.dart';
import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/features/browse/relational/table_sql.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _configPath = '/data/user/0/dev.aryel.dbms/files/prueba_datos.json';
final Json _config = _loadConfig();

Json _loadConfig() {
  final file = File(_configPath);
  if (!file.existsSync()) return {};
  try {
    return jsonMap(jsonDecode(file.readAsStringSync()));
  } finally {
    file.deleteSync();
  }
}

// ignore: avoid_print
void _log(String line) => print('DBMS-DATOS $line');

/// PostgreSQL y MySQL son obligatorios; MariaDB solo si se inició.
const _engines = {'pg': 'postgres', 'mysql': 'mysql', 'maria': 'mysql'};

Json _connection(
  String motor, {
  bool readOnly = false,
  bool production = false,
  String? name,
}) {
  final target = jsonMap(_config[motor]);
  return {
    'name': name ?? 'Datos $motor',
    'dbType': _engines[motor],
    'host': target['host'],
    'port': target['puerto'],
    'database': target['base'],
    'username': target['usuario'],
    'password': target['contrasena'],
    'ssl': false,
    'sslMode': 'disable',
    'connectionMode': 'direct',
    'connectTimeoutSecs': 15,
    'readOnly': readOnly,
    'isProduction': production,
  };
}

Future<String> _save(DatabaseGateway gateway, Json connection) async =>
    jsonMap(
          await gateway.call('saveConnection', {'connection': connection}),
        )['id']
        as String;

String _id() => DateTime.now().microsecondsSinceEpoch.toString();

/// Nombre calificado del objeto de prueba en cada motor.
String _table(String motor, String name) =>
    motor == 'pg' ? 'ventas."$name"' : '`$name`';

Future<Json> _query(
  DatabaseGateway gateway,
  String id,
  String sql, {
  String schema = '',
  List<Object?>? parameters,
}) async => jsonMap(
  await gateway.call('query', {
    'connectionId': id,
    'database': 'dbms_datos',
    'schema': schema,
    'sql': sql,
    'parameters': ?parameters,
    'readOnly': true,
    'offset': 0,
    'pageSize': 100,
    'executionId': _id(),
  }),
);

Future<Json> _script(
  DatabaseGateway gateway,
  String id,
  List<String> statements, {
  bool readOnly = false,
  bool transaction = false,
  bool stopOnError = true,
  String production = '',
  String? executionId,
}) async => jsonMap(
  await gateway.call('script', {
    'connectionId': id,
    'database': 'dbms_datos',
    'schema': '',
    'statements': statements,
    'executionId': executionId ?? _id(),
    'readOnly': readOnly,
    'confirmedWrite': !readOnly,
    'productionConfirmation': production,
    'stopOnError': stopOnError,
    'transaction': transaction,
    'pageSize': 50,
  }),
);

int _count(Json result) => int.parse('${(result['rows'] as List)[0][0]}');

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 60),
  );
}

/// `pumpAndSettle` no espera respuestas del canal nativo; se sondea el árbol.
Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  if (finder.evaluate().isEmpty) {
    final texts = find
        .byType(Text)
        .evaluate()
        .map((element) => (element.widget as Text).data)
        .whereType<String>();
    _log('ESPERA AGOTADA | textos visibles: ${texts.join(' | ')}');
  }
  expect(finder, findsWidgets);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _reveal(tester, finder);
  // ensureVisible también desplaza el TabBarView en horizontal: solo se usa
  // si el objetivo está fuera de la pantalla.
  final view =
      Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
  if (!view.contains(tester.getCenter(finder.first))) {
    await tester.ensureVisible(finder.first);
  }
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(finder.first);
  await tester.pump(const Duration(milliseconds: 300));
}

/// Cierra el teclado y desplaza la lista hasta construir [finder].
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));
  // Las listas perezosas no construyen lo que queda lejos de la vista.
  final vertical = find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  );
  if (finder.evaluate().isEmpty && vertical.evaluate().isNotEmpty) {
    try {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: vertical.first,
        maxScrolls: 40,
      );
    } on StateError {
      // Se sigue esperando: puede aparecer tras una respuesta nativa.
    }
  }
  await _waitFor(tester, finder);
}

const _exportDir = '/data/user/0/dev.aryel.dbms/cache/exports';

/// Contenido descomprimido de una entrada de un ZIP (XLSX), sin dependencias.
String _zipEntry(List<int> zip, String name) {
  final data = ByteData.sublistView(Uint8List.fromList(zip));
  var offset = 0;
  while (offset + 30 <= zip.length &&
      data.getUint32(offset, Endian.little) == 0x04034b50) {
    final flags = data.getUint16(offset + 6, Endian.little);
    final method = data.getUint16(offset + 8, Endian.little);
    var compressed = data.getUint32(offset + 18, Endian.little);
    final nameLength = data.getUint16(offset + 26, Endian.little);
    final extraLength = data.getUint16(offset + 28, Endian.little);
    final entryName = utf8.decode(
      zip.sublist(offset + 30, offset + 30 + nameLength),
    );
    final start = offset + 30 + nameLength + extraLength;
    if (flags & 0x08 != 0) {
      // Escritura en streaming: el tamaño va en el descriptor posterior.
      var end = start;
      while (data.getUint32(end, Endian.little) != 0x08074b50) {
        end++;
      }
      compressed = end - start;
    }
    final bytes = zip.sublist(start, start + compressed);
    if (entryName == name) {
      return utf8.decode(
        method == 8 ? ZLibDecoder(raw: true).convert(bytes) : bytes,
      );
    }
    offset = start + compressed + (flags & 0x08 != 0 ? 16 : 0);
  }
  throw StateError('Sin entrada $name en el ZIP');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final motor in _engines.keys) {
    testWidgets(
      '$motor: SQL de tabla con filtros, orden y páginas reales',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        final type = _engines[motor]!;
        final schema = motor == 'pg' ? 'ventas' : '';
        try {
          final columns = jsonList(
            await gateway.call('metadata', {
              'connectionId': id,
              'kind': 'columns',
              'database': 'dbms_datos',
              'schema': schema,
              'table': 'clientes',
              'filter': '',
              'limit': 100,
              'offset': 0,
            }),
          );
          Future<List<dynamic>> rows(
            List<ColumnFilter> filters, {
            String? sort,
            String direction = 'none',
            int offset = 0,
            int limit = 31,
          }) async {
            final query = buildTableQuery(
              type: type,
              schema: schema,
              table: 'clientes',
              columns: columns,
              filters: filters,
              sortColumn: sort,
              sortDirection: direction,
              offset: offset,
              limit: limit,
            );
            final result = await _query(
              gateway,
              id,
              query.sql,
              schema: schema,
              parameters: query.parameters,
            );
            return result['rows'] as List;
          }

          int idOf(dynamic row) => int.parse("${(row as List)[0]}");
          // `%` y `_` literales: solo «100%_seguro».
          final like = await rows([
            const ColumnFilter(
              column: 'nota',
              operator: 'contains',
              value: '%_',
            ),
          ]);
          expect(like.map(idOf), [7]);
          final numeric = await rows([
            const ColumnFilter(column: 'saldo', operator: 'gt', value: '600'),
          ]);
          expect(numeric.map(idOf), [58, 59, 60]);
          final date = await rows([
            const ColumnFilter(
              column: 'alta',
              operator: 'eq',
              value: '2026-01-11',
            ),
          ]);
          expect(date.map(idOf), [10]);
          final dateLike = await rows([
            const ColumnFilter(
              column: 'alta',
              operator: 'starts',
              value: '2026-03',
            ),
          ]);
          expect(dateLike.map(idOf), [59, 60]);
          final inactive = await rows([
            const ColumnFilter(
              column: 'activo',
              operator: 'eq',
              value: 'false',
            ),
            const ColumnFilter(column: 'nota', operator: 'isNull'),
          ]);
          expect(inactive.map(idOf), [15, 30, 45, 60]);
          final sorted = await rows(
            const [],
            sort: 'saldo',
            direction: 'desc',
            offset: 5,
            limit: 3,
          );
          expect(sorted.map(idOf), [55, 54, 53]);
          final named = buildTableQuery(
            type: type,
            schema: schema,
            table: 'Productos Especiales',
            columns: [
              {'name': 'Código', 'is_primary_key': true, 'data_type': 'text'},
            ],
            filters: [
              ColumnFilter(
                column: 'Código',
                operator: 'eq',
                value: motor == 'pg' ? 'A"1' : 'A`1',
              ),
            ],
            offset: 0,
          );
          final special = await _query(
            gateway,
            id,
            named.sql,
            parameters: named.parameters,
          );
          expect((special['rows'] as List).length, 1);
          if (motor == 'pg') {
            final uuid = await rows([
              const ColumnFilter(
                column: 'codigo',
                operator: 'ends',
                value: '0042',
              ),
            ]);
            expect(uuid.map(idOf), [42]);
            final json = await rows([
              const ColumnFilter(
                column: 'ficha',
                operator: 'eq',
                value: '{"n": 3}',
              ),
            ]);
            expect(json.map(idOf), [3]);
          }
        } finally {
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  for (final motor in _engines.keys) {
    testWidgets(
      '$motor: exportación completa en CSV, JSON y XLSX',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        final table = _table(motor, 'exportar_prueba');
        const files = MethodChannel('dev.aryel.dbms/files');
        Future<Json> export(String format, {String? sql, int? maxRows}) async =>
            jsonMap(
              await gateway.call('exportQuery', {
                'connectionId': id,
                'database': 'dbms_datos',
                'schema': '',
                'sql': sql ?? 'SELECT * FROM $table ORDER BY id',
                'format': format,
                'executionId': _id(),
                'maxRows': maxRows ?? 1000000,
              }),
            );
        const digits =
            '(SELECT 0 n UNION SELECT 1 UNION SELECT 2 UNION SELECT 3 UNION SELECT 4 '
            'UNION SELECT 5 UNION SELECT 6 UNION SELECT 7 UNION SELECT 8 UNION SELECT 9)';
        try {
          // 2.500 filas generadas: más que el tamaño de lote del cursor (1.000).
          final generate = motor == 'pg'
              ? 'INSERT INTO $table (id, texto, importe) '
                    "SELECT n, 'fila ' || n, n * 1.5 FROM generate_series(4, 2503) AS n"
              : 'INSERT INTO $table (id, texto, importe) '
                    "SELECT a.n * 1000 + b.n * 100 + c.n * 10 + d.n + 4, 'fila', 1.5 "
                    'FROM $digits a, $digits b, $digits c, $digits d '
                    'WHERE a.n * 1000 + b.n * 100 + c.n * 10 + d.n < 2500';
          final created = await _script(gateway, id, [
            'DROP TABLE IF EXISTS $table',
            'CREATE TABLE $table (id int PRIMARY KEY, texto varchar(200), importe decimal(30,3))',
            "INSERT INTO $table VALUES (1, '=SUMA(A1)', 12345678901234567890.125), "
                "(2, 'con \"comillas\", coma y ñ', NULL), (3, NULL, -7.5)",
            generate,
          ]);
          expect(created['failedIndex'], -1, reason: jsonEncode(created));

          final csv = await export('csv');
          _log('EXPORTACIÓN csv | $motor | ${jsonEncode(csv)}');
          expect(csv['rows'], 2503);
          expect(csv['truncated'], isFalse);
          final csvFile = File('$_exportDir/${csv['exportId']}');
          final csvBytes = csvFile.readAsBytesSync();
          expect(csvBytes.take(3), [0xEF, 0xBB, 0xBF]);
          final lines = utf8.decode(csvBytes.sublist(3)).split('\r\n');
          expect(lines.first, '"id","texto","importe"');
          expect(lines[1], '"1","\'=SUMA(A1)","12345678901234567890.125"');
          // NULL es un campo vacío sin comillas; `""` sería texto vacío.
          expect(lines[2], '"2","con ""comillas"", coma y ñ",');
          expect(lines.where((line) => line.isNotEmpty).length, 2504);

          final json = await export('json');
          final decoded = jsonMap(
            jsonDecode(
              File('$_exportDir/${json['exportId']}').readAsStringSync(),
            ),
          );
          expect(decoded['columns'], ['id', 'texto', 'importe']);
          expect((decoded['rows'] as List).length, 2503);
          expect((decoded['rows'] as List)[1], [
            2,
            'con "comillas", coma y ñ',
            null,
          ]);

          final xlsx = await export('xlsx');
          final zip = File('$_exportDir/${xlsx['exportId']}').readAsBytesSync();
          final sheet = _zipEntry(zip, 'xl/worksheets/sheet1.xml');
          expect(RegExp('<row[ >]').allMatches(sheet).length, 2504);
          expect(sheet, contains('=SUMA(A1)'));
          _log('EXPORTACIÓN xlsx | $motor | ${zip.length} bytes');

          final limited = await export('csv', maxRows: 10);
          expect(limited['rows'], 10);
          expect(limited['truncated'], isTrue);

          await files.invokeMethod<void>('discardExport', {
            'exportId': csv['exportId'],
          });
          expect(csvFile.existsSync(), isFalse);

          try {
            await export('csv', sql: 'DELETE FROM $table');
            fail('Debía rechazar SQL de escritura');
          } on DatabaseException catch (error) {
            _log('RECHAZO exportación | $motor | ${error.message}');
          }
        } finally {
          await _script(gateway, id, ['DROP TABLE IF EXISTS $table']);
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }

  testWidgets(
    'UI pg: explorar, editar una celda, confirmar y ejecutar un script',
    (tester) async {
      if (_config['pg'] == null) {
        return markTestSkipped('Sin bases de prueba');
      }
      final gateway = NativeDatabaseGateway();
      final id = await _save(gateway, _connection('pg', name: 'Datos UI pg'));
      Future<String?> nota(int cliente) async {
        final result = await _query(
          gateway,
          id,
          'SELECT nota FROM ventas.clientes WHERE id = ?',
          parameters: [cliente],
        );
        return (result['rows'] as List)[0][0] as String?;
      }

      try {
        await _script(gateway, id, [
          "UPDATE ventas.clientes SET nota = 'nota 1' WHERE id = 1",
          "UPDATE ventas.clientes SET nota = 'nota 2' WHERE id = 2",
        ]);
        await tester.pumpWidget(DbmsApp(gateway: gateway));
        await _settle(tester);
        final card = find.ancestor(
          of: find.text('Datos UI pg'),
          matching: find.byType(Card),
        );
        await _tap(
          tester,
          find.descendant(of: card, matching: find.text('Explorar')),
        );
        await _settle(tester);
        await _tap(tester, find.widgetWithText(FilledButton, 'Cargar datos'));
        await _tap(tester, find.widgetWithText(ListTile, 'dbms_datos'));
        await _tap(tester, find.widgetWithText(ListTile, 'ventas'));
        await _tap(tester, find.widgetWithText(ListTile, 'clientes'));
        await _waitFor(tester, find.text('nota 1'));
        _log('UI | tabla clientes abierta');

        await _tap(tester, find.text('nota 1'));
        await _tap(tester, find.text('Editar valor'));
        await tester.enterText(
          find.widgetWithText(TextField, 'Valor de nota'),
          'editada en el teléfono',
        );
        await _tap(tester, find.text('Guardar'));
        await _settle(tester);
        await _tap(tester, find.text('Revisar y confirmar'));
        await _waitFor(
          tester,
          find.textContaining('UPDATE "ventas"."clientes"'),
        );
        await _tap(tester, find.text('Continuar'));
        await _tap(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        await _waitFor(tester, find.textContaining('Transacción confirmada'));
        expect(await nota(1), 'editada en el teléfono');
        _log('UI | celda editada y confirmada');

        await _tap(tester, find.byTooltip('Más acciones'));
        await _tap(tester, find.text('Abrir en consola'));
        await _settle(tester);
        final editor = find.widgetWithText(TextField, 'Consulta SQL');
        await _waitFor(tester, editor);
        expect(
          tester.widget<TextField>(editor).controller!.text,
          'SELECT * FROM "ventas"."clientes" LIMIT 100;',
        );
        await tester.enterText(
          editor,
          "UPDATE ventas.clientes SET nota = 'desde script; con punto y coma' WHERE id = 2;\n"
          'SELECT nota FROM ventas.clientes WHERE id = 2;',
        );
        await _settle(tester);
        await _tap(tester, find.text('Permitir escritura'));
        await _tap(
          tester,
          find.widgetWithText(OutlinedButton, 'Ejecutar script'),
        );
        await _tap(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        await _waitFor(tester, find.textContaining('2 sentencias ejecutadas'));
        await _reveal(tester, find.text('desde script; con punto y coma'));
        expect(await nota(2), 'desde script; con punto y coma');
        _log('UI | script de dos sentencias ejecutado desde la consola');
      } finally {
        await _script(gateway, id, [
          "UPDATE ventas.clientes SET nota = 'nota 1' WHERE id = 1",
          "UPDATE ventas.clientes SET nota = 'nota 2' WHERE id = 2",
        ]);
        await gateway.call('deleteConnection', {'id': id});
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  for (final motor in _engines.keys) {
    testWidgets(
      '$motor: metadatos de tablas, vistas, índices y claves',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        try {
          final schema = motor == 'pg' ? 'ventas' : '';
          Future<List<Json>> meta(String kind, [String table = '']) async =>
              jsonList(
                await gateway.call('metadata', {
                  'connectionId': id,
                  'kind': kind,
                  'database': 'dbms_datos',
                  'schema': schema,
                  'table': table,
                  'filter': '',
                  'limit': 100,
                  'offset': 0,
                }),
              );
          final tables = {
            for (final table in await meta('tables'))
              table['name']: table['table_type'],
          };
          _log('TABLAS | $motor | $tables');
          expect(tables['clientes'], 'TABLE');
          expect(tables['clientes_activos'], 'VIEW');
          expect(tables.containsKey('Productos Especiales'), isTrue);
          final columns = await meta('columns', 'clientes');
          final idColumn = columns.firstWhere((c) => c['name'] == 'id');
          _log('COLUMNA id | $motor | $idColumn');
          expect(idColumn['is_primary_key'], isTrue);
          expect(idColumn['extra'], 'YES');
          final indexes = await meta('indexes', 'pedidos');
          _log('ÍNDICES pedidos | $motor | $indexes');
          expect(
            indexes.any((i) => (i['columns'] as List).contains('cliente_id')),
            isTrue,
          );
          final keys = await meta('foreign-keys', 'pedidos');
          _log('FK pedidos | $motor | $keys');
          expect(keys.single['ref_table'], 'clientes');
          expect(keys.single['column'], 'cliente_id');
          final composite = await meta('columns', 'lineas');
          expect(composite.where((c) => c['is_primary_key'] == true).length, 2);
        } finally {
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    testWidgets(
      '$motor: filtros parametrizados y esquema de la sesión',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        try {
          final clientes = _table(motor, 'clientes');
          final nota = motor == 'pg' ? 'CAST("nota" AS TEXT)' : '`nota`';
          // `%` y `_` del valor se escapan: solo «100%_seguro» coincide.
          final like = await _query(
            gateway,
            id,
            'SELECT ${motor == 'pg' ? '"id"' : '`id`'} FROM $clientes '
            "WHERE $nota LIKE ? ESCAPE '!'",
            parameters: ['100!%!_%'],
          );
          expect(like['rows'], [
            [7],
          ]);
          final numeric = await _query(
            gateway,
            id,
            'SELECT COUNT(*) FROM $clientes WHERE '
            '${motor == 'pg' ? '"saldo"' : '`saldo`'} > ?',
            parameters: [600],
          );
          expect(_count(numeric), 3);
          final nulls = await _query(
            gateway,
            id,
            'SELECT COUNT(*) FROM $clientes WHERE '
            '${motor == 'pg' ? '"nota"' : '`nota`'} IS NULL',
          );
          expect(_count(nulls), 12);
          final special = await _query(
            gateway,
            id,
            'SELECT * FROM ${_table(motor, 'Productos Especiales')} '
            'WHERE ${motor == 'pg' ? '"Código"' : '`Código`'} = ?',
            parameters: [motor == 'pg' ? 'A"1' : 'A`1'],
          );
          expect((special['rows'] as List).length, 1);
          if (motor == 'pg') {
            // Esquema aplicado con search_path y restaurado al volver al pool.
            final inSchema = await _query(
              gateway,
              id,
              'SELECT COUNT(*) FROM clientes',
              schema: 'ventas',
            );
            expect(_count(inSchema), 60);
            for (var i = 0; i < 3; i++) {
              final current = await _query(
                gateway,
                id,
                'SELECT current_schema()',
              );
              expect((current['rows'] as List)[0][0], 'public');
            }
          }
        } finally {
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    testWidgets(
      '$motor: scripts con transacción, errores y protecciones',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        final readOnlyId = await _save(
          gateway,
          _connection(motor, readOnly: true, name: 'Datos $motor lectura'),
        );
        final productionId = await _save(
          gateway,
          _connection(motor, production: true, name: 'Datos $motor producción'),
        );
        final table = _table(motor, 'script_prueba');
        try {
          final created = await _script(gateway, id, [
            'DROP TABLE IF EXISTS $table',
            'CREATE TABLE $table (id int PRIMARY KEY, texto varchar(40))',
            "INSERT INTO $table VALUES (1, 'uno'), (2, 'dos;punto')",
            'SELECT * FROM $table ORDER BY id',
          ]);
          _log('SCRIPT creación | $motor | ${jsonEncode(created)}');
          expect(created['failedIndex'], -1);
          final results = jsonList(created['results']);
          expect(results, hasLength(4));
          expect(results[2]['affected_rows'], 2);
          expect(results[3]['rows'], [
            [1, 'uno'],
            [2, 'dos;punto'],
          ]);

          // Transacción: el error revierte también la inserción anterior.
          final failed = await _script(gateway, id, [
            "INSERT INTO $table VALUES (3, 'tres')",
            "INSERT INTO $table VALUES (1, 'duplicado')",
            "INSERT INTO $table VALUES (4, 'cuatro')",
          ], transaction: true);
          _log('SCRIPT transacción fallida | $motor | ${jsonEncode(failed)}');
          expect(failed['failedIndex'], 1);
          expect(failed['rolledBack'], isTrue);
          expect(failed['committed'], isFalse);
          expect(jsonList(failed['results']), hasLength(2));
          expect(
            _count(await _query(gateway, id, 'SELECT COUNT(*) FROM $table')),
            2,
          );

          // Sin transacción ni parada: continúa tras el error.
          final continued = await _script(gateway, id, [
            "INSERT INTO $table VALUES (1, 'duplicado')",
            "INSERT INTO $table VALUES (5, 'cinco')",
          ], stopOnError: false);
          expect(continued['failedIndex'], 0);
          expect(jsonList(continued['results']), hasLength(2));
          expect(
            _count(await _query(gateway, id, 'SELECT COUNT(*) FROM $table')),
            3,
          );

          final committed = await _script(gateway, id, [
            "UPDATE $table SET texto = 'cinco!' WHERE id = 5",
            'DELETE FROM $table WHERE id = 2',
          ], transaction: true);
          expect(committed['committed'], isTrue);
          expect(
            _count(await _query(gateway, id, 'SELECT COUNT(*) FROM $table')),
            2,
          );

          final reads = await _script(gateway, id, [
            'SELECT COUNT(*) FROM $table',
            'SELECT texto FROM $table WHERE id = 5',
          ], readOnly: true);
          expect(jsonList(reads['results'])[1]['rows'], [
            ['cinco!'],
          ]);

          Future<String> rejected(Future<Object?> call) async {
            try {
              await call;
            } on DatabaseException catch (error) {
              return error.message;
            }
            fail('Se esperaba un rechazo del motor');
          }

          final readOnlyWrite = await rejected(
            _script(gateway, id, [
              'SELECT 1',
              'DELETE FROM $table',
            ], readOnly: true),
          );
          _log('RECHAZO lectura | $motor | $readOnlyWrite');
          final connectionReadOnly = await rejected(
            _script(gateway, readOnlyId, ['DELETE FROM $table']),
          );
          _log('RECHAZO conexión lectura | $motor | $connectionReadOnly');
          final productionMissing = await rejected(
            _script(gateway, productionId, [
              'DELETE FROM $table WHERE id = 99',
            ]),
          );
          _log('RECHAZO producción | $motor | $productionMissing');
          expect(
            _count(await _query(gateway, id, 'SELECT COUNT(*) FROM $table')),
            2,
          );
          final production = await _script(gateway, productionId, [
            'DELETE FROM $table WHERE id = 99',
          ], production: 'Datos $motor producción');
          expect(production['failedIndex'], -1);

          // Cancelación de una sentencia larga.
          final executionId = _id();
          final watch = Stopwatch()..start();
          final pending = _script(
            gateway,
            id,
            [
              motor == 'pg' ? 'SELECT pg_sleep(20)' : 'SELECT SLEEP(20)',
              'SELECT 1',
            ],
            readOnly: true,
            executionId: executionId,
          );
          await Future<void>.delayed(const Duration(seconds: 2));
          final cancel = jsonMap(
            await gateway.call('cancel', {'executionId': executionId}),
          );
          final cancelled = await pending;
          watch.stop();
          _log(
            'CANCELACIÓN | $motor | ${watch.elapsedMilliseconds} ms | '
            '${jsonEncode(cancel)} | ${jsonEncode(cancelled)}',
          );
          expect(cancel['cancelled'], isTrue);
          expect(cancelled['cancelled'], isTrue);
          expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
        } finally {
          try {
            await _script(gateway, id, ['DROP TABLE IF EXISTS $table']);
          } finally {
            for (final connection in [id, readOnlyId, productionId]) {
              await gateway.call('deleteConnection', {'id': connection});
            }
          }
        }
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );

    testWidgets(
      '$motor: transacción de filas con clave simple y compuesta',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        final schema = motor == 'pg' ? 'ventas' : '';
        Future<Json> commit(String table, List<Json> changes) async => jsonMap(
          await gateway.call('tableTransaction', {
            'connectionId': id,
            'database': 'dbms_datos',
            'schema': schema,
            'table': table,
            'changes': changes,
            'confirmedWrite': true,
            'productionConfirmation': '',
          }),
        );
        final clientes = _table(motor, 'clientes');
        final key = motor == 'pg' ? '"email"' : '`email`';
        try {
          final inserted = await commit('clientes', [
            {
              'kind': 'insert',
              'values': {
                'nombre': 'Fila móvil',
                'email': 'movil@ejemplo.test',
                'saldo': '12.50',
                'nota': null,
              },
            },
          ]);
          expect(inserted['committed'], isTrue);
          final row = await _query(
            gateway,
            id,
            'SELECT id, saldo, nota, activo FROM $clientes WHERE $key = ?',
            parameters: ['movil@ejemplo.test'],
          );
          _log('INSERTADA | $motor | ${row['rows']}');
          final newId = (row['rows'] as List)[0][0];
          expect((row['rows'] as List)[0][2], isNull);

          final updated = await commit('clientes', [
            {
              'kind': 'update',
              'values': {'nota': 'editada', 'activo': 'false', 'saldo': '0'},
              'primaryKey': {'id': '$newId'},
            },
          ]);
          expect(updated['affectedRows'], 1);
          final after = await _query(
            gateway,
            id,
            'SELECT nota, activo FROM $clientes WHERE id = ?',
            parameters: [newId],
          );
          _log('ACTUALIZADA | $motor | ${after['rows']}');
          expect((after['rows'] as List)[0][0], 'editada');

          // Un cambio que no localiza fila revierte el conjunto completo.
          try {
            await commit('clientes', [
              {
                'kind': 'update',
                'values': {'nota': 'no debe quedar'},
                'primaryKey': {'id': '$newId'},
              },
              {
                'kind': 'delete',
                'primaryKey': {'id': '999999'},
              },
            ]);
            fail('La transacción debía revertirse');
          } on DatabaseException catch (error) {
            _log('REVERSIÓN | $motor | ${error.message}');
          }
          final reverted = await _query(
            gateway,
            id,
            'SELECT nota FROM $clientes WHERE id = ?',
            parameters: [newId],
          );
          expect((reverted['rows'] as List)[0][0], 'editada');

          final composite = await commit('lineas', [
            {
              'kind': 'insert',
              'values': {'pedido_id': '2', 'linea': '2', 'producto': 'Regla'},
            },
            {
              'kind': 'update',
              'values': {'producto': 'Goma blanda'},
              'primaryKey': {'pedido_id': '1', 'linea': '2'},
            },
          ]);
          expect(composite['affectedRows'], 2);
          final special = await commit('Productos Especiales', [
            {
              'kind': 'update',
              'values': {'Precio Unitario': '9.99'},
              'primaryKey': {'Código': motor == 'pg' ? 'A"1' : 'A`1'},
            },
          ]);
          expect(special['affectedRows'], 1);

          final deleted = await commit('clientes', [
            {
              'kind': 'delete',
              'primaryKey': {'id': '$newId'},
            },
            {
              'kind': 'delete',
              'primaryKey': {'id': '999999'},
            },
          ]).then<Object?>((value) => value, onError: (Object error) => error);
          expect(deleted, isA<DatabaseException>());
          final cleanup = await commit('clientes', [
            {
              'kind': 'delete',
              'primaryKey': {'id': '$newId'},
            },
          ]);
          expect(cleanup['affectedRows'], 1);
          await commit('lineas', [
            {
              'kind': 'delete',
              'primaryKey': {'pedido_id': '2', 'linea': '2'},
            },
            {
              'kind': 'update',
              'values': {'producto': 'Goma'},
              'primaryKey': {'pedido_id': '1', 'linea': '2'},
            },
          ]);
        } finally {
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
