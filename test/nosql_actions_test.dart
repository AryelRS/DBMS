import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/nosql/nosql_actions_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class ActionGateway implements DatabaseGateway {
  final calls = <Json>[];
  bool reject = false;
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add({'method': method, ...arguments});
    if (reject) throw const DatabaseException('No se pudo guardar.');
    return {'result': 1, 'modifiedCount': 1};
  }
}

Future<ActionGateway> mount(
  WidgetTester tester,
  String type, {
  dynamic entry,
  bool production = false,
  bool readOnly = false,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final gateway = ActionGateway();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          return Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => NoSqlActionsPage(
                    workspace: Workspace(gateway),
                    connection: {
                      'id': 'c1',
                      'name': 'Producción uno',
                      'dbType': type,
                      'readOnly': readOnly,
                      'isProduction': production,
                    },
                    database: type == 'redis' ? '2' : 'datos',
                    collection: type == 'mongodb' ? 'personas' : '',
                    entry: entry,
                  ),
                ),
              ),
              child: const Text('Abrir'),
            ),
          );
        },
      ),
    ),
  );
  await tester.tap(find.text('Abrir'));
  await tester.pumpAndSettle();
  return gateway;
}

Finder input(String label) => find.widgetWithText(TextFormField, label);
Future<void> fill(WidgetTester tester, String label, String value) async {
  await tester.ensureVisible(input(label));
  await tester.enterText(input(label), value);
  await tester.pump();
}

Future<void> review(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Revisar y confirmar'));
  await tester.tap(find.text('Revisar y confirmar'));
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
  await tester.tap(find.byType(DropdownButtonFormField<String>));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(label).last);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> confirm(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Confirmar'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('etcd conserva lease y exige el nombre exacto en producción', (
    tester,
  ) async {
    final gateway = await mount(
      tester,
      'etcd',
      production: true,
      entry: {
        'key': '/app/config',
        'value': 'anterior',
        'lease': '123456789012345',
        'modRevision': '9',
      },
    );
    await fill(tester, 'Valor', 'nuevo');
    await review(tester);
    expect(find.textContaining('no se comprueba su revisión'), findsOneWidget);
    expect(gateway.calls, isEmpty);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de la conexión'),
      'Producción uno ',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirmar'))
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de la conexión'),
      'Producción uno',
    );
    await tester.pump();
    await confirm(tester);
    expect(gateway.calls.single, containsPair('lease', '123456789012345'));
    expect(gateway.calls.single, containsPair('value', 'nuevo'));
    expect(gateway.calls.single, containsPair('confirmedWrite', true));
    expect(
      gateway.calls.single,
      containsPair('productionConfirmation', 'Producción uno'),
    );
    expect(gateway.calls.single, isNot(contains('password')));
  });

  testWidgets('cancelar eliminación no ejecuta llamadas', (tester) async {
    final gateway = await mount(
      tester,
      'etcd',
      entry: {'key': '/exacta', 'value': 'v'},
    );
    await choose(tester, 'Eliminar clave');
    await review(tester);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(gateway.calls, isEmpty);
    expect(find.text('Revisar y confirmar'), findsOneWidget);
  });

  testWidgets('Redis TTL rechaza cero y envía segundos enteros', (
    tester,
  ) async {
    final gateway = await mount(
      tester,
      'redis',
      entry: {'key': 'clave', 'type': 'string', 'value': 'v', 'ttlMs': -1},
    );
    expect(find.textContaining('sin caducidad'), findsOneWidget);
    await choose(tester, 'Cambiar caducidad (TTL)');
    await fill(tester, 'TTL en segundos', '0');
    await review(tester);
    expect(find.textContaining('entre 1 y 2147483647'), findsOneWidget);
    expect(gateway.calls, isEmpty);
    await fill(tester, 'TTL en segundos', '60');
    await review(tester);
    await confirm(tester);
    expect(gateway.calls.single, containsPair('seconds', 60));
    expect(gateway.calls.single, containsPair('database', '2'));
    expect(gateway.calls.single, containsPair('action', 'expire'));
  });

  for (final scenario in [
    ['hash', 'Guardar campo (hash)', 'hset', 'Campo hash', 'campo'],
    ['list', 'Reemplazar por índice (list)', 'lset', 'Índice de lista', '-1'],
    ['set', 'Añadir miembro (set)', 'sadd', 'Miembro', 'elemento'],
    [
      'zset',
      'Guardar miembro y puntuación (zset)',
      'zadd',
      'Miembro',
      'elemento',
    ],
  ]) {
    testWidgets('Redis ${scenario[0]} utiliza acciones acotadas', (
      tester,
    ) async {
      final gateway = await mount(
        tester,
        'redis',
        entry: {
          'key': 'clave',
          'type': scenario[0],
          'value': [],
          'ttlMs': 10000,
        },
        size: const Size(1024, 768),
      );
      await choose(tester, scenario[1]);
      await fill(tester, scenario[3], scenario[4]);
      if (scenario[0] == 'zset') await fill(tester, 'Puntuación', '2.5');
      if (['hash', 'list'].contains(scenario[0])) {
        await fill(tester, 'Valor', 'contenido');
      }
      await review(tester);
      await confirm(tester);
      expect(gateway.calls.single, containsPair('action', scenario[2]));
      expect(gateway.calls.single, isNot(contains('sql')));
      if (scenario[0] == 'list') {
        expect(gateway.calls.single, containsPair('index', -1));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'MongoDB valida JSON y conserva original Extended JSON para reemplazar',
    (tester) async {
      const original =
          '{"_id":{"\$oid":"507f1f77bcf86cd799439011"},"nombre":"Ana"}';
      final gateway = await mount(tester, 'mongodb', entry: original);
      await fill(tester, 'Documento Extended JSON', '[]');
      await review(tester);
      expect(find.textContaining('objeto JSON'), findsOneWidget);
      expect(gateway.calls, isEmpty);
      await fill(tester, 'Documento Extended JSON', '{"nombre":"Bea"}');
      await review(tester);
      await confirm(tester);
      expect(gateway.calls.single, containsPair('method', 'mongo'));
      expect(gateway.calls.single, containsPair('original', original));
      expect(
        gateway.calls.single,
        containsPair('document', '{"nombre":"Bea"}'),
      );
      expect(gateway.calls.single, containsPair('collection', 'personas'));
    },
  );

  testWidgets('MongoDB inserta un documento nuevo', (tester) async {
    final gateway = await mount(tester, 'mongodb');
    await fill(tester, 'Documento Extended JSON', '{"nombre":"Ana"}');
    await review(tester);
    await confirm(tester);
    expect(gateway.calls.single, containsPair('action', 'insert'));
    expect(gateway.calls.single, isNot(contains('original')));
  });

  for (final type in ['redis', 'mongodb', 'etcd']) {
    testWidgets(
      '$type bloquea escrituras de solo lectura en pantalla compacta',
      (tester) async {
        final gateway = await mount(
          tester,
          type,
          readOnly: true,
          size: const Size(320, 800),
          entry: type == 'mongodb'
              ? '{"_id":1}'
              : {'key': 'k', 'value': 'v', 'type': 'string'},
        );
        expect(find.textContaining('Conexión de solo lectura'), findsOneWidget);
        expect(find.text('Revisar y confirmar'), findsNothing);
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
        expect(gateway.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final type in ['redis', 'mongodb', 'etcd']) {
    testWidgets('$type elimina únicamente el registro revisado', (
      tester,
    ) async {
      final gateway = await mount(
        tester,
        type,
        entry: type == 'mongodb'
            ? '{"_id":{"\$oid":"507f1f77bcf86cd799439011"},"nombre":"Ana"}'
            : {'key': '/app/exacta', 'type': 'string', 'value': 'v'},
      );
      await choose(
        tester,
        type == 'mongodb' ? 'Eliminar documento' : 'Eliminar clave',
      );
      await review(tester);
      expect(gateway.calls, isEmpty);
      await confirm(tester);
      final request = gateway.calls.single;
      expect(request, containsPair('action', 'delete'));
      expect(request, isNot(contains('prefix')));
      expect(request, isNot(contains('document')));
      if (type == 'mongodb') {
        expect(request['original'], contains('507f1f77bcf86cd799439011'));
      } else {
        expect(request, containsPair('key', '/app/exacta'));
      }
    });
  }

  testWidgets('Redis permite quitar caducidad sin TTL ni valor', (
    tester,
  ) async {
    final gateway = await mount(
      tester,
      'redis',
      entry: {'key': 'k', 'type': 'string', 'value': 'v', 'ttlMs': 900},
    );
    await choose(tester, 'Quitar caducidad');
    await review(tester);
    await confirm(tester);
    expect(gateway.calls.single, containsPair('action', 'persist'));
    expect(gateway.calls.single, isNot(contains('seconds')));
    expect(gateway.calls.single, isNot(contains('value')));
  });

  testWidgets('error del motor conserva el borrador y permite reintentar', (
    tester,
  ) async {
    final gateway = await mount(tester, 'etcd');
    gateway.reject = true;
    await fill(tester, 'Clave exacta', '/clave');
    await fill(tester, 'Valor', 'borrador');
    await review(tester);
    await confirm(tester);
    expect(find.text('No se pudo guardar.'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(input('Valor')).controller!.text,
      'borrador',
    );
    gateway.reject = false;
    await review(tester);
    await confirm(tester);
    expect(gateway.calls, hasLength(2));
    expect(find.text('Abrir'), findsOneWidget);
  });

  testWidgets('formulario móvil permite revisar con teclado visible', (
    tester,
  ) async {
    await mount(tester, 'etcd', size: const Size(360, 800));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await fill(tester, 'Clave exacta', '/nueva');
    await fill(tester, 'Valor', 'contenido');
    await review(tester);
    expect(find.text('Revisar escritura'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
  });
}
