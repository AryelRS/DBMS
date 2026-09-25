import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/features/connections/connection_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class ProbeGateway implements DatabaseGateway {
  ProbeGateway([this.result]);
  final Json? result;
  final List<(String, Json)> calls = [];
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async {
    calls.add((method, arguments));
    if (method == 'listSshProfiles') return <Json>[];
    if (method == 'testConnection') return result;
    return {'id': 'db'};
  }

  Json get draft => calls
      .lastWhere(
        (call) => call.$1 == 'saveConnection' || call.$1 == 'testConnection',
      )
      .$2['connection'];
}

Future<void> open(
  WidgetTester tester,
  ProbeGateway gateway, {
  Json? connection,
  Size size = const Size(360, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: ConnectionForm(gateway: gateway, connection: connection),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  // El formulario puede construir sus campos de forma perezosa.
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String current, String option) async {
  await reveal(tester, find.text(current));
  await tester.tap(find.text(current));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester) async {
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Nombre de la conexión'),
    'Demo',
  );
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Servidor'),
    'db.local',
  );
  // Sin foco, el campo editado no vuelve a desplazar el formulario.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

Future<void> press(WidgetTester tester, String label) async {
  await reveal(tester, find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('PostgreSQL permite desactivar TLS y enviar timeout explícito', (
    tester,
  ) async {
    final gateway = ProbeGateway();
    await open(tester, gateway);
    await fill(tester);
    await choose(
      tester,
      'verify-full: verificar certificado y nombre',
      'Desactivado',
    );
    expect(find.textContaining('Sin cifrado.'), findsOneWidget);
    await reveal(
      tester,
      find.widgetWithText(
        TextFormField,
        'Tiempo de espera de conexión (segundos)',
      ),
    );
    await tester.enterText(
      find.widgetWithText(
        TextFormField,
        'Tiempo de espera de conexión (segundos)',
      ),
      '25',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await press(tester, 'Guardar conexión');
    final draft = gateway.draft;
    expect(draft['ssl'], isFalse);
    expect(draft['sslMode'], 'disable');
    expect(draft['connectionMode'], 'direct');
    expect(draft['connectTimeoutSecs'], 25);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'MySQL no ofrece prefer y el cambio de motor vuelve a verify-full',
    (tester) async {
      final gateway = ProbeGateway();
      await open(tester, gateway);
      await fill(tester);
      await choose(
        tester,
        'verify-full: verificar certificado y nombre',
        'prefer: TLS si está disponible',
      );
      await choose(tester, 'PostgreSQL', 'MySQL / MariaDB');
      await reveal(
        tester,
        find.text('verify-full: verificar certificado y nombre'),
      );
      await tester.tap(
        find.text('verify-full: verificar certificado y nombre'),
      );
      await tester.pumpAndSettle();
      expect(find.text('prefer: TLS si está disponible'), findsNothing);
      expect(find.text('require: cifrar sin verificar'), findsWidgets);
      await tester.tap(find.text('require: cifrar sin verificar').last);
      await tester.pumpAndSettle();
      await press(tester, 'Guardar conexión');
      expect(gateway.draft['dbType'], 'mysql');
      expect(gateway.draft['port'], 3306);
      expect(gateway.draft['sslMode'], 'require');
      expect(gateway.draft['ssl'], isTrue);
    },
  );

  testWidgets('conexión heredada sin TLS se muestra como desactivada', (
    tester,
  ) async {
    final gateway = ProbeGateway();
    await open(
      tester,
      gateway,
      connection: {
        'id': 'db',
        'name': 'Heredada',
        'dbType': 'mysql',
        'host': 'db.local',
        'port': 3306,
        'ssl': false,
        'sslMode': 'verify-full',
      },
    );
    await reveal(tester, find.text('Desactivado'));
    expect(find.text('Desactivado'), findsOneWidget);
  });

  testWidgets('método proxy muestra sus campos y se envía explícito', (
    tester,
  ) async {
    final gateway = ProbeGateway();
    await open(tester, gateway, size: const Size(1024, 900));
    await fill(tester);
    await choose(tester, 'Directa', 'Proxy HTTP');
    await reveal(
      tester,
      find.widgetWithText(TextFormField, 'Servidor del proxy'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Servidor del proxy'),
      'proxy.local',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await press(tester, 'Guardar conexión');
    expect(gateway.draft['connectionMode'], 'proxy');
    expect(gateway.draft['proxyEnabled'], isTrue);
    expect(gateway.draft['sshEnabled'], isFalse);
    expect(gateway.draft['proxyHost'], 'proxy.local');
  });

  testWidgets('prueba de conexión muestra cada fase del diagnóstico', (
    tester,
  ) async {
    final gateway = ProbeGateway({
      'ok': false,
      'message': 'ERROR TLS: el servidor no admite TLS',
      'phase': 'tls',
      'steps': [
        {
          'phase': 'dns',
          'status': 'ok',
          'message': 'DNS OK (servidor): db.local → 10.0.0.5.',
          'ms': 3,
        },
        {
          'phase': 'tcp',
          'status': 'ok',
          'message': 'TCP OK: 10.0.0.5:5432 abierto.',
        },
        {
          'phase': 'tls',
          'status': 'error',
          'message': 'ERROR TLS: el servidor no admite TLS',
        },
        {'phase': 'auth', 'status': 'skipped', 'message': 'No alcanzada.'},
      ],
    });
    await open(tester, gateway);
    await fill(tester);
    await press(tester, 'Probar conexión');
    expect(find.text('La conexión falló'), findsOneWidget);
    expect(find.text('DNS · 3 ms'), findsOneWidget);
    expect(find.text('TCP OK: 10.0.0.5:5432 abierto.'), findsOneWidget);
    expect(find.text('ERROR TLS: el servidor no admite TLS'), findsOneWidget);
    expect(find.text('Autenticación'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();
    expect(find.text('Probar conexión'), findsOneWidget);
  });
  testWidgets('CA PEM solo se envía con modos que verifican', (tester) async {
    final gateway = ProbeGateway();
    await open(tester, gateway);
    await fill(tester);
    const pem = '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----';
    final field = find.widgetWithText(
      TextFormField,
      'Certificado CA del servidor (PEM, opcional)',
    );
    await reveal(tester, field);
    await tester.enterText(field, pem);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await press(tester, 'Guardar conexión');
    expect(gateway.draft['sslRootCert'], pem);

    await tester.pumpWidget(const SizedBox());
    final plain = ProbeGateway();
    await open(tester, plain);
    await fill(tester);
    await choose(
      tester,
      'verify-full: verificar certificado y nombre',
      'require: cifrar sin verificar',
    );
    expect(field, findsNothing);
    await press(tester, 'Guardar conexión');
    expect(plain.draft['sslRootCert'], '');
  });
}
