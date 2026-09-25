import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';
import '../../core/widgets.dart';
import '../settings/ssh_page.dart';
import 'connection_options.dart';
import 'connection_test_report.dart';

class ConnectionForm extends StatefulWidget {
  const ConnectionForm({super.key, required this.gateway, this.connection});
  final DatabaseGateway gateway;
  final Json? connection;
  @override
  State<ConnectionForm> createState() => _ConnectionFormState();
}

class _ConnectionFormState extends State<ConnectionForm> {
  final formKey = GlobalKey<FormState>();
  late final name = TextEditingController(
    text: widget.connection?['name'] as String? ?? '',
  );
  late final host = TextEditingController(
    text: widget.connection?['host'] as String? ?? '',
  );
  late final port = TextEditingController(
    text: '${widget.connection?['port'] ?? 5432}',
  );
  late final database = TextEditingController(
    text: widget.connection?['database'] as String? ?? '',
  );
  late final username = TextEditingController(
    text: widget.connection?['username'] as String? ?? '',
  );
  final password = TextEditingController();
  late final note = TextEditingController(
    text: widget.connection?['note'] as String? ?? '',
  );
  late String dbType = widget.connection?['dbType'] as String? ?? 'postgres';
  late bool readOnly = widget.connection?['readOnly'] as bool? ?? true;
  late bool production = widget.connection?['isProduction'] as bool? ?? false;
  late bool ssl = widget.connection?['ssl'] as bool? ?? true;
  // PostgreSQL y MySQL usan un modo explícito; `disable` equivale a TLS apagado.
  late String sslMode = normalizedSslMode(
    dbType,
    ssl,
    widget.connection?['sslMode'] as String?,
  );
  late bool sshEnabled = widget.connection?['sshEnabled'] == true;
  late bool proxyEnabled = widget.connection?['proxyEnabled'] == true;
  late final connectTimeout = TextEditingController(
    text: '${widget.connection?['connectTimeoutSecs'] ?? 15}',
  );
  String get connectionMode => sshEnabled
      ? 'ssh'
      : proxyEnabled
      ? 'proxy'
      : 'direct';
  bool get tlsEnabled =>
      sslModesFor(dbType) == null ? ssl : sslMode != 'disable';
  late String sshProfileId = widget.connection?['sshProfileId'] ?? '';
  late final proxyHost = TextEditingController(
    text: widget.connection?['proxyHost'] ?? '',
  );
  late final proxyPort = TextEditingController(
    text: '${widget.connection?['proxyPort'] ?? 8080}',
  );
  late final proxyUsername = TextEditingController(
    text: widget.connection?['proxyUsername'] ?? '',
  );
  final proxyPassword = TextEditingController();
  final connectionString = TextEditingController();
  late final sslRootCert = TextEditingController(
    text: widget.connection?['sslRootCert'] as String? ?? '',
  );
  bool get acceptsRootCert =>
      sslModesFor(dbType) != null && sslMode.startsWith('verify-');
  List<Json> sshProfiles = [];
  bool loadingProfiles = false;
  String? profileError;
  bool get hasUri =>
      connectionString.text.trim().isNotEmpty ||
      widget.connection?['hasConnectionString'] == true;
  bool get supportsUri =>
      ['mongodb', 'postgres', 'mysql', 'sqlserver'].contains(dbType);
  bool get hasLegacySsh =>
      widget.connection?['sshEnabled'] == true &&
      (widget.connection?['sshProfileId'] ?? '') == '' &&
      (widget.connection?['sshHost'] ?? '') != '';
  @override
  void initState() {
    super.initState();
    if (sshEnabled) loadProfiles();
  }

  Future<void> loadProfiles() async {
    setState(() {
      loadingProfiles = true;
      profileError = null;
    });
    try {
      final profiles = jsonList(await widget.gateway.call('listSshProfiles'));
      if (mounted) setState(() => sshProfiles = profiles);
    } catch (error) {
      if (mounted) setState(() => profileError = error.toString());
    } finally {
      if (mounted) setState(() => loadingProfiles = false);
    }
  }

  bool busy = false;
  @override
  void dispose() {
    for (final c in [
      name,
      host,
      port,
      database,
      username,
      password,
      note,
      proxyHost,
      proxyPort,
      proxyUsername,
      proxyPassword,
      connectionString,
      connectTimeout,
      sslRootCert,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Json draft() => {
    ...?widget.connection,
    'name': name.text.trim(),
    'host': host.text.trim(),
    'port': int.tryParse(port.text) ?? 0,
    'database': database.text.trim(),
    'username': username.text.trim(),
    'password': password.text,
    'note': note.text.trim(),
    'dbType': dbType,
    'readOnly': readOnly,
    'isProduction': production,
    'ssl': tlsEnabled,
    'sslMode': sslMode,
    'connectionMode': connectionMode,
    'connectTimeoutSecs': int.tryParse(connectTimeout.text) ?? 15,
    'sslRootCert': acceptsRootCert ? sslRootCert.text.trim() : '',
    'queryTimeoutSecs': widget.connection?['queryTimeoutSecs'] ?? 30,
    'keepaliveIntervalSecs': widget.connection?['keepaliveIntervalSecs'] ?? 0,
    'sshEnabled': sshEnabled,
    'sshProfileId': sshEnabled ? sshProfileId : '',
    'proxyEnabled': proxyEnabled,
    'proxyHost': proxyHost.text.trim(),
    'proxyPort': int.tryParse(proxyPort.text) ?? 8080,
    'proxyUsername': proxyUsername.text.trim(),
    'proxyPassword': proxyPassword.text,
    'connectionString': connectionString.text.trim(),
  };

  /// Prueba solo el salto SSH y el reenvío hacia servidor y puerto, sin abrir la base.
  Future<void> testTunnel() async {
    if (sshProfileId.isEmpty && !hasLegacySsh) {
      showMessage(context, 'Selecciona un salto SSH.');
      return;
    }
    setState(() => busy = true);
    try {
      // La base no interviene: su contraseña y la cadena URI no salen de la interfaz.
      final result = jsonMap(
        await widget.gateway.call('testSshTunnel', {
          'connection': {...draft(), 'password': '', 'connectionString': ''},
        }),
      );
      if (mounted) {
        unawaited(
          showConnectionTestReport(
            context,
            result,
            okTitle: 'Túnel SSH establecido',
            errorTitle: 'El túnel SSH falló',
          ),
        );
      }
    } catch (failure) {
      if (mounted) showMessage(context, failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit(bool test) async {
    if (!formKey.currentState!.validate()) return;
    if (hasUri && (sshEnabled || proxyEnabled)) {
      showMessage(
        context,
        'Las cadenas URI/JDBC no se combinan con túneles SSH o HTTP. Usa servidor y puerto.',
      );
      return;
    }
    if (sshEnabled && production) {
      final matches = sshProfiles.where(
        (profile) => profile['id'] == sshProfileId,
      );
      final fingerprint = sshProfileId.isEmpty && hasLegacySsh
          ? (widget.connection?['sshHostKeyFingerprint'] as String?)
          : (matches.isEmpty
                ? null
                : matches.first['hostKeyFingerprint'] as String?);
      if (sshFingerprintError(fingerprint) != null) {
        showMessage(
          context,
          'Producción requiere un salto con la huella SHA256 del servidor verificada.',
        );
        return;
      }
    }
    setState(() => busy = true);
    try {
      final response = await widget.gateway.call(
        test ? 'testConnection' : 'saveConnection',
        {'connection': draft()},
      );
      if (!mounted) return;
      if (test && response is Map && response['steps'] is List) {
        // Sin await: el formulario deja de estar ocupado mientras se lee el informe.
        unawaited(showConnectionTestReport(context, jsonMap(response)));
      } else if (test) {
        showMessage(
          context,
          response is Map
              ? '${response['message'] ?? 'Conexión establecida'}'
              : 'Conexión establecida',
        );
      } else {
        password.clear();
        proxyPassword.clear();
        connectionString.clear();
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) showMessage(context, error.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void changeEngine(String value) {
    final tlsOn = tlsEnabled;
    final legacy = sslMode == 'require' ? 'required' : sslMode;
    dbType = value;
    port.text = '${databasePorts[value]}';
    if (sslModesFor(value) != null) {
      sslMode = normalizedSslMode(value, tlsOn, legacy);
    } else {
      ssl = tlsOn;
      sslMode = ['verify-full', 'verify-ca', 'required'].contains(legacy)
          ? legacy
          : 'verify-full';
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.connection == null ? 'Nueva conexión' : 'Editar conexión',
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Form(
          key: formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Conecta tu base de datos',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Las contraseñas se guardan cifradas con Android Keystore. La conexión se realiza desde este dispositivo.',
                ),
                const SizedBox(height: 24),
                TextFormField(
                  controller: name,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'Nombre de la conexión',
                  ),
                  validator: requiredValue,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: dbType,
                  decoration: const InputDecoration(labelText: 'Motor'),
                  items: databaseTypes.entries
                      .map(
                        (entry) => DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: busy
                      ? null
                      : (value) => setState(() => changeEngine(value!)),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final hostname = TextFormField(
                      controller: host,
                      enabled: !busy,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Servidor',
                        hintText: 'db.ejemplo.com',
                      ),
                      validator: (value) =>
                          hasUri ? null : requiredValue(value),
                    );
                    final portField = TextFormField(
                      controller: port,
                      enabled: !busy,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Puerto'),
                      validator: (value) {
                        final number = int.tryParse(value ?? '');
                        return number == null || number < 1 || number > 65535
                            ? 'Puerto entre 1 y 65535'
                            : null;
                      },
                    );
                    return constraints.maxWidth < 450
                        ? Column(
                            children: [
                              hostname,
                              const SizedBox(height: 16),
                              portField,
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: hostname),
                              const SizedBox(width: 16),
                              Expanded(child: portField),
                            ],
                          );
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: database,
                  enabled: !busy,
                  decoration: InputDecoration(
                    labelText: dbType == 'redis'
                        ? 'Índice de base (0 por defecto)'
                        : 'Base de datos (opcional)',
                  ),
                  validator: (value) =>
                      dbType == 'redis' &&
                          value!.isNotEmpty &&
                          (int.tryParse(value) == null || int.parse(value) < 0)
                      ? 'Escribe un índice entero no negativo'
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: username,
                  enabled: !busy,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Usuario (opcional)',
                  ),
                ),
                const SizedBox(height: 16),
                SecretField(
                  controller: password,
                  enabled: !busy,
                  label: 'Contraseña',
                  saved: widget.connection?['hasPassword'] == true,
                ),
                if (supportsUri) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: connectionString,
                    enabled: !busy,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: dbType == 'mongodb'
                          ? 'URI MongoDB (opcional)'
                          : 'Cadena JDBC (opcional)',
                      helperMaxLines: 4,
                      helperText:
                          widget.connection?['hasConnectionString'] == true
                          ? 'Vacía conserva la cadena cifrada guardada. La cadena tiene prioridad sobre servidor y puerto.'
                          : 'Se guarda cifrada. Tiene prioridad sobre servidor y puerto; no admite túneles SSH/HTTP.',
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) return null;
                      final raw = value.trim();
                      final prefixes = dbType == 'mongodb'
                          ? ['mongodb://', 'mongodb+srv://']
                          : dbType == 'postgres'
                          ? ['jdbc:postgresql:']
                          : dbType == 'mysql'
                          ? ['jdbc:mariadb:', 'jdbc:mysql:']
                          : ['jdbc:jtds:sqlserver:'];
                      return prefixes.any(raw.startsWith)
                          ? null
                          : 'El prefijo no corresponde al motor seleccionado.';
                    },
                  ),
                ],
                const SizedBox(height: 16),
                TextFormField(
                  controller: note,
                  enabled: !busy,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Nota (opcional)',
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Protección de la conexión',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Solo lectura'),
                  subtitle: const Text(
                    'Bloquea operaciones que modifican los datos.',
                  ),
                  value: readOnly,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => readOnly = value),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Entorno de producción'),
                  subtitle: const Text(
                    'Exige escribir el nombre antes de realizar cambios.',
                  ),
                  value: production,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => production = value),
                ),
                const SizedBox(height: 16),
                Text(
                  'Red y cifrado',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: connectTimeout,
                  enabled: !busy,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Tiempo de espera de conexión (segundos)',
                  ),
                  validator: (value) {
                    final number = int.tryParse(value ?? '');
                    return number == null || number < 1 || number > 300
                        ? 'Entre 1 y 300 segundos'
                        : null;
                  },
                ),
                const SizedBox(height: 16),
                if (sslModesFor(dbType) case final modes?)
                  DropdownButtonFormField<String>(
                    key: ValueKey('ssl-$dbType'),
                    isExpanded: true,
                    initialValue: sslMode,
                    decoration: InputDecoration(
                      labelText: 'Modo TLS/SSL',
                      helperMaxLines: 4,
                      helperText: sshEnabled && sslMode == 'disable'
                          ? sshWithoutTls
                          : modes
                                .firstWhere((mode) => mode.value == sslMode)
                                .description,
                    ),
                    items: [
                      for (final mode in modes)
                        DropdownMenuItem(
                          value: mode.value,
                          child: Text(
                            mode.label,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => sslMode = value!),
                  )
                else ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Cifrado TLS'),
                    subtitle: sshEnabled && !ssl
                        ? const Text(sshWithoutTls)
                        : null,
                    value: ssl,
                    onChanged: busy
                        ? null
                        : (value) => setState(() => ssl = value),
                  ),
                  if (ssl)
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: sslMode,
                      decoration: const InputDecoration(
                        labelText: 'Verificación del certificado',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'verify-full',
                          child: Text('Certificado y servidor'),
                        ),
                        DropdownMenuItem(
                          value: 'verify-ca',
                          child: Text('Autoridad certificadora'),
                        ),
                        DropdownMenuItem(
                          value: 'required',
                          child: Text('Solo cifrado (sin verificar identidad)'),
                        ),
                      ],
                      onChanged: busy
                          ? null
                          : (value) => setState(() => sslMode = value!),
                    ),
                ],
                if (acceptsRootCert) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: sslRootCert,
                    enabled: !busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    minLines: 2,
                    maxLines: 6,
                    style: const TextStyle(fontFamily: 'monospace'),
                    decoration: const InputDecoration(
                      labelText: 'Certificado CA del servidor (PEM, opcional)',
                      helperMaxLines: 3,
                      helperText:
                          'Para servidores con CA privada o autofirmada. Si lo indicas, es la única autoridad aceptada; vacío usa las CA de Android.',
                    ),
                    validator: (value) {
                      final pem = value?.trim() ?? '';
                      return pem.isEmpty ||
                              pem.startsWith('-----BEGIN CERTIFICATE-----')
                          ? null
                          : 'Pega un certificado PEM (-----BEGIN CERTIFICATE-----).';
                    },
                  ),
                ],
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  key: ValueKey('modo-$connectionMode'),
                  isExpanded: true,
                  initialValue: connectionMode,
                  decoration: InputDecoration(
                    labelText: 'Método de conexión',
                    helperMaxLines: 3,
                    helperText: switch (connectionMode) {
                      'ssh' =>
                        'La base se alcanza desde el servidor SSH; indica arriba su host y puerto tal como los ve ese servidor.',
                      'proxy' =>
                        'El proxy HTTP abre un túnel CONNECT hacia el servidor y puerto indicados.',
                      _ =>
                        'TCP directo desde este dispositivo, por Internet o red local.',
                    },
                  ),
                  items: [
                    for (final mode in connectionModes.entries)
                      DropdownMenuItem(
                        value: mode.key,
                        child: Text(mode.value),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) {
                          setState(() {
                            sshEnabled = value == 'ssh';
                            proxyEnabled = value == 'proxy';
                          });
                          if (value == 'ssh') loadProfiles();
                        },
                ),
                if (sshEnabled) ...[
                  const SizedBox(height: 16),
                  if (loadingProfiles) const LinearProgressIndicator(),
                  if (profileError != null) Text(profileError!),
                  DropdownButtonFormField<String>(
                    key: ValueKey('ssh-$sshProfileId-${sshProfiles.length}'),
                    isExpanded: true,
                    initialValue:
                        sshProfiles.any(
                          (profile) => profile['id'] == sshProfileId,
                        )
                        ? sshProfileId
                        : '',
                    decoration: const InputDecoration(
                      labelText: 'Salto SSH guardado',
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(
                          hasLegacySsh
                              ? 'Conservar SSH de esta conexión'
                              : 'Selecciona un salto',
                        ),
                      ),
                      ...sshProfiles.map(
                        (profile) => DropdownMenuItem(
                          value: profile['id'] as String,
                          child: Text(
                            '${profile['name']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    validator: (value) =>
                        (value == null || value.isEmpty) && !hasLegacySsh
                        ? 'Selecciona un salto SSH.'
                        : null,
                    onChanged: busy || loadingProfiles
                        ? null
                        : (value) => setState(() => sshProfileId = value!),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Producción requiere la huella SHA256 del servidor. La conexión referencia el salto sin copiar sus credenciales.',
                  ),
                  Wrap(
                    spacing: 12,
                    children: [
                      TextButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        SshPage(gateway: widget.gateway),
                                  ),
                                );
                                if (mounted) await loadProfiles();
                              },
                        icon: const Icon(Icons.key_outlined),
                        label: const Text('Administrar saltos y claves'),
                      ),
                      TextButton.icon(
                        onPressed: busy || loadingProfiles ? null : testTunnel,
                        icon: const Icon(Icons.wifi_tethering),
                        label: const Text('Probar túnel SSH'),
                      ),
                    ],
                  ),
                ],
                if (sshEnabled)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Llegar al servidor SSH mediante proxy HTTP',
                    ),
                    value: proxyEnabled,
                    onChanged: busy
                        ? null
                        : (value) => setState(() => proxyEnabled = value),
                  ),
                if (proxyEnabled) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'El proxy debe admitir CONNECT. El proxy por sí solo no cifra la conexión; utiliza TLS en redes no confiables.',
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: proxyHost,
                    enabled: !busy,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Servidor del proxy',
                    ),
                    validator: requiredValue,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: proxyPort,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Puerto del proxy',
                    ),
                    validator: (value) {
                      final number = int.tryParse(value ?? '');
                      return number == null || number < 1 || number > 65535
                          ? 'Puerto entre 1 y 65535'
                          : null;
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: proxyUsername,
                    enabled: !busy,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Usuario del proxy (opcional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  SecretField(
                    controller: proxyPassword,
                    enabled: !busy,
                    label: 'Contraseña del proxy',
                    saved: widget.connection?['hasProxyPassword'] == true,
                  ),
                ],
                const SizedBox(height: 24),
                if (busy) const LinearProgressIndicator(),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => submit(true),
                      icon: const Icon(Icons.wifi_tethering),
                      label: const Text('Probar conexión'),
                    ),
                    FilledButton.icon(
                      onPressed: busy ? null : () => submit(false),
                      icon: const Icon(Icons.check),
                      label: const Text('Guardar conexión'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  String? requiredValue(String? value) => value == null || value.trim().isEmpty
      ? 'Este campo es obligatorio'
      : null;
}
