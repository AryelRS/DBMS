// Pruebas de conexión real en un dispositivo Android.
//
// Los destinos y credenciales NO se guardan en el repositorio ni se compilan
// en el APK. `scripts/secretos_pruebas.py ejecutar -d <id>` los descifra y los
// deja en el almacenamiento privado de la app; la prueba los borra al leerlos.
// Formato en `docs/ESTADO.md` («Pruebas en dispositivo»).
import 'dart:convert';
import 'dart:io';

import 'package:dbms/app.dart';
import 'package:dbms/core/database_gateway.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _configPath = '/data/user/0/dev.aryel.dbms/files/prueba_conexiones.json';
final Json _config = _loadConfig();

/// Lee una sola vez la configuración entregada por `run-as` y la elimina.
Json _loadConfig() {
  final file = File(_configPath);
  if (!file.existsSync()) return {};
  try {
    return jsonMap(jsonDecode(file.readAsStringSync()));
  } finally {
    file.deleteSync();
  }
}

List<Json> _list(String key) => [
  for (final item in _config[key] as List? ?? const []) jsonMap(item),
];

const _defaultModes = {
  'postgres': ['disable', 'prefer', 'require', 'verify-ca', 'verify-full'],
  'mysql': ['disable', 'require', 'verify-ca', 'verify-full'],
};

// ignore: avoid_print
void _log(String line) => print('DBMS-PRUEBA $line');

Json _draft(Json target, String mode, {String? name}) => {
  'name': name ?? 'Prueba ${target['nombre']}',
  'dbType': target['motor'],
  'host': target['host'],
  'port': target['puerto'],
  'database': target['base'] ?? '',
  'username': target['usuario'] ?? '',
  'password': target['contrasena'] ?? '',
  'ssl': mode != 'disable',
  'sslMode': mode,
  'connectionMode':
      target['metodo'] ?? (target['sshProfileId'] != null ? 'ssh' : 'direct'),
  'sshProfileId': ?target['sshProfileId'],
  'sslRootCert': target['ca'] ?? '',
  if (target['metodo'] == 'proxy') ...{
    'proxyHost': target['proxyHost'],
    'proxyPort': target['proxyPort'],
    'proxyUsername': target['proxyUsuario'] ?? '',
    'proxyPassword': target['proxyContrasena'] ?? '',
  },
  'connectTimeoutSecs': target['timeout'] ?? 15,
  'readOnly': true,
};

void _report(String label, Json result) {
  _log(
    'RESULTADO | $label | ${result['ok'] == true ? 'OK' : 'ERROR ${result['phase']}'} '
    '| ${result['elapsedMs']} ms | ${result['message']}',
  );
  for (final step in (result['steps'] as List).map(jsonMap)) {
    _log(
      '    ${step['phase']} ${step['status']}'
      '${step['ms'] == null ? '' : ' ${step['ms']} ms'}: ${step['message']}',
    );
  }
}

Future<String> _saveSshProfile(DatabaseGateway gateway, Json target) async {
  final ssh = jsonMap(target['ssh']);
  final profile = jsonMap(
    await gateway.call('saveSshProfile', {
      'profile': {
        'name': 'Prueba ${target['nombre']}',
        'host': ssh['host'],
        'port': ssh['puerto'],
        'username': ssh['usuario'],
        'authMethod': 'password',
        'password': ssh['contrasena'],
        'hostKeyFingerprint': ssh['huella'] ?? '',
      },
    }),
  );
  return profile['id'] as String;
}

Future<void> _queries(DatabaseGateway gateway, String id, Json target) async {
  for (final sql in (target['consultas'] as List? ?? const []).cast<String>()) {
    final result = jsonMap(
      await gateway.call('query', {
        'connectionId': id,
        'sql': sql,
        'readOnly': true,
        'confirmedWrite': false,
        'pageSize': 10,
        'executionId': DateTime.now().microsecondsSinceEpoch.toString(),
      }),
    );
    final rows = result['rows'] as List;
    _log('CONSULTA | ${target['nombre']} | $sql | ${rows.length} filas');
    _log('    columnas: ${(result['columns'] as List).join(', ')}');
    for (final row in rows.take(10)) {
      _log('    ${(row as List).join(' | ')}');
    }
    expect(rows, isNotEmpty, reason: sql);
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 90),
  );
}

/// `pumpAndSettle` no espera respuestas del canal nativo; se sondea el árbol.
Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 90));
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

Future<void> _show(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await _settle(tester);
}

Future<void> _type(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await _show(tester, field);
  await tester.enterText(field, value);
  FocusManager.instance.primaryFocus?.unfocus();
  await _settle(tester);
}

Future<void> _pick(WidgetTester tester, String current, String option) async {
  await _show(tester, find.text(current));
  await tester.tap(find.text(current).first);
  await _settle(tester);
  await tester.tap(find.text(option).last);
  await _settle(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'matriz de modos TLS en el dispositivo',
    (tester) async {
      final targets = _list('destinos');
      if (targets.isEmpty) return markTestSkipped('Sin destinos entregados');
      final gateway = NativeDatabaseGateway();
      final mismatches = <String>[];
      for (final target in targets) {
        final expected = jsonMap(target['esperado'] ?? const {});
        final modes =
            (target['modos'] as List? ?? _defaultModes[target['motor']]!)
                .cast<String>();
        final profileId = target['ssh'] == null
            ? null
            : await _saveSshProfile(gateway, target);
        final routed = {...target, 'sshProfileId': ?profileId};
        for (final mode in modes) {
          final result = jsonMap(
            await gateway.call('testConnection', {
              'connection': _draft(routed, mode),
            }),
          );
          _report(
            '${target['nombre']} ${target['host']}:${target['puerto']} $mode',
            result,
          );
          final actual = result['ok'] == true ? 'ok' : result['phase'];
          if (expected[mode] != null && actual != expected[mode]) {
            mismatches.add(
              '${target['nombre']} $mode: esperado ${expected[mode]}, obtenido $actual',
            );
          }
        }
        if (profileId != null) {
          await gateway.call('deleteSshProfile', {'id': profileId});
        }
      }
      for (final mismatch in mismatches) {
        _log('DISCREPANCIA | $mismatch');
      }
      expect(mismatches, isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 20)),
  );

  testWidgets(
    'formulario real: probar, guardar y consultar',
    (tester) async {
      final targets = _list('destinos').where((t) => t['ui'] != null).toList();
      if (targets.isEmpty) return markTestSkipped('Sin destinos con «ui»');
      final gateway = NativeDatabaseGateway();
      await tester.pumpWidget(DbmsApp(gateway: gateway));
      await _settle(tester);
      for (final target in targets) {
        final name = 'Prueba UI ${target['nombre']}';
        // El salto debe existir antes de abrir el formulario que lo lista.
        final profileId = target['ssh'] == null
            ? null
            : await _saveSshProfile(gateway, target);
        await _waitFor(tester, find.text('Nueva conexión'));
        await tester.tap(find.text('Nueva conexión').first);
        await _settle(tester);
        await _type(tester, 'Nombre de la conexión', name);
        if (target['motor'] == 'mysql') {
          await _pick(tester, 'PostgreSQL', 'MySQL / MariaDB');
        }
        await _type(tester, 'Servidor', '${target['host']}');
        await _type(tester, 'Puerto', '${target['puerto']}');
        await _type(tester, 'Base de datos (opcional)', '${target['base']}');
        await _type(tester, 'Usuario (opcional)', '${target['usuario']}');
        await _type(tester, 'Contraseña', '${target['contrasena'] ?? ''}');
        await _pick(
          tester,
          'verify-full: verificar certificado y nombre',
          '${target['ui']}',
        );
        if (profileId != null) {
          await _pick(tester, 'Directa', 'Túnel SSH');
          // Las opciones del desplegable no seleccionadas están fuera de escena.
          await _waitFor(
            tester,
            find.text('Prueba ${target['nombre']}', skipOffstage: false),
          );
          await _pick(
            tester,
            'Selecciona un salto',
            'Prueba ${target['nombre']}',
          );
        }
        await _show(tester, find.text('Probar conexión'));
        await tester.tap(find.text('Probar conexión'));
        await _waitFor(tester, find.text('Cerrar'));
        final ok = find.text('Conexión establecida').evaluate().isNotEmpty;
        final texts = find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(SelectableText),
            )
            .evaluate()
            .map((element) => (element.widget as SelectableText).data)
            .join(' / ');
        _log(
          'UI | ${target['nombre']} | ${target['ui']} | ${ok ? 'OK' : 'ERROR'} | $texts',
        );
        expect(ok, isTrue, reason: texts);
        await tester.tap(find.text('Cerrar'));
        await _settle(tester);
        await _show(tester, find.text('Guardar conexión'));
        await tester.tap(find.text('Guardar conexión'));
        await _waitFor(tester, find.text(name));
        // Termina la transición de cierre: su título «Nueva conexión» sigue en el árbol.
        await _settle(tester);
        final saved = jsonList(
          await gateway.call('listConnections'),
        ).singleWhere((connection) => connection['name'] == name);
        expect(
          saved['sslMode'],
          target['ui'] == 'Desactivado' ? 'disable' : isNotEmpty,
        );
        expect(saved['connectionMode'], profileId == null ? 'direct' : 'ssh');
        try {
          await _queries(gateway, saved['id'] as String, target);
        } finally {
          await gateway.call('deleteConnection', {'id': saved['id']});
          if (profileId != null) {
            await gateway.call('deleteSshProfile', {'id': profileId});
          }
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );

  testWidgets('túnel SSH y proxy HTTP', (tester) async {
    final gateway = NativeDatabaseGateway();
    final tunnels = _list('tuneles');
    if (tunnels.isEmpty) return markTestSkipped('Sin túneles configurados');
    final mismatches = <String>[];
    for (final target in tunnels) {
      final profileId = target['ssh'] == null
          ? null
          : await _saveSshProfile(gateway, target);
      try {
        final draft = {...target, 'sshProfileId': ?profileId};
        final result = jsonMap(
          await gateway.call('testConnection', {
            'connection': _draft(draft, '${target['modo'] ?? 'disable'}'),
          }),
        );
        _report('${target['nombre']} (${target['metodo']})', result);
        final actual = result['ok'] == true ? 'ok' : result['phase'];
        if (actual != (target['esperado'] ?? 'ok')) {
          mismatches.add(
            '${target['nombre']}: esperado ${target['esperado'] ?? 'ok'}, obtenido $actual',
          );
        }
        if (result['ok'] == true && target['consultas'] != null) {
          final saved = jsonMap(
            await gateway.call('saveConnection', {
              'connection': _draft(draft, '${target['modo'] ?? 'disable'}'),
            }),
          );
          try {
            await _queries(gateway, saved['id'] as String, target);
          } finally {
            await gateway.call('deleteConnection', {'id': saved['id']});
          }
        }
      } finally {
        if (profileId != null) {
          await gateway.call('deleteSshProfile', {'id': profileId});
        }
      }
    }
    for (final mismatch in mismatches) {
      _log('DISCREPANCIA | $mismatch');
    }
    expect(mismatches, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
