import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';
import '../../core/widgets.dart';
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
  late final connectTimeout = TextEditingController(
    text: '${widget.connection?['connectTimeoutSecs'] ?? 15}',
  );
  late final sslRootCert = TextEditingController(
    text: widget.connection?['sslRootCert'] as String? ?? '',
  );
  bool get tlsEnabled =>
      sslModesFor(dbType) == null ? ssl : sslMode != 'disable';
  bool get acceptsRootCert =>
      sslModesFor(dbType) != null && sslMode.startsWith('verify-');
  bool busy = false;
  bool obscure = true;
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
    'port': int.parse(port.text),
    'database': database.text.trim(),
    'username': username.text.trim(),
    'password': password.text,
    'note': note.text.trim(),
    'dbType': dbType,
    'readOnly': readOnly,
    'isProduction': production,
    'ssl': tlsEnabled,
    'sslMode': sslMode,
    'connectTimeoutSecs': int.tryParse(connectTimeout.text) ?? 15,
    'sslRootCert': acceptsRootCert ? sslRootCert.text.trim() : '',
    'queryTimeoutSecs': widget.connection?['queryTimeoutSecs'] ?? 30,
    'keepaliveIntervalSecs': widget.connection?['keepaliveIntervalSecs'] ?? 0,
    'sshEnabled': widget.connection?['sshEnabled'] ?? false,
    'proxyEnabled': widget.connection?['proxyEnabled'] ?? false,
    'connectionString': '',
  };
  Future<void> submit(bool test) async {
    if (!formKey.currentState!.validate()) return;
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
          // Column construye todos los campos: la validación no omite los que están fuera de pantalla.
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
                      validator: requiredValue,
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
                TextFormField(
                  controller: password,
                  enabled: !busy,
                  obscureText: obscure,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Contraseña',
                    helperText: widget.connection?['hasPassword'] == true
                        ? 'Déjala vacía para conservar la contraseña guardada.'
                        : null,
                    suffixIcon: IconButton(
                      tooltip: obscure
                          ? 'Mostrar contraseña'
                          : 'Ocultar contraseña',
                      onPressed: () => setState(() => obscure = !obscure),
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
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
                      helperText: modes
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
                const Text(
                  'La edición de túneles SSH, proxies y cadenas URI se incorporará en una fase posterior.',
                ),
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
