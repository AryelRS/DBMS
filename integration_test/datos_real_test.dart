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
import 'package:dbms/core/screen_protection.dart';
import 'package:dbms/core/ui.dart';
import 'package:dbms/features/browse/database_explorer.dart';
import 'package:dbms/features/browse/relational/diagnostics_page.dart';
import 'package:dbms/features/browse/relational/table_ddl.dart';
import 'package:dbms/features/browse/relational/table_sql.dart';
import 'package:dbms/features/query/completion_bar.dart';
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

/// PostgreSQL y MySQL son obligatorios; MariaDB y SQL Server, solo si se iniciaron.
const _engines = {
  'pg': 'postgres',
  'mysql': 'mysql',
  'maria': 'mysql',
  'mssql': 'sqlserver',
};

/// SQL Server aún no tiene diseñador visual de tablas.
final _designerEngines = [
  for (final motor in _engines.keys)
    if (_engines[motor] != 'sqlserver') motor,
];

Json _connection(
  String motor, {
  bool readOnly = false,
  bool production = false,
  bool limited = false,
  String? name,
}) {
  final target = jsonMap(_config[motor]);
  return {
    'name': name ?? 'Datos $motor',
    'dbType': _engines[motor],
    'host': target['host'],
    'port': target['puerto'],
    'database': target['base'],
    // dbms_lectura solo lee y no tiene permisos para ver ni terminar sesiones ajenas.
    'username': limited ? target['usuario_limitado'] : target['usuario'],
    'password': limited ? target['contrasena_limitada'] : target['contrasena'],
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
String _table(String motor, String name) => switch (_engines[motor]) {
  'postgres' => 'ventas."$name"',
  'sqlserver' => 'ventas.[$name]',
  _ => '`$name`',
};

/// Identificador delimitado según el motor.
String _quoted(String motor, String name) => switch (_engines[motor]) {
  'postgres' => '"$name"',
  'sqlserver' => '[$name]',
  _ => '`$name`',
};

/// Esquema de los datos de prueba; MySQL/MariaDB no tienen esquemas propios.
String _schema(String motor) => _engines[motor] == 'mysql' ? '' : 'ventas';

/// Clave de «Productos Especiales» que contiene el delimitador del motor.
String _specialKey(String motor) => switch (_engines[motor]) {
  'postgres' => 'A"1',
  'sqlserver' => 'A]1',
  _ => 'A`1',
};

/// Lectura que tarda varios segundos. SQL Server no tiene una función de
/// espera de solo lectura (WAITFOR no es una consulta): cruza catálogos.
String _slowRead(String motor, int seconds) => switch (_engines[motor]) {
  'postgres' => 'SELECT pg_sleep($seconds)',
  // Sin el filtro, SQL Server cuenta el producto cartesiano sin recorrerlo.
  'sqlserver' =>
    'SELECT COUNT_BIG(*) FROM sys.all_objects a '
        'CROSS JOIN sys.all_objects b CROSS JOIN sys.all_objects c '
        'WHERE a.object_id ^ b.object_id ^ c.object_id = 7',
  _ => 'SELECT SLEEP($seconds)',
};

/// Texto que identifica [_slowRead] en la lista de sesiones.
String _slowMark(String motor) => switch (_engines[motor]) {
  'postgres' => 'pg_sleep',
  'sqlserver' => 'all_objects',
  _ => 'SLEEP',
};

/// Pausa dentro de una transacción de escritura.
String _pause(String motor, int seconds) => _engines[motor] == 'sqlserver'
    ? "WAITFOR DELAY '00:00:${'$seconds'.padLeft(2, '0')}'"
    : _slowRead(motor, seconds);

String _pauseMark(String motor) =>
    _engines[motor] == 'sqlserver' ? 'WAITFOR' : _slowMark(motor);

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

/// Consulta de `count` filas numeradas desde 1, sin tablas. MySQL limita la
/// recursión de CTE a 1000 niveles: se combinan dígitos.
String _series(String motor, int count) {
  if (motor == 'pg') return 'SELECT n FROM generate_series(1, $count) AS n';
  const digit =
      '(SELECT 0 d UNION ALL SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3 '
      'UNION ALL SELECT 4 UNION ALL SELECT 5 UNION ALL SELECT 6 '
      'UNION ALL SELECT 7 UNION ALL SELECT 8 UNION ALL SELECT 9)';
  return 'SELECT n FROM (SELECT a.d * 10000 + b.d * 1000 + c.d * 100 + e.d * 10 + f.d + 1 AS n '
      'FROM $digit a, $digit b, $digit c, $digit e, $digit f) s '
      'WHERE n <= $count ORDER BY n';
}

/// Sondea [probe] hasta obtener un valor; las respuestas nativas no avisan.
Future<T> _until<T extends Object>(
  Future<T?> Function() probe,
  String label,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (DateTime.now().isBefore(deadline)) {
    final value = await probe();
    if (value != null) return value;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  fail('No apareció: $label');
}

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
  // si el toque no llegaría al objetivo (fuera de pantalla o tapado por la
  // barra de navegación).
  final target = tester.renderObject(finder.first);
  final hit = tester.hitTestOnBinding(tester.getCenter(finder.first));
  if (!hit.path.any((entry) => entry.target == target)) {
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

/// Abre la conexión desde «Bases» (pasa a «Explorar») y carga sus bases.
Future<void> _explore(WidgetTester tester, String connection) async {
  await _tap(tester, find.text(connection));
  await _settle(tester);
  await _tap(tester, find.widgetWithText(DbmsButton, 'Cargar datos'));
}

/// Fila del explorador (base, esquema o tabla) por su título.
Finder _node(String title) => find.widgetWithText(ExplorerRow, title);

/// Selecciona la conexión desde «Bases» y abre la consola SQL.
Future<void> _openConsole(WidgetTester tester, String connection) async {
  await _tap(tester, find.text(connection));
  await _settle(tester);
  await _tap(tester, find.byKey(const ValueKey('navigation-2')));
  await _settle(tester);
}

/// Fija el esquema de la consola: en pantallas amplias está junto al editor;
/// en el teléfono, dentro de «Opciones de consulta».
Future<void> _consoleSchema(WidgetTester tester, String schema) async {
  final inline = find.widgetWithText(TextField, 'Esquema (opcional)');
  final inSheet = inline.evaluate().isEmpty;
  if (inSheet) {
    await _tap(tester, find.byTooltip('Opciones de consulta'));
    await _settle(tester);
  }
  await tester.enterText(inline, schema);
  await _settle(tester);
  if (inSheet) {
    await _tap(tester, find.byTooltip('Cerrar opciones'));
    await _settle(tester);
  }
}

/// Fija la orientación y espera a que el sistema gire la actividad.
Future<void> _orientation(WidgetTester tester, DeviceOrientation value) async {
  await SystemChrome.setPreferredOrientations([value]);
  await Future<void>.delayed(const Duration(seconds: 2));
  await _settle(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Resultados reproducibles aunque el teléfono esté de lado: vertical,
  // salvo donde una prueba comprueba la horizontal a propósito.
  setUpAll(
    () => SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
  );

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
        final schema = _schema(motor);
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
          // «Exportar todo» de la tabla: mismos filtros y orden, sin página.
          final full = buildTableExportQuery(
            type: type,
            schema: schema,
            table: 'clientes',
            columns: columns,
            filters: const [
              ColumnFilter(column: 'saldo', operator: 'gt', value: '600'),
            ],
            sortColumn: 'saldo',
            sortDirection: 'desc',
          );
          final exported = jsonMap(
            await gateway.call('exportQuery', {
              'connectionId': id,
              'database': 'dbms_datos',
              'schema': schema,
              'sql': full.sql,
              'parameters': full.parameters,
              'format': 'csv',
              'executionId': _id(),
              'maxRows': 1000000,
            }),
          );
          expect(exported['rows'], 3);
          final exportFile = File('$_exportDir/${exported['exportId']}');
          final exportLines = utf8
              .decode(exportFile.readAsBytesSync().sublist(3))
              .split('\r\n');
          expect(exportLines[1], startsWith('"60",'));
          expect(exportLines[3], startsWith('"58",'));
          await const MethodChannel('dev.aryel.dbms/files').invokeMethod<void>(
            'discardExport',
            {'exportId': exported['exportId']},
          );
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
                value: _specialKey(motor),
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
          // El límite de filas de la página no debe recortar una escritura
          // (en SQL Server, setMaxRows se traduce en SET ROWCOUNT).
          expect(jsonList(created['results'])[3]['affected_rows'], 2500);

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

  for (final motor in ['pg', 'mysql']) {
    testWidgets(
      'UI $motor: autocompletado de tablas y columnas por alias',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final name = 'Autocompletar $motor';
        final id = await _save(gateway, _connection(motor, name: name));
        Finder chip(String label) => find.descendant(
          of: find.byType(CompletionBar),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                (widget.data == label ||
                    (widget.data ?? '').startsWith('$label · ')),
          ),
        );
        try {
          await tester.pumpWidget(DbmsApp(gateway: gateway));
          if (motor == 'mysql') {
            // Horizontal con el teclado abierto: riel lateral y barra de
            // sugerencias deben seguir accesibles.
            await _orientation(tester, DeviceOrientation.landscapeLeft);
          }
          await _settle(tester);
          _log('AUTOCOMPLETAR | $motor | vista ${tester.view.physicalSize}');
          await _openConsole(tester, name);
          if (motor == 'pg') await _consoleSchema(tester, 'ventas');
          final editor = find.widgetWithText(TextField, 'Consulta SQL');
          await tester.enterText(editor, 'SELECT * FROM cli');
          await tester.pump(const Duration(milliseconds: 500));
          await _waitFor(tester, chip('clientes'));
          await tester.tap(chip('clientes').first);
          await tester.pump(const Duration(milliseconds: 300));
          final controller = tester.widget<TextField>(editor).controller!;
          expect(controller.text, 'SELECT * FROM clientes');
          _log('AUTOCOMPLETAR | $motor | tabla: ${controller.text}');

          await tester.enterText(editor, 'SELECT c.no FROM clientes c');
          // Cursor tras «c.no», como si se estuviera escribiendo ahí.
          controller.selection = const TextSelection.collapsed(offset: 11);
          await tester.pump(const Duration(milliseconds: 500));
          await _waitFor(tester, chip('nota'));
          expect(chip('nombre'), findsWidgets);
          await tester.tap(chip('nota').first);
          await tester.pump(const Duration(milliseconds: 300));
          expect(controller.text, 'SELECT c.nota FROM clientes c');
          _log(
            'AUTOCOMPLETAR | $motor | columna por alias: ${controller.text}',
          );
        } finally {
          if (motor == 'mysql') {
            await _orientation(tester, DeviceOrientation.portraitUp);
          }
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  for (final motor in _designerEngines) {
    testWidgets(
      '$motor: diseñador de tablas con CREATE y ALTER reales',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        final type = _engines[motor]!;
        final schema = _schema(motor);
        const table = 'Diseño Prueba';
        const renamed = 'diseño_renombrada';
        Future<List<Json>> meta(String kind, [String name = '']) async =>
            jsonList(
              await gateway.call('metadata', {
                'connectionId': id,
                'kind': kind,
                'database': 'dbms_datos',
                'schema': schema,
                'table': name,
                'filter': '',
                'limit': 200,
                'offset': 0,
              }),
            );
        Future<Set<String>> names(String kind, [String name = '']) async => {
          for (final item in await meta(kind, name)) '${item['name']}',
        };
        // Igual que la pestaña «Estructura»: transacción solo en PostgreSQL.
        Future<void> run(String label, List<String> statements) async {
          final result = await _script(
            gateway,
            id,
            statements,
            transaction: motor == 'pg',
          );
          _log('DDL $label | $motor | ${statements.join(' ; ')}');
          expect(result['failedIndex'], -1, reason: jsonEncode(result));
        }

        final dropBoth = [
          buildDropTableStatement(type: type, schema: schema, table: table),
          buildDropTableStatement(type: type, schema: schema, table: renamed),
        ].map((sql) => sql.replaceFirst('DROP TABLE', 'DROP TABLE IF EXISTS'));
        try {
          await _script(gateway, id, dropBoth.toList());
          final draft = newTableDraft(schema, type)
            ..name = table
            ..comment = "Tabla del diseñador con ' comilla";
          draft.columns.addAll([
            ColumnDraft(dataType: 'VARCHAR')
              ..name = 'Nombre Completo'
              ..length = '80'
              ..nullable = false
              ..defaultMode = 'literal'
              ..defaultValue = r"O'Brien \ camino",
            ColumnDraft(dataType: motor == 'pg' ? 'NUMERIC' : 'DECIMAL')
              ..name = 'importe'
              ..length = '10'
              ..scale = '2'
              ..defaultMode = 'literal'
              ..defaultLiteralType = 'number'
              ..defaultValue = '12.50',
            ColumnDraft(dataType: 'BOOLEAN')
              ..name = 'activo'
              ..nullable = false
              ..defaultMode = 'literal'
              ..defaultLiteralType = 'boolean'
              ..defaultValue = 'true',
            ColumnDraft(dataType: 'TEXT')
              ..name = 'nota'
              ..defaultMode = 'literal'
              ..defaultValue = 'sin nota',
            ColumnDraft(dataType: 'VARCHAR')
              ..name = 'email'
              ..length = '120'
              ..unique = true
              ..comment = 'Correo único',
            ColumnDraft(dataType: 'BIGINT')..name = 'cliente_id',
          ]);
          draft.indexes.add(
            IndexDraft()
              ..name = 'idx_diseño_importe'
              ..columns.addAll(['importe', 'activo']),
          );
          draft.foreignKeys.add(
            ForeignKeyDraft()
              ..name = 'fk_diseño_cliente'
              ..column = 'cliente_id'
              ..referenceSchema = schema
              ..referenceTable = 'clientes'
              ..referenceColumn = 'id'
              ..onDelete = 'SET NULL',
          );
          expect(validateCreateTableDraft(draft, type), isEmpty);
          await run('crear', buildCreateTableStatements(draft, type));

          final target = qualifiedTableName(type, schema, table);
          await run('insertar', [
            'INSERT INTO $target (${quoteTableIdentifier('cliente_id', type)}) VALUES (1)',
          ]);
          final row = await _query(gateway, id, 'SELECT * FROM $target');
          _log('DDL fila por defecto | $motor | ${row['rows']}');
          final values = (row['rows'] as List).single as List;
          expect(values[0], 1);
          expect(values[1], r"O'Brien \ camino");
          expect(num.parse('${values[2]}'), 12.5);
          expect(values[3], anyOf(true, 1));
          expect(values[4], 'sin nota');
          expect(values[5], isNull);

          final columns = {
            for (final column in await meta('columns', table))
              '${column['name']}': column,
          };
          _log('DDL columnas | $motor | ${columns.values.toList()}');
          expect(columns.keys, [
            'id',
            'Nombre Completo',
            'importe',
            'activo',
            'nota',
            'email',
            'cliente_id',
          ]);
          expect(columns['id']!['is_primary_key'], isTrue);
          expect(columns['id']!['extra'], 'YES');
          expect(columns['Nombre Completo']!['is_nullable'], isFalse);
          expect(columns['email']!['comment'], 'Correo único');
          final indexes = await meta('indexes', table);
          _log('DDL índices | $motor | $indexes');
          expect(
            indexes.any(
              (index) =>
                  index['name'] == 'idx_diseño_importe' &&
                  (index['columns'] as List).join(',') == 'importe,activo',
            ),
            isTrue,
          );
          expect(
            indexes.any(
              (index) =>
                  index['is_unique'] == true &&
                  (index['columns'] as List).join(',') == 'email',
            ),
            isTrue,
          );
          final keys = await meta('foreign-keys', table);
          _log('DDL claves | $motor | $keys');
          expect(keys.single['name'], 'fk_diseño_cliente');
          expect(keys.single['ref_table'], 'clientes');

          // Pestaña «Estructura»: cada operación sobre la tabla existente.
          await run(
            'añadir columna',
            buildAddColumnStatements(
              type: type,
              schema: schema,
              table: table,
              column: ColumnDraft(dataType: 'TIMESTAMP')
                ..name = 'creado'
                ..defaultMode = 'expression'
                ..defaultValue = 'CURRENT_TIMESTAMP'
                ..comment = 'Alta de la fila',
            ),
          );
          await run('renombrar columna', [
            buildRenameColumnStatement(
              type: type,
              schema: schema,
              table: table,
              oldName: 'nota',
              newName: 'observación',
            ),
          ]);
          var current = await names('columns', table);
          expect(current, containsAll(['creado', 'observación']));
          expect(current, isNot(contains('nota')));
          await run('eliminar columna', [
            buildDropColumnStatement(
              type: type,
              schema: schema,
              table: table,
              column: 'observación',
            ),
          ]);
          expect(await names('columns', table), isNot(contains('observación')));

          await run('añadir índice', [
            buildAddIndexStatement(
              type: type,
              schema: schema,
              table: table,
              index: IndexDraft()
                ..name = 'idx_diseño_nombre'
                ..unique = true
                ..columns.add('Nombre Completo'),
            ),
          ]);
          expect(await names('indexes', table), contains('idx_diseño_nombre'));
          await run('eliminar índice', [
            buildDropIndexStatement(
              type: type,
              schema: schema,
              table: table,
              index: 'idx_diseño_nombre',
            ),
          ]);
          expect(
            await names('indexes', table),
            isNot(contains('idx_diseño_nombre')),
          );

          await run('eliminar clave foránea', [
            buildDropForeignKeyStatement(
              type: type,
              schema: schema,
              table: table,
              foreignKey: 'fk_diseño_cliente',
            ),
          ]);
          expect(await meta('foreign-keys', table), isEmpty);
          await run('añadir clave foránea', [
            buildAddForeignKeyStatement(
              type: type,
              schema: schema,
              table: table,
              foreignKey: ForeignKeyDraft()
                ..name = 'fk_diseño_cliente2'
                ..column = 'cliente_id'
                ..referenceSchema = schema
                ..referenceTable = 'clientes'
                ..referenceColumn = 'id',
            ),
          ]);
          expect(
            (await meta('foreign-keys', table)).single['name'],
            'fk_diseño_cliente2',
          );

          await run('renombrar tabla', [
            buildRenameTableStatement(
              type: type,
              schema: schema,
              table: table,
              newName: renamed,
            ),
          ]);
          current = await names('tables');
          expect(current, contains(renamed));
          expect(current, isNot(contains(table)));

          // DDL también se rechaza en Android con la protección de lectura.
          try {
            await _script(gateway, id, [
              buildDropTableStatement(
                type: type,
                schema: schema,
                table: renamed,
              ),
            ], readOnly: true);
            fail('Debía rechazar DDL en modo lectura');
          } on DatabaseException catch (error) {
            _log('RECHAZO DDL lectura | $motor | ${error.message}');
          }
          await run('eliminar tabla', [
            buildDropTableStatement(type: type, schema: schema, table: renamed),
          ]);
          expect(await names('tables'), isNot(contains(renamed)));
        } finally {
          await _script(gateway, id, dropBoth.toList());
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }

  for (final motor in _designerEngines) {
    testWidgets(
      '$motor: modificar columnas y claves foráneas compuestas',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        final type = _engines[motor]!;
        final schema = _schema(motor);
        final padre = _table(motor, 'mod_padre');
        final hija = _table(motor, 'mod_hija');
        Future<List<Json>> meta(String kind, String table) async => jsonList(
          await gateway.call('metadata', {
            'connectionId': id,
            'kind': kind,
            'database': 'dbms_datos',
            'schema': schema,
            'table': table,
            'filter': '',
            'limit': 200,
            'offset': 0,
          }),
        );
        Future<Json> column(String name) async => (await meta(
          'columns',
          'mod_padre',
        )).firstWhere((candidate) => candidate['name'] == name);
        Future<void> run(String label, List<String> statements) async {
          final result = await _script(
            gateway,
            id,
            statements,
            transaction: motor == 'pg',
          );
          _log('MODIFICAR $label | $motor | ${statements.join(' ; ')}');
          expect(result['failedIndex'], -1, reason: jsonEncode(result));
        }

        Future<void> modify(
          String label,
          String name,
          void Function(ColumnDraft draft) change,
        ) async {
          final original = ExistingColumn.fromMetadata(await column(name));
          final draft = columnChangeDraft(original);
          change(draft);
          await run(
            label,
            buildModifyColumnStatements(
              type: type,
              schema: schema,
              table: 'mod_padre',
              original: original,
              draft: draft,
            ),
          );
        }

        try {
          await _script(gateway, id, [
            'DROP TABLE IF EXISTS $hija',
            'DROP TABLE IF EXISTS $padre',
          ]);
          await run('crear', [
            if (motor == 'pg')
              "CREATE TABLE $padre (id int PRIMARY KEY, nota text DEFAULT 'x', "
                  'n int, a int NOT NULL, b int NOT NULL, UNIQUE (a, b))'
            else
              'CREATE TABLE $padre (id int PRIMARY KEY, '
                  "nota varchar(20) COLLATE utf8mb4_bin NOT NULL DEFAULT 'it''s', "
                  'd datetime(3) DEFAULT CURRENT_TIMESTAMP(3) '
                  "ON UPDATE CURRENT_TIMESTAMP(3) COMMENT 'momento', "
                  "tx text DEFAULT ('hola'), a int NOT NULL, b int NOT NULL, "
                  'UNIQUE KEY padre_ab (a, b))',
            'INSERT INTO $padre (id, a, b) VALUES (1, 1, 1), (5, 1, 2)',
          ]);
          final before = {
            for (final item in await meta('columns', 'mod_padre'))
              '${item['name']}': item,
          };
          _log('DETALLE COLUMNAS | $motor | ${jsonEncode(before)}');
          expect(
            before.values.every((item) => canModifyColumn(item, type)),
            isTrue,
          );
          if (motor == 'pg') {
            expect(before['id']!['column_type'], 'integer');
            expect(before['id']!['identity'], '');
          } else {
            expect(before['nota']!['column_type'], 'varchar(20)');
            expect(before['nota']!['collation'], 'utf8mb4_bin');
            expect(before['nota']!['default_sql'], "'it''s'");
            expect(
              '${before['d']!['on_update']}'.toUpperCase(),
              'CURRENT_TIMESTAMP(3)',
            );
            expect(before['tx']!['default_sql'], isNotNull);
          }

          // Clave sin autoincremento → autoincremental; sigue tras el máximo.
          await modify('autoincremento', 'id', (d) => d.autoIncrement = true);
          expect(columnAutoGenerates(await column('id')), isTrue);
          await run('insertar sin id', [
            'INSERT INTO $padre (a, b) VALUES (2, 1)',
          ]);
          final generated = await _query(
            gateway,
            id,
            'SELECT id FROM $padre WHERE a = 2',
          );
          _log('ID GENERADO | $motor | ${generated['rows']}');
          expect('${(generated['rows'] as List)[0][0]}', '6');

          if (motor == 'pg') {
            await modify('tipo, NULL y predeterminado', 'nota', (d) {
              d
                ..dataType = 'VARCHAR'
                ..length = '40'
                ..nullable = false
                ..defaultMode = 'literal'
                ..defaultValue = "it's";
            });
            await modify('tipo con USING', 'n', (d) => d.dataType = 'BOOLEAN');
            final nota = await column('nota');
            expect(nota['column_type'], 'character varying(40)');
            expect(nota['is_nullable'], isFalse);
            expect('${nota['column_default']}', contains("it''s"));
            expect((await column('n'))['column_type'], 'boolean');
          } else {
            final nota = before['nota']!;
            final d = before['d']!;
            final tx = before['tx']!;
            await modify('NULL conservando colación', 'nota', (draft) {
              draft.nullable = true;
            });
            await modify('NOT NULL conservando ON UPDATE', 'd', (draft) {
              draft.nullable = false;
            });
            await modify('comentario conservando expresión', 'tx', (draft) {
              draft.comment = 'con comentario';
            });
            final after = {
              for (final item in await meta('columns', 'mod_padre'))
                '${item['name']}': item,
            };
            _log('DETALLE TRAS MODIFY | $motor | ${jsonEncode(after)}');
            expect(after['nota']!['is_nullable'], isTrue);
            expect(after['nota']!['collation'], nota['collation']);
            expect(after['nota']!['default_sql'], nota['default_sql']);
            expect(after['d']!['is_nullable'], isFalse);
            expect(after['d']!['on_update'], d['on_update']);
            expect(after['d']!['default_sql'], d['default_sql']);
            expect(after['d']!['comment'], 'momento');
            expect(after['tx']!['default_sql'], tx['default_sql']);
            expect(after['tx']!['comment'], 'con comentario');
          }

          await modify('quitar autoincremento', 'id', (d) {
            d.autoIncrement = false;
          });
          expect(columnAutoGenerates(await column('id')), isFalse);

          // Clave foránea compuesta: (pa, pb) → (a, b).
          await run('crear hija', [
            'CREATE TABLE $hija (id int PRIMARY KEY, pa int, pb int)',
          ]);
          final fk = ForeignKeyDraft()
            ..name = 'fk_mod_par'
            ..column = 'pa'
            ..referenceSchema = schema
            ..referenceTable = 'mod_padre'
            ..referenceColumn = 'a'
            ..onDelete = 'CASCADE';
          fk
            ..addPair()
            ..columns[1] = 'pb'
            ..referenceColumns[1] = 'b';
          await run('clave foránea compuesta', [
            buildAddForeignKeyStatement(
              type: type,
              schema: schema,
              table: 'mod_hija',
              foreignKey: fk,
            ),
          ]);
          final keys = groupForeignKeys(await meta('foreign-keys', 'mod_hija'));
          _log('FK COMPUESTA | $motor | ${keys.single.summary}');
          expect(keys.single.columns, ['pa', 'pb']);
          expect(keys.single.refColumns, ['a', 'b']);
          expect(keys.single.onDelete, 'CASCADE');
          await run('fila hija válida', ['INSERT INTO $hija VALUES (1, 1, 2)']);
          final orphan = await _script(gateway, id, [
            'INSERT INTO $hija VALUES (2, 9, 9)',
          ]);
          expect(orphan['failedIndex'], 0);
          final rejection = '${jsonList(orphan['results'])[0]['error']}';
          _log('RECHAZO FK COMPUESTA | $motor | $rejection');
          expect(rejection, contains('clave foránea'));
          await run('borrado en cascada', [
            'DELETE FROM $padre WHERE a = 1 AND b = 2',
          ]);
          expect(
            _count(await _query(gateway, id, 'SELECT COUNT(*) FROM $hija')),
            0,
          );
          await run('eliminar clave compuesta', [
            buildDropForeignKeyStatement(
              type: type,
              schema: schema,
              table: 'mod_hija',
              foreignKey: 'fk_mod_par',
            ),
          ]);
          expect(await meta('foreign-keys', 'mod_hija'), isEmpty);
        } finally {
          await _script(gateway, id, [
            'DROP TABLE IF EXISTS $hija',
            'DROP TABLE IF EXISTS $padre',
          ]);
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }

  for (final motor in ['pg', 'mysql']) {
    testWidgets(
      'UI $motor: nueva tabla desde el diseñador visual',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final name = 'Diseñador $motor';
        final id = await _save(gateway, _connection(motor, name: name));
        final type = _engines[motor]!;
        final schema = _schema(motor);
        const table = 'desde_ui';
        final drop = buildDropTableStatement(
          type: type,
          schema: schema,
          table: table,
        ).replaceFirst('DROP TABLE', 'DROP TABLE IF EXISTS');
        try {
          await _script(gateway, id, [drop]);
          await tester.pumpWidget(DbmsApp(gateway: gateway));
          await _settle(tester);
          await _explore(tester, name);
          await _tap(tester, _node('dbms_datos'));
          if (motor == 'pg') {
            await _tap(tester, _node('ventas'));
          }
          await _tap(tester, find.widgetWithText(DbmsButton, 'Nueva tabla'));
          await _settle(tester);
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Nombre de la tabla'),
            table,
          );
          await _settle(tester);
          await tester.tap(
            find.widgetWithText(OutlinedButton, 'Añadir columna'),
          );
          await _settle(tester);
          // La tarjeta nueva queda debajo de «id»: se desplaza la lista.
          await tester.drag(find.byType(ListView).first, const Offset(0, -500));
          await _settle(tester);
          // La última tarjeta es la columna recién añadida.
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Nombre').last,
            'cantidad',
          );
          await _settle(tester);
          // La pestaña puede quedar fuera de la pantalla en la barra desplazable.
          await _tap(tester, find.text('Vista previa SQL'));
          await _settle(tester);
          final preview = find.byWidgetPredicate(
            (widget) =>
                widget is SelectableText &&
                (widget.data ?? '').startsWith('CREATE TABLE'),
          );
          await _waitFor(tester, preview);
          final sql = tester.widget<SelectableText>(preview.first).data!;
          _log('UI diseñador | $motor | $sql');
          expect(sql, contains(qualifiedTableName(type, schema, table)));
          expect(
            sql,
            contains('${quoteTableIdentifier('cantidad', type)} BIGINT'),
          );
          expect(find.text('Estructura válida.'), findsOneWidget);
          await _tap(tester, find.widgetWithText(FilledButton, 'Crear tabla'));
          await _settle(tester);
          await _tap(tester, find.widgetWithText(FilledButton, 'Confirmar'));
          // Al crearla vuelve al explorador, que recarga la lista de tablas.
          await _reveal(tester, _node(table));
          final columns = jsonList(
            await gateway.call('metadata', {
              'connectionId': id,
              'kind': 'columns',
              'database': 'dbms_datos',
              'schema': schema,
              'table': table,
              'filter': '',
              'limit': 100,
              'offset': 0,
            }),
          );
          expect(columns.map((column) => column['name']), ['id', 'cantidad']);
          expect(columns.first['is_primary_key'], isTrue);
          _log('UI diseñador | $motor | tabla creada: $columns');
        } finally {
          await _script(gateway, id, [drop]);
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }

  for (final motor in _engines.keys) {
    testWidgets(
      '$motor: paginación de la consola más allá de 500 filas',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        Future<Json> page(String sql, int offset) async => jsonMap(
          await gateway.call('query', {
            'connectionId': id,
            'database': 'dbms_datos',
            'schema': '',
            'sql': sql,
            'readOnly': true,
            'offset': offset,
            'pageSize': 50,
            'executionId': _id(),
          }),
        );
        List<Object?> firstAndLast(Json result) {
          final rows = result['rows'] as List;
          return ['${rows.first[0]}', '${rows.last[0]}', rows.length];
        }

        try {
          final series = _series(motor, 2503);
          final first = await page(series, 0);
          expect(firstAndLast(first), ['1', '50', 50]);
          expect(first['has_more'], isTrue);
          // Antes del arreglo, el motor limitaba el desplazamiento a 500.
          final eleventh = await page(series, 550);
          expect(firstAndLast(eleventh), ['551', '600', 50]);
          expect(eleventh['has_more'], isTrue);
          final last = await page(series, 2500);
          expect(firstAndLast(last), ['2501', '2503', 3]);
          expect(last['has_more'], isFalse);
          expect(last['limit_reached'], isFalse);
          final limit = await page(_series(motor, 12000), 9950);
          expect(firstAndLast(limit), ['9951', '10000', 50]);
          expect(limit['has_more'], isFalse);
          expect(limit['limit_reached'], isTrue);
          _log(
            'PAGINACIÓN | $motor | 551–600, 2501–2503 y límite en 10000 comprobados',
          );
        } finally {
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets(
      '$motor: sesiones y bloqueos reales, cancelar y terminar',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(
          gateway,
          _connection(motor, name: 'Diagnóstico $motor'),
        );
        final readOnlyId = await _save(
          gateway,
          _connection(
            motor,
            readOnly: true,
            name: 'Diagnóstico $motor lectura',
          ),
        );
        final limitedId = await _save(
          gateway,
          _connection(
            motor,
            limited: true,
            name: 'Diagnóstico $motor limitado',
          ),
        );
        final table = _table(motor, 'diag_bloqueo');
        final sqlServer = _engines[motor] == 'sqlserver';
        Future<List<Json>> diag(String connection, String action) async =>
            jsonList(
              await gateway.call('diagnostics', {
                'connectionId': connection,
                'database': 'dbms_datos',
                'action': action,
              }),
            );
        Future<Json> interrupt(
          String connection,
          String action,
          String sessionId,
        ) async => jsonMap(
          await gateway.call('diagnostics', {
            'connectionId': connection,
            'database': 'dbms_datos',
            'action': action,
            'sessionId': sessionId,
            'confirmedAction': true,
            'productionConfirmation': '',
          }),
        );
        Future<String> rejection(Future<Object?> call) async {
          try {
            await call;
          } on DatabaseException catch (error) {
            return error.message;
          }
          fail('Se esperaba un rechazo');
        }

        Future<Object?> settle(Future<Object?> call) =>
            call.then<Object?>((value) => value, onError: (Object e) => e);

        try {
          await _script(gateway, id, [
            'DROP TABLE IF EXISTS $table',
            'CREATE TABLE $table (id int PRIMARY KEY, n int)',
            'INSERT INTO $table VALUES (1, 0)',
          ]);

          // 1. Cancelar la consulta en curso de otra sesión.
          final watch = Stopwatch()..start();
          final sleeping = settle(
            gateway.call('query', {
              'connectionId': id,
              'database': 'dbms_datos',
              'schema': '',
              'sql': _slowRead(motor, 20),
              'readOnly': true,
              'offset': 0,
              'pageSize': 10,
              'executionId': _id(),
            }),
          );
          final session = await _until(
            () async => (await diag(id, 'sessions'))
                .where(
                  (item) =>
                      isActiveDatabaseSession(item) &&
                      '${item['query']}'.contains(_slowMark(motor)),
                )
                .firstOrNull,
            'sesión con ${_slowMark(motor)}',
          );
          _log('SESIÓN | $motor | ${jsonEncode(session)}');
          expect(isActiveDatabaseSession(session), isTrue);
          if (sqlServer) {
            // SQL Server no cancela solo la consulta de otra sesión: se termina.
            final unsupported = await rejection(
              interrupt(id, 'cancel', '${session['sessionId']}'),
            );
            expect(unsupported, contains('utiliza terminar sesión'));
          }
          final cancelled = await interrupt(
            id,
            sqlServer ? 'terminate' : 'cancel',
            '${session['sessionId']}',
          );
          expect(cancelled['ok'], isTrue);
          final sleepOutcome = await sleeping.timeout(
            const Duration(seconds: 15),
          );
          watch.stop();
          // PostgreSQL aborta la sentencia; MySQL interrumpe SLEEP, que devuelve 1.
          _log(
            'CANCELADA | $motor | ${watch.elapsedMilliseconds} ms | $sleepOutcome',
          );
          expect(watch.elapsed, lessThan(const Duration(seconds: 18)));

          // 2. Una transacción retiene la fila y otra espera por ella.
          final holder = settle(
            _script(gateway, id, [
              'UPDATE $table SET n = 1 WHERE id = 1',
              _pause(motor, 20),
            ], transaction: true),
          );
          await _until(
            () async => (await diag(id, 'sessions'))
                .where(
                  (item) =>
                      isActiveDatabaseSession(item) &&
                      '${item['query']}'.contains(_pauseMark(motor)),
                )
                .firstOrNull,
            'transacción retenedora',
          );
          final waiter = settle(
            _script(gateway, id, ['UPDATE $table SET n = 2 WHERE id = 1']),
          );
          final lock = await _until(
            () async => (await diag(id, 'locks')).firstOrNull,
            'bloqueo',
          );
          _log('BLOQUEO | $motor | ${jsonEncode(lock)}');
          expect('${lock['waitingSessionId']}', isNotEmpty);
          expect(
            '${lock['blockingSessionId']}',
            isNot('${lock['waitingSessionId']}'),
          );
          final blocking = '${lock['blockingSessionId']}';

          // 3. Sin permisos y en solo lectura, nada se interrumpe.
          // En SQL Server, sin VIEW SERVER STATE solo se ve la propia sesión.
          if (_engines[motor] == 'mysql') {
            final hidden = await rejection(diag(limitedId, 'locks'));
            _log('SIN PERMISO bloqueos | $motor | $hidden');
            expect(hidden, contains('no puede ver los bloqueos'));
          }
          final foreign = await rejection(
            interrupt(limitedId, 'terminate', blocking),
          );
          _log('SIN PERMISO terminar | $motor | $foreign');
          expect(foreign, contains('permiso'));
          final readOnly = await rejection(
            interrupt(readOnlyId, 'terminate', blocking),
          );
          expect(readOnly, contains('solo lectura'));

          // 4. Terminar la sesión que bloquea libera a la que esperaba.
          final terminated = await interrupt(id, 'terminate', blocking);
          expect(terminated['ok'], isTrue);
          final holderOutcome = await holder.timeout(
            const Duration(seconds: 15),
          );
          final waiterOutcome = await waiter.timeout(
            const Duration(seconds: 15),
          );
          _log(
            'TERMINADA | $motor | retenedora: $holderOutcome | en espera: $waiterOutcome',
          );
          expect(waiterOutcome, isA<Map>());
          expect((waiterOutcome as Map)['failedIndex'], -1);
          final value = await _query(
            gateway,
            id,
            'SELECT n FROM $table WHERE id = 1',
          );
          expect('${(value['rows'] as List)[0][0]}', '2');

          // 5. Una conexión ociosa del grupo terminada por el servidor no rompe
          // la consulta siguiente: el grupo la valida antes de prestarla.
          // SQL Server reutiliza enseguida el número de sesión: se añade la hora
          // de inicio para distinguir la conexión nueva.
          final pidSql = switch (_engines[motor]) {
            'postgres' => 'SELECT pg_backend_pid()',
            'sqlserver' =>
              "SELECT CONCAT(@@SPID, '@', CONVERT(varchar(33), login_time, 126)) "
                  'FROM sys.dm_exec_sessions WHERE session_id = @@SPID',
            _ => 'SELECT CONNECTION_ID()',
          };
          final pooled =
              '${((await _query(gateway, id, pidSql))['rows'] as List)[0][0]}';
          await interrupt(id, 'terminate', pooled.split('@').first);
          await Future<void>.delayed(const Duration(milliseconds: 1500));
          final fresh =
              '${((await _query(gateway, id, pidSql))['rows'] as List)[0][0]}';
          _log('GRUPO | $motor | terminada $pooled, nueva $fresh');
          expect(fresh, isNot(pooled));
        } finally {
          await _script(gateway, id, ['DROP TABLE IF EXISTS $table']);
          for (final connection in [id, readOnlyId, limitedId]) {
            await gateway.call('deleteConnection', {'id': connection});
          }
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  testWidgets(
    'UI pg: diagnósticos cancelan una consulta y la consola pagina',
    (tester) async {
      if (_config['pg'] == null) {
        return markTestSkipped('Sin bases de prueba');
      }
      final gateway = NativeDatabaseGateway();
      final id = await _save(
        gateway,
        _connection('pg', name: 'Diagnóstico UI pg'),
      );
      try {
        final sleeping = gateway
            .call('query', {
              'connectionId': id,
              'database': 'dbms_datos',
              'schema': '',
              'sql': 'SELECT pg_sleep(40) AS espera_ui',
              'readOnly': true,
              'offset': 0,
              'pageSize': 10,
              'executionId': _id(),
            })
            .then<Object?>((value) => value, onError: (Object e) => e);
        await tester.pumpWidget(DbmsApp(gateway: gateway));
        await _settle(tester);
        await _explore(tester, 'Diagnóstico UI pg');
        await _tap(tester, find.widgetWithText(DbmsButton, 'Diagnósticos'));
        await _settle(tester);
        final card = find.ancestor(
          of: find.textContaining('espera_ui'),
          matching: find.byType(Card),
        );
        await _waitFor(tester, card);
        await _tap(
          tester,
          find.descendant(of: card, matching: find.text('Cancelar consulta')),
        );
        await _tap(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        await _waitFor(
          tester,
          find.text('Se solicitó cancelar la consulta en ejecución'),
        );
        final outcome = await sleeping.timeout(const Duration(seconds: 15));
        _log('UI diagnósticos | consulta cancelada: $outcome');
        expect(outcome, isA<DatabaseException>());

        // Botón «atrás» de Android.
        await tester.binding.handlePopRoute();
        await _settle(tester);
        await _tap(tester, find.byKey(const ValueKey('navigation-2')));
        await _settle(tester);
        final editor = find.widgetWithText(TextField, 'Consulta SQL');
        await _waitFor(tester, editor);
        await tester.enterText(
          editor,
          'SELECT n FROM generate_series(1, 120) AS n',
        );
        await _settle(tester);
        await _tap(tester, find.widgetWithText(DbmsButton, 'Ejecutar'));
        await _waitFor(tester, find.text('Exportar todo el resultado'));
        // El pie queda bajo la tabla: se desplaza la lista de resultados, no el
        // editor que conserva la pila de paneles.
        Future<void> footer(Finder target) async {
          final results = find
              .descendant(
                of: find.byKey(const PageStorageKey<String>('query-results')),
                matching: find.byType(Scrollable),
              )
              .first;
          await tester.scrollUntilVisible(target, 300, scrollable: results);
          await _settle(tester);
        }

        await footer(find.text('Filas 1–50 · Página 1'));
        for (final expected in [
          'Filas 51–100 · Página 2',
          'Filas 101–120 · Página 3',
        ]) {
          await footer(find.text('Siguiente página'));
          await tester.tap(find.text('Siguiente página'));
          await tester.pump(const Duration(seconds: 1));
          await footer(find.text(expected));
        }
        expect(find.text('Siguiente página'), findsNothing);
        await footer(find.text('Página anterior'));
        await tester.tap(find.text('Página anterior'));
        await tester.pump(const Duration(seconds: 1));
        await footer(find.text('Filas 51–100 · Página 2'));
        _log('UI consola | páginas 1, 3 y 2 recorridas');
      } finally {
        await gateway.call('deleteConnection', {'id': id});
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets('precarga: las conexiones guardadas consultan su base', (
    tester,
  ) async {
    final gateway = NativeDatabaseGateway();
    final seeded = jsonList(
      await gateway.call('listConnections'),
    ).where((c) => '${c['name']}'.startsWith('Pruebas ')).toList();
    if (seeded.isEmpty) return markTestSkipped('Sin conexiones precargadas');
    for (final connection in seeded) {
      // Usa la contraseña cifrada en Android; Flutter nunca la recibe.
      final result = jsonMap(
        await gateway.call('query', {
          'connectionId': connection['id'],
          'database': 'dbms_datos',
          'schema': '',
          'sql':
              'SELECT COUNT(*) FROM ${connection['dbType'] == 'mysql' ? '' : 'ventas.'}clientes',
          'readOnly': true,
          'offset': 0,
          'pageSize': 10,
          'executionId': _id(),
        }),
      );
      _log('PRECARGA | ${connection['name']} | ${result['rows']}');
      expect(_count(result), greaterThanOrEqualTo(60));
    }
  });

  for (final motor in ['pg', 'mysql', 'mssql']) {
    testWidgets(
      '$motor: restricciones violadas se explican en español',
      (tester) async {
        if (_config[motor] == null) {
          return markTestSkipped('Sin bases de prueba');
        }
        final gateway = NativeDatabaseGateway();
        final id = await _save(gateway, _connection(motor));
        Future<String> rejected(Json change) async {
          try {
            await gateway.call('tableTransaction', {
              'connectionId': id,
              'database': 'dbms_datos',
              'schema': _schema(motor),
              'table': 'lineas',
              'changes': [change],
              'confirmedWrite': true,
              'productionConfirmation': '',
            });
          } on DatabaseException catch (error) {
            return error.message;
          }
          fail('Se esperaba un rechazo del servidor');
        }

        try {
          // producto es NOT NULL sin predeterminado.
          final missing = await rejected({
            'kind': 'insert',
            'values': {'pedido_id': '2', 'linea': '9'},
          });
          _log('RESTRICCIÓN NOT NULL | $motor | $missing');
          expect(missing, startsWith('Falta un valor obligatorio'));
          expect(missing, contains('Detalle del servidor: '));
          final duplicate = await rejected({
            'kind': 'insert',
            'values': {'pedido_id': '1', 'linea': '1', 'producto': 'Otra'},
          });
          _log('RESTRICCIÓN ÚNICA | $motor | $duplicate');
          expect(duplicate, startsWith('Ya existe una fila'));
        } finally {
          await gateway.call('deleteConnection', {'id': id});
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  testWidgets(
    'UI pg: insertar fila en una tabla con clave sin autoincremento',
    (tester) async {
      if (_config['pg'] == null) {
        return markTestSkipped('Sin bases de prueba');
      }
      final gateway = NativeDatabaseGateway();
      final id = await _save(gateway, _connection('pg', name: 'Inserción pg'));
      try {
        await _script(gateway, id, ['DELETE FROM public.notas WHERE id = 2']);
        await tester.pumpWidget(DbmsApp(gateway: gateway));
        await _settle(tester);
        await _explore(tester, 'Inserción pg');
        await _tap(tester, _node('dbms_datos'));
        await _tap(tester, _node('public'));
        await _tap(tester, _node('notas'));
        await _waitFor(tester, find.text('esquema public'));
        await _tap(tester, find.widgetWithText(DbmsButton, 'Insertar fila'));
        await _settle(tester);
        // id int sin predeterminado: obligatoria y sin «Omitir».
        expect(
          find.text(
            'Obligatoria: no admite NULL ni tiene valor predeterminado.',
          ),
          findsOneWidget,
        );
        await _tap(tester, find.text('Añadir a pendientes'));
        await _settle(tester);
        expect(find.text('Escribe un valor para int4.'), findsOneWidget);
        _log('UI inserción | id vacío rechazado antes de enviar');
        await tester.enterText(
          find.widgetWithText(TextField, 'Valor de id'),
          '2',
        );
        await _tap(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Acción para texto',
          ),
        );
        await _settle(tester);
        await _tap(tester, find.text('Asignar valor').last);
        await _settle(tester);
        await tester.enterText(
          find.widgetWithText(TextField, 'Valor de texto'),
          'prueba',
        );
        await _tap(tester, find.text('Añadir a pendientes'));
        await _settle(tester);
        await _tap(tester, find.text('Revisar y confirmar'));
        await _tap(tester, find.text('Continuar'));
        await _tap(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        await _waitFor(tester, find.textContaining('Transacción confirmada'));
        final row = await _query(
          gateway,
          id,
          'SELECT texto FROM public.notas WHERE id = ?',
          parameters: [2],
        );
        expect(row['rows'], [
          ['prueba'],
        ]);
        _log('UI inserción | fila (2, prueba) confirmada');
      } finally {
        await _script(gateway, id, ['DELETE FROM public.notas WHERE id = 2']);
        await gateway.call('deleteConnection', {'id': id});
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'UI pg: hacer autoincremental la clave de notas desde «Estructura»',
    (tester) async {
      if (_config['pg'] == null) {
        return markTestSkipped('Sin bases de prueba');
      }
      final gateway = NativeDatabaseGateway();
      final id = await _save(gateway, _connection('pg', name: 'Estructura pg'));
      Future<Json> idColumn() async => jsonList(
        await gateway.call('metadata', {
          'connectionId': id,
          'kind': 'columns',
          'database': 'dbms_datos',
          'schema': 'public',
          'table': 'notas',
          'filter': '',
          'limit': 50,
          'offset': 0,
        }),
      ).firstWhere((column) => column['name'] == 'id');
      try {
        expect(columnAutoGenerates(await idColumn()), isFalse);
        await tester.pumpWidget(DbmsApp(gateway: gateway));
        await _settle(tester);
        await _explore(tester, 'Estructura pg');
        await _tap(tester, _node('dbms_datos'));
        await _tap(tester, _node('public'));
        await _tap(tester, _node('notas'));
        await _waitFor(tester, find.text('esquema public'));
        await _tap(tester, find.text('Estructura'));
        await _settle(tester);
        await _waitFor(tester, find.byTooltip('Acciones de la columna'));
        await _tap(tester, find.byTooltip('Acciones de la columna'));
        await _settle(tester);
        await _tap(tester, find.text('Modificar columna'));
        await _waitFor(tester, find.text('Modificar «id»'));
        await _tap(tester, find.text('Autoincremento'));
        await _settle(tester);
        await _waitFor(
          tester,
          find.textContaining('ADD GENERATED BY DEFAULT AS IDENTITY'),
        );
        await _tap(tester, find.widgetWithText(DbmsButton, 'Aplicar'));
        await _settle(tester);
        await _tap(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        await _waitFor(tester, find.text('Estructura actualizada.'));
        expect(columnAutoGenerates(await idColumn()), isTrue);
        _log('UI estructura | notas.id ahora es identidad');

        // «Datos»: la clave se omite y la base genera el siguiente número.
        await _tap(tester, find.text('Datos'));
        await _settle(tester);
        await _tap(tester, find.widgetWithText(DbmsButton, 'Insertar fila'));
        await _settle(tester);
        await _waitFor(tester, find.text('La base genera el valor.'));
        await _tap(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Acción para texto',
          ),
        );
        await _settle(tester);
        await _tap(tester, find.text('Asignar valor').last);
        await _settle(tester);
        await tester.enterText(
          find.widgetWithText(TextField, 'Valor de texto'),
          'autonumerada',
        );
        await _tap(tester, find.text('Añadir a pendientes'));
        await _settle(tester);
        await _tap(tester, find.text('Revisar y confirmar'));
        await _tap(tester, find.text('Continuar'));
        await _tap(tester, find.widgetWithText(FilledButton, 'Confirmar'));
        await _waitFor(tester, find.textContaining('Transacción confirmada'));
        final row = await _query(
          gateway,
          id,
          'SELECT id FROM public.notas WHERE texto = ?',
          parameters: ['autonumerada'],
        );
        _log('UI estructura | fila sin id insertada: ${row['rows']}');
        expect(row['rows'], [
          [2],
        ]);
      } finally {
        // Devuelve notas a su estado inicial: clave sin autoincremento.
        await _script(gateway, id, [
          "DELETE FROM public.notas WHERE texto = 'autonumerada'",
          'ALTER TABLE public.notas ALTER COLUMN id DROP IDENTITY IF EXISTS',
        ]);
        await gateway.call('deleteConnection', {'id': id});
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'salto SSH real: confirmar la huella la primera vez y rechazar otra distinta',
    (tester) async {
      if (_config['ssh'] == null || _config['pg'] == null) {
        return markTestSkipped('Sin salto SSH de prueba');
      }
      final jump = jsonMap(_config['ssh']);
      final gateway = NativeDatabaseGateway();
      Json profileDraft(String fingerprint, {String? id}) => {
        'id': ?id,
        'name': 'Salto de prueba',
        'host': jump['host'],
        'port': jump['puerto'],
        'username': jump['usuario'],
        'authMethod': 'password',
        'password': id == null ? jump['contrasena'] : '',
        'hostKeyFingerprint': fingerprint,
      };
      final profile = jsonMap(
        await gateway.call('saveSshProfile', {'profile': profileDraft('')}),
      );
      final profileId = '${profile['id']}';
      final id = await _save(gateway, {
        ..._connection('pg', name: 'Por salto SSH'),
        'host': jump['destino_pg'],
        'port': 5432,
        'connectionMode': 'ssh',
        'sshProfileId': profileId,
      });
      Future<Object?> count() => _query(
        gateway,
        id,
        'SELECT COUNT(*) FROM ventas.clientes',
      ).then<Object?>((value) => value, onError: (Object e) => e);
      try {
        // 1. Sin interfaz no hay a quién preguntar: la conexión no se usa.
        final unconfirmed = await count();
        expect(unconfirmed, isA<DatabaseException>());
        final message = (unconfirmed as DatabaseException).message;
        _log('SSH sin huella | $message');
        final observed = RegExp(
          r'SHA256:[A-Za-z0-9+/]+',
        ).firstMatch(message)!.group(0)!;
        // La huella mostrada es una de las claves reales del servidor.
        expect(jump['huellas'] as List, contains(observed));

        // 2. Con la app abierta se pide confirmarla; al aceptar se guarda y la
        // consulta se repite por el túnel.
        await tester.pumpWidget(DbmsApp(gateway: gateway));
        await _settle(tester);
        final pending = count();
        await _waitFor(
          tester,
          find.text('Confirma la huella del servidor SSH'),
        );
        expect(find.text(observed), findsOneWidget);
        await _tap(tester, find.text('Confirmar y guardar'));
        final confirmed = await pending.timeout(const Duration(seconds: 30));
        _log('SSH confirmada | $confirmed');
        expect(confirmed, isA<Map>());
        expect(_count(confirmed! as Json), 60);
        final pinned = jsonMap(
          await gateway.call('getSshProfile', {'id': profileId}),
        );
        expect(pinned['hostKeyFingerprint'], observed);

        // 3. Una huella fijada que no coincide falla sin ofrecer reemplazarla.
        await gateway.call('saveSshProfile', {
          'profile': profileDraft('SHA256:${'A' * 43}', id: profileId),
        });
        final mismatch = await count().timeout(const Duration(seconds: 30));
        await _settle(tester);
        _log('SSH huella distinta | $mismatch');
        expect(mismatch, isA<DatabaseException>());
        expect(find.text('Confirma la huella del servidor SSH'), findsNothing);
      } finally {
        await gateway.call('deleteConnection', {'id': id});
        await gateway.call('deleteSshProfile', {'id': profileId});
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets('UI: «Proteger pantalla» se activa y desactiva desde Ajustes', (
    tester,
  ) async {
    await tester.pumpWidget(DbmsApp(gateway: NativeDatabaseGateway()));
    await _settle(tester);
    await _tap(tester, find.byKey(const ValueKey('navigation-3')));
    await _settle(tester);
    final toggle = find.widgetWithText(SwitchListTile, 'Proteger pantalla');
    await _reveal(tester, toggle);
    expect(await screenProtectionEnabled(), isFalse);
    await _tap(tester, toggle);
    await _settle(tester);
    expect(await screenProtectionEnabled(), isTrue);
    _log('PANTALLA | FLAG_SECURE activado desde Ajustes');
    await _tap(tester, toggle);
    await _settle(tester);
    expect(await screenProtectionEnabled(), isFalse);
  });

  testWidgets('UI: Ajustes muestra la versión instalada', (tester) async {
    await tester.pumpWidget(DbmsApp(gateway: NativeDatabaseGateway()));
    await _settle(tester);
    await _tap(tester, find.text('Ajustes'));
    await _settle(tester);
    // pubspec.yaml + commit de la compilación de depuración.
    final label = find.textContaining(
      RegExp(
        r'Versión \d+\.\d+\.\d+-dev\+[0-9a-f]{8}(\.cambios)? \(\d+\) · depuración',
      ),
    );
    await _reveal(tester, label);
    _log(
      'VERSIÓN | ${tester.widget<Text>(label.first).data!.split('\n').first}',
    );
  });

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
        await _explore(tester, 'Datos UI pg');
        await _tap(tester, _node('dbms_datos'));
        await _tap(tester, _node('ventas'));
        await _tap(tester, _node('clientes'));
        await _waitFor(tester, find.text('nota 1'));
        _log('UI | tabla clientes abierta');

        // En el teléfono una celda abre el detalle de su fila.
        await _tap(tester, find.text('nota 1'));
        await _tap(tester, find.text('Editar fila'));
        await _settle(tester);
        await _tap(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Acción para nota',
          ),
        );
        await _settle(tester);
        await _tap(tester, find.text('Asignar valor').last);
        await _settle(tester);
        await tester.enterText(
          find.widgetWithText(TextField, 'Valor de nota'),
          'editada en el teléfono',
        );
        await _tap(tester, find.text('Añadir a pendientes'));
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
        await _tap(tester, find.byTooltip('Opciones de consulta'));
        await _settle(tester);
        await _tap(tester, find.text('Permitir escritura'));
        await _settle(tester);
        await _tap(tester, find.byTooltip('Cerrar opciones'));
        await _settle(tester);
        await _tap(tester, find.widgetWithText(DbmsButton, 'Ejecutar script'));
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
          final schema = _schema(motor);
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
          final nota = motor == 'pg'
              ? 'CAST("nota" AS TEXT)'
              : _quoted(motor, 'nota');
          // `%` y `_` del valor se escapan: solo «100%_seguro» coincide.
          final like = await _query(
            gateway,
            id,
            'SELECT ${_quoted(motor, 'id')} FROM $clientes '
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
            '${_quoted(motor, 'saldo')} > ?',
            parameters: [600],
          );
          expect(_count(numeric), 3);
          final nulls = await _query(
            gateway,
            id,
            'SELECT COUNT(*) FROM $clientes WHERE '
            '${_quoted(motor, 'nota')} IS NULL',
          );
          expect(_count(nulls), 12);
          final special = await _query(
            gateway,
            id,
            'SELECT * FROM ${_table(motor, 'Productos Especiales')} '
            'WHERE ${_quoted(motor, 'Código')} = ?',
            parameters: [_specialKey(motor)],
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
          // SELECT ... INTO crea una tabla: también es escritura.
          final selectInto = await rejected(
            _script(gateway, id, [
              'SELECT * INTO ${_table(motor, 'copia_prueba')} FROM $table',
            ], readOnly: true),
          );
          _log('RECHAZO SELECT INTO | $motor | $selectInto');
          // El servidor también impone la lectura (salvo SQL Server, cuyo
          // controlador no lo permite): alcanza a lo que el clasificador no ve.
          if (_engines[motor] != 'sqlserver') {
            final session = await _query(
              gateway,
              id,
              motor == 'pg'
                  ? 'SHOW transaction_read_only'
                  : 'SELECT @@transaction_read_only',
            );
            expect('${(session['rows'] as List)[0][0]}', anyOf('on', '1'));
          }
          if (motor == 'pg') {
            final sideEffect = await rejected(
              _query(gateway, id, "SELECT nextval('ventas.pedidos_id_seq')"),
            );
            _log('RECHAZO del servidor | $motor | $sideEffect');
            expect(sideEffect, contains('read-only'));
          }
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
            [_slowRead(motor, 20), 'SELECT 1'],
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
        final schema = _schema(motor);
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
        final key = _quoted(motor, 'email');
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
              'primaryKey': {'Código': _specialKey(motor)},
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
