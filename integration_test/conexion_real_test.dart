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
import 'package:dbms/features/settings/ssh_page.dart';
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

bool _contains(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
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

  testWidgets(
    'SSH con clave privada generada en el dispositivo',
    (tester) async {
      final targets = _list('destinos').where((t) => t['claveSsh'] == true);
      if (targets.isEmpty) {
        return markTestSkipped('Sin destinos con «claveSsh»');
      }
      final gateway = NativeDatabaseGateway();
      for (final target in targets) {
        final ssh = jsonMap(target['ssh']);
        final passwordJump = await _saveSshProfile(gateway, target);
        final keyName = 'Prueba clave ${target['nombre']}';
        final key = jsonMap(
          await gateway.call('generateSshKey', {
            'name': keyName,
            'algorithm': 'ed25519',
          }),
        );
        expect('${key['publicKey']}', startsWith('ssh-ed25519 '));
        expect(key.toString().contains('PRIVATE'), isFalse);
        _log('CLAVE | ${key['keyType']} ${key['fingerprint']}');
        final installed = jsonMap(
          await gateway.call('installSshPublicKey', {
            'keyId': key['id'],
            'profileId': passwordJump,
          }),
        );
        _log('CLAVE | ${installed['message']}');
        String? connectionId;
        const jumpName = 'Salto con clave de prueba';
        try {
          await tester.pumpWidget(DbmsApp(gateway: gateway));
          await _settle(tester);
          await _waitFor(tester, find.text('Nueva conexión'));
          await tester.tap(find.text('Nueva conexión').first);
          await _settle(tester);
          final name = 'Prueba clave UI ${target['nombre']}';
          await _type(tester, 'Nombre de la conexión', name);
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
          await _pick(tester, 'Directa', 'Túnel SSH');
          await _show(tester, find.text('Administrar saltos y claves'));
          await tester.tap(find.text('Administrar saltos y claves'));
          await _waitFor(tester, find.text(keyName));
          expect(find.text('Copiar clave pública'), findsWidgets);
          await _show(tester, find.text('Añadir salto'));
          await tester.tap(find.text('Añadir salto'));
          await _settle(tester);
          await _type(tester, 'Nombre del salto', jumpName);
          await _type(tester, 'Servidor SSH', '${ssh['host']}');
          await _type(tester, 'Puerto SSH', '${ssh['puerto']}');
          await _type(tester, 'Usuario SSH', '${ssh['usuario']}');
          await _type(tester, 'Huella SHA256 del servidor', '${ssh['huella']}');
          await _pick(tester, 'Contraseña', 'Clave privada');
          await _pick(tester, 'Selecciona una clave', keyName);
          await _show(tester, find.text('Guardar salto'));
          await tester.tap(find.text('Guardar salto'));
          // El nombre sigue en el campo mientras se cierra el formulario.
          await _settle(tester);
          await _waitFor(tester, find.text('Añadir salto'));
          await _waitFor(tester, find.text(jumpName));
          _log('UI | salto «$jumpName» guardado con autenticación por clave');
          // pageBack() busca la descripción inglesa «Back»; la app está en español.
          await tester.tap(find.byType(BackButton).last);
          await _settle(tester);
          await _waitFor(tester, find.text(jumpName, skipOffstage: false));
          await _pick(tester, 'Selecciona un salto', jumpName);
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
          _log('UI | clave privada | ${ok ? 'OK' : 'ERROR'} | $texts');
          expect(ok, isTrue, reason: texts);
          await tester.tap(find.text('Cerrar'));
          await _settle(tester);
          await _show(tester, find.text('Guardar conexión'));
          await tester.tap(find.text('Guardar conexión'));
          await _waitFor(tester, find.text(name));
          await _settle(tester);
          final saved = jsonList(
            await gateway.call('listConnections'),
          ).singleWhere((connection) => connection['name'] == name);
          connectionId = saved['id'] as String;
          await _queries(gateway, connectionId, target);
        } finally {
          if (connectionId != null) {
            await gateway.call('deleteConnection', {'id': connectionId});
          }
          final removed = jsonMap(
            await gateway.call('installSshPublicKey', {
              'keyId': key['id'],
              'profileId': passwordJump,
              'remove': true,
            }),
          );
          _log('CLAVE | ${removed['message']}');
          final keyJumps = jsonList(
            await gateway.call('listSshProfiles'),
          ).where((profile) => profile['name'] == jumpName);
          for (final jump in keyJumps) {
            // Tras retirarla del servidor, la clave ya no debe autenticar.
            final revoked = jsonMap(
              await gateway.call('testConnection', {
                'connection': _draft({
                  ...target,
                  'sshProfileId': jump['id'],
                }, 'disable'),
              }),
            );
            _report('clave retirada', revoked);
            expect(revoked['phase'], 'ssh');
            await gateway.call('deleteSshProfile', {'id': jump['id']});
          }
          await gateway.call('deleteSshProfile', {'id': passwordJump});
          await gateway.call('deleteSshKey', {'id': key['id']});
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );

  testWidgets('prueba solo del túnel SSH', (tester) async {
    final targets = [
      ..._list('destinos'),
      ..._list('tuneles'),
    ].where((target) => target['ssh'] != null);
    if (targets.isEmpty) return markTestSkipped('Sin destinos con «ssh»');
    final gateway = NativeDatabaseGateway();
    final mismatches = <String>[];
    void check(String label, Json result, String expected) {
      _report(label, result);
      final actual = result['ok'] == true ? 'ok' : '${result['phase']}';
      if (actual != expected) {
        mismatches.add('$label: esperado $expected, obtenido $actual');
      }
    }

    // Paso de un informe por fase, o vacío si no está.
    Json stepOf(Json result, String phase) => (result['steps'] as List)
        .map(jsonMap)
        .firstWhere((step) => step['phase'] == phase, orElse: () => {});
    void expectStep(String label, Json result, String phase, String status) {
      final actual = '${stepOf(result, phase)['status']}';
      if (actual != status) {
        mismatches.add('$label: $phase esperado $status, obtenido $actual');
      }
    }

    final direct = _list('destinos').where((target) => target['ssh'] == null);
    var crossed = false;

    for (final target in targets) {
      final name = '${target['nombre']}';
      // La base no interviene: sus fallos no afectan al túnel.
      final expected = target['esperado'] is String
          ? '${target['esperado']}'
          : 'ok';
      final tunnelExpected = ['ssh', 'proxy', 'dns'].contains(expected)
          ? expected
          : 'ok';
      final profileId = await _saveSshProfile(gateway, target);
      try {
        final connection = _draft({
          ...target,
          'sshProfileId': profileId,
        }, 'disable');
        check(
          'túnel $name (salto)',
          jsonMap(
            await gateway.call('testSshTunnel', {
              'profile': {'id': profileId},
            }),
          ),
          tunnelExpected,
        );
        final forwarded = jsonMap(
          await gateway.call('testSshTunnel', {'connection': connection}),
        );
        check('túnel $name (reenvío)', forwarded, tunnelExpected);
        if (tunnelExpected == 'ok') {
          expectStep('túnel $name (reenvío)', forwarded, 'protocol', 'ok');
          // Sin TLS, el informe distingue el tramo cifrado por SSH.
          final full = jsonMap(
            await gateway.call('testConnection', {'connection': connection}),
          );
          final tls = '${stepOf(full, 'tls')['message']}';
          _log('TLS | $name | $tls');
          if (!tls.contains('SSH cifra el tramo')) {
            mismatches.add('TLS $name: el informe no menciona el tramo SSH');
          }
        }
        if (tunnelExpected == 'ok' && !crossed) {
          crossed = true;
          // Saludo real de otros servidores a través del mismo salto.
          for (final other in direct) {
            final label = 'túnel $name → ${other['nombre']}';
            final result = jsonMap(
              await gateway.call('testSshTunnel', {
                'connection': {
                  ..._draft({...other, 'sshProfileId': profileId}, 'disable'),
                  'connectionMode': 'ssh',
                },
              }),
            );
            check(label, result, 'ok');
            expectStep(label, result, 'protocol', 'ok');
          }
        }
        if (tunnelExpected == 'ok') {
          check(
            'túnel $name (puerto cerrado)',
            jsonMap(
              await gateway.call('testSshTunnel', {
                'connection': {...connection, 'port': 1},
              }),
            ),
            'forward',
          );
          final profile = jsonMap(
            await gateway.call('getSshProfile', {'id': profileId}),
          );
          await tester.pumpWidget(
            MaterialApp(
              home: SshProfileForm(
                gateway: gateway,
                keys: const [],
                profile: profile,
              ),
            ),
          );
          await _settle(tester);
          await _show(tester, find.text('Probar túnel'));
          await tester.tap(find.text('Probar túnel'));
          await _waitFor(tester, find.text('Cerrar'));
          final ok = find.text('Túnel SSH establecido').evaluate().isNotEmpty;
          _log('UI | túnel $name | ${ok ? 'OK' : 'ERROR'}');
          if (!ok) mismatches.add('UI túnel $name: el diálogo no indica éxito');
          await tester.tap(find.text('Cerrar'));
          await _settle(tester);
        }
      } finally {
        await gateway.call('deleteSshProfile', {'id': profileId});
      }
    }
    for (final mismatch in mismatches) {
      _log('DISCREPANCIA | $mismatch');
    }
    expect(mismatches, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('seguridad: secretos cifrados en reposo', (tester) async {
    final gateway = NativeDatabaseGateway();
    final marker = 'Marcador${DateTime.now().microsecondsSinceEpoch}Secreto';
    final connection = jsonMap(
      await gateway.call('saveConnection', {
        'connection': {
          'name': 'Prueba secretos',
          'dbType': 'postgres',
          'host': 'secretos.invalid',
          'port': 5432,
          'username': 'usuario',
          'password': '$marker-db',
          'proxyEnabled': true,
          'proxyHost': 'proxy.invalid',
          'proxyPort': 8080,
          'proxyPassword': '$marker-proxy',
        },
      }),
    );
    final profile = jsonMap(
      await gateway.call('saveSshProfile', {
        'profile': {
          'name': 'Prueba secretos SSH',
          'host': 'ssh.invalid',
          'port': 22,
          'username': 'usuario',
          'authMethod': 'password',
          'password': '$marker-ssh',
        },
      }),
    );
    try {
      final responses = [
        await gateway.call('getConnection', {'id': connection['id']}),
        await gateway.call('listConnections'),
        await gateway.call('listSshProfiles'),
        await gateway.call('listSshKeys'),
      ].join();
      expect(responses.contains(marker), isFalse);
      final needles = [
        utf8.encode(marker),
        utf8.encode(base64.encode(utf8.encode(marker)).substring(0, 16)),
      ];
      final leaks = <String>[];
      var scanned = 0;
      final root = Directory('/data/user/0/dev.aryel.dbms');
      for (final entity in root.listSync(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final bytes = entity.readAsBytesSync();
        scanned++;
        for (final needle in needles) {
          if (_contains(bytes, needle)) leaks.add(entity.path);
        }
      }
      _log(
        'SEGURIDAD | archivos revisados: $scanned; con secretos en claro: ${leaks.length}',
      );
      expect(scanned, greaterThan(0));
      expect(leaks, isEmpty);
    } finally {
      await gateway.call('deleteConnection', {'id': connection['id']});
      await gateway.call('deleteSshProfile', {'id': profile['id']});
    }
  });
}
