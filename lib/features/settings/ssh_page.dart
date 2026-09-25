import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database_gateway.dart';
import '../../core/widgets.dart';
import '../connections/connection_test_report.dart';

/// Solo recibe resúmenes; las claves importadas permanecen en Android.
class SshPage extends StatefulWidget {
  const SshPage({super.key, required this.gateway});
  final DatabaseGateway gateway;
  @override
  State<SshPage> createState() => _SshPageState();
}

class _SshPageState extends State<SshPage> {
  List<Json> profiles = [], keys = [];
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await Future.wait([
        widget.gateway.call('listSshProfiles'),
        widget.gateway.call('listSshKeys'),
      ]);
      if (mounted) {
        setState(() {
          profiles = jsonList(result[0]);
          keys = jsonList(result[1]);
        });
      }
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> edit(bool profile, [Json? value]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => profile
            ? SshProfileForm(
                gateway: widget.gateway,
                profile: value,
                keys: keys,
              )
            : SshKeyForm(gateway: widget.gateway, sshKey: value),
      ),
    );
    if (saved == true && mounted) await load();
  }

  Future<void> remove(bool profile, Json value) async {
    if (!await confirmAction(
      context,
      title: profile ? 'Eliminar salto SSH' : 'Eliminar clave SSH',
      message:
          'Se eliminará «${value['name']}» del dispositivo. No se puede eliminar mientras esté en uso.',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => loading = true);
    try {
      await widget.gateway.call(profile ? 'deleteSshProfile' : 'deleteSshKey', {
        'id': value['id'],
      });
      if (mounted) await load();
    } catch (failure) {
      if (mounted) {
        setState(() => loading = false);
        showMessage(context, failure.toString());
      }
    }
  }

  Future<void> generate() async {
    final created = await showDialog<Json>(
      context: context,
      builder: (_) => SshKeyGenerateDialog(gateway: widget.gateway),
    );
    if (created == null || !mounted) return;
    await load();
    if (mounted) await showPublicKey(created);
  }

  Future<void> showPublicKey(Json key) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Clave pública de «${key['name']}»'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Añade esta clave a ~/.ssh/authorized_keys del usuario en el servidor, o usa «Instalar en servidor». La línea «solo túnel» impide abrir una terminal o ejecutar órdenes con esta clave.',
          ),
          const SizedBox(height: 12),
          SelectableText(
            '${key['publicKey']}',
            style: const TextStyle(fontFamily: 'monospace'),
          ),
          const SizedBox(height: 8),
          Text('Huella: ${key['fingerprint']}'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => copyText(key['publicKey'], 'Clave pública copiada.'),
          child: const Text('Copiar clave pública'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );

  Future<void> copyText(Object? text, String message) async {
    await Clipboard.setData(ClipboardData(text: '$text'));
    if (mounted) showMessage(context, message);
  }

  /// Instala o retira la clave con un salto de contraseña y huella fijada.
  Future<void> installKey(Json key, {required bool remove}) async {
    final eligible = profiles
        .where(
          (profile) =>
              profile['authMethod'] == 'password' &&
              '${profile['hostKeyFingerprint'] ?? ''}'.isNotEmpty,
        )
        .toList();
    if (eligible.isEmpty) {
      showMessage(
        context,
        'Necesitas un salto con contraseña y huella SHA256 fijada para acceder al servidor.',
      );
      return;
    }
    final profile = await showDialog<Json>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(remove ? 'Retirar del servidor' : 'Instalar en servidor'),
        children: [
          for (final profile in eligible)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, profile),
              child: Text(
                '${profile['name']} · ${profile['username']}@${profile['host']}',
              ),
            ),
        ],
      ),
    );
    if (profile == null || !mounted) return;
    if (!await confirmAction(
      context,
      title: remove ? 'Retirar clave' : 'Instalar clave',
      message: remove
          ? 'Se eliminará «${key['name']}» de ~/.ssh/authorized_keys de ${profile['username']}@${profile['host']}.'
          : 'Se añadirá «${key['name']}» a ~/.ssh/authorized_keys de ${profile['username']}@${profile['host']} con restricción a túneles (restrict,port-forwarding). La contraseña del salto se usa una sola vez y no sale del dispositivo.',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => loading = true);
    try {
      final result = await widget.gateway.call('installSshPublicKey', {
        'keyId': key['id'],
        'profileId': profile['id'],
        'remove': remove,
      });
      if (mounted) showMessage(context, '${jsonMap(result)['message']}');
    } catch (failure) {
      if (mounted) showMessage(context, failure.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  List<Widget> keyActions(Json value) => [
    if ('${value['publicKey'] ?? ''}'.isNotEmpty) ...[
      TextButton(
        onPressed: () => copyText(value['publicKey'], 'Clave pública copiada.'),
        child: const Text('Copiar clave pública'),
      ),
      TextButton(
        onPressed: () => copyText(
          value['authorizedKeysLine'],
          'Línea para authorized_keys copiada (solo túnel).',
        ),
        child: const Text('Copiar línea solo túnel'),
      ),
      TextButton(
        onPressed: loading ? null : () => installKey(value, remove: false),
        child: const Text('Instalar en servidor'),
      ),
      TextButton(
        onPressed: loading ? null : () => installKey(value, remove: true),
        child: const Text('Retirar del servidor'),
      ),
    ],
  ];

  Widget section(bool profile, List<Json> values) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            profile ? 'Saltos SSH' : 'Biblioteca de claves',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              if (!profile)
                FilledButton.icon(
                  onPressed: loading ? null : generate,
                  icon: const Icon(Icons.vpn_key_outlined),
                  label: const Text('Generar clave'),
                ),
              (profile ? FilledButton.icon : OutlinedButton.icon)(
                onPressed: loading ? null : () => edit(profile),
                icon: Icon(profile ? Icons.add : Icons.file_open_outlined),
                label: Text(profile ? 'Añadir salto' : 'Importar clave'),
              ),
            ],
          ),
          if (values.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                profile
                    ? 'Todavía no hay saltos guardados.'
                    : 'Todavía no hay claves. Genera una en el dispositivo o importa un archivo.',
              ),
            ),
          for (final value in values)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${value['name']}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  SelectableText(
                    profile
                        ? '${value['username']}@${value['host']}:${value['port']}\n${value['authMethod'] == 'private-key' ? 'Clave: ${value['keyName']}' : 'Contraseña cifrada'}\nHuella: ${value['hostKeyFingerprint']}'
                        : '${value['keyType']} · ${value['generated'] == true ? 'generada en el dispositivo' : 'importada'} · ${value['usageCount'] ?? 0} saltos\n${value['fingerprint']}',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (!profile) ...keyActions(value),
                      TextButton(
                        onPressed: loading ? null : () => edit(profile, value),
                        child: Text('Editar ${value['name']}'),
                      ),
                      TextButton(
                        onPressed: loading
                            ? null
                            : () => remove(profile, value),
                        child: Text('Eliminar ${value['name']}'),
                      ),
                    ],
                  ),
                  const Divider(),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Saltos y claves SSH'),
      actions: [
        IconButton(
          tooltip: 'Actualizar',
          onPressed: loading ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Las claves y contraseñas se cifran en el dispositivo. Comprueba la huella del servidor con su administrador antes de guardar un salto.',
            ),
            if (loading) const LinearProgressIndicator(),
            if (error != null)
              Padding(padding: const EdgeInsets.all(16), child: Text(error!)),
            section(true, profiles),
            section(false, keys),
          ],
        ),
      ),
    ),
  );
}

String? _required(String? value) =>
    value == null || value.trim().isEmpty ? 'Este campo es obligatorio' : null;
String? sshFingerprintError(String? value) =>
    RegExp(r'^SHA256:[A-Za-z0-9+/]{43}=?$').hasMatch(value?.trim() ?? '')
    ? null
    : 'Indica la huella SHA256 completa del servidor.';

class SshProfileForm extends StatefulWidget {
  const SshProfileForm({
    super.key,
    required this.gateway,
    required this.keys,
    this.profile,
  });
  final DatabaseGateway gateway;
  final List<Json> keys;
  final Json? profile;
  @override
  State<SshProfileForm> createState() => _SshProfileFormState();
}

class _SshProfileFormState extends State<SshProfileForm> {
  final formKey = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.profile?['name'] ?? '');
  late final host = TextEditingController(text: widget.profile?['host'] ?? '');
  late final port = TextEditingController(
    text: '${widget.profile?['port'] ?? 22}',
  );
  late final username = TextEditingController(
    text: widget.profile?['username'] ?? '',
  );
  late final fingerprint = TextEditingController(
    text: widget.profile?['hostKeyFingerprint'] ?? '',
  );
  final password = TextEditingController();
  late String method = widget.profile?['authMethod'] ?? 'password';
  late String keyId = widget.profile?['keyId'] ?? '';
  bool busy = false;
  @override
  void dispose() {
    for (final controller in [
      name,
      host,
      port,
      username,
      fingerprint,
      password,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Json draft() => {
    if (widget.profile != null) 'id': widget.profile!['id'],
    'name': name.text.trim(),
    'host': host.text.trim(),
    'port': int.parse(port.text),
    'username': username.text.trim(),
    'hostKeyFingerprint': fingerprint.text.trim(),
    'authMethod': method,
    'keyId': method == 'private-key' ? keyId : '',
    'password': method == 'password' ? password.text : '',
  };

  /// Prueba solo el salto con los valores del formulario, sin guardarlo.
  Future<void> test() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      final result = jsonMap(
        await widget.gateway.call('testSshTunnel', {'profile': draft()}),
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

  Future<void> save() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await widget.gateway.call('saveSshProfile', {'profile': draft()});
      password.clear();
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) showMessage(context, failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(
    TextEditingController controller,
    String label, {
    bool secret = false,
    String? helper,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: controller,
      enabled: !busy,
      obscureText: secret,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
      ),
      validator: validator ?? _required,
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.profile == null ? 'Añadir salto SSH' : 'Editar salto SSH',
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
                field(name, 'Nombre del salto'),
                field(host, 'Servidor SSH'),
                field(
                  port,
                  'Puerto SSH',
                  validator: (value) {
                    final number = int.tryParse(value ?? '');
                    return number == null || number < 1 || number > 65535
                        ? 'Puerto entre 1 y 65535'
                        : null;
                  },
                ),
                field(username, 'Usuario SSH'),
                field(
                  fingerprint,
                  'Huella SHA256 del servidor',
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? null
                      : sshFingerprintError(value),
                  helper:
                      'Sin huella no se verifica la identidad del servidor. Obligatoria para producción; obténla por un canal de confianza.',
                ),
                DropdownButtonFormField<String>(
                  initialValue: method,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Autenticación SSH',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'password',
                      child: Text('Contraseña'),
                    ),
                    DropdownMenuItem(
                      value: 'private-key',
                      child: Text('Clave privada'),
                    ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => setState(() {
                          method = value!;
                          password.clear();
                        }),
                ),
                const SizedBox(height: 16),
                if (method == 'password')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: SecretField(
                      controller: password,
                      enabled: !busy,
                      label: 'Contraseña SSH',
                      saved: widget.profile?['hasPassword'] == true,
                      required: true,
                    ),
                  )
                else
                  DropdownButtonFormField<String>(
                    initialValue: widget.keys.any((key) => key['id'] == keyId)
                        ? keyId
                        : '',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Clave SSH guardada',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Selecciona una clave'),
                      ),
                      ...widget.keys.map(
                        (key) => DropdownMenuItem(
                          value: key['id'] as String,
                          child: Text(
                            '${key['name']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    validator: (value) => value == null || value.isEmpty
                        ? 'Importa y selecciona una clave SSH.'
                        : null,
                    onChanged: busy
                        ? null
                        : (value) => setState(() => keyId = value!),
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
                      onPressed: busy ? null : test,
                      icon: const Icon(Icons.wifi_tethering),
                      label: const Text('Probar túnel'),
                    ),
                    FilledButton.icon(
                      onPressed: busy ? null : save,
                      icon: const Icon(Icons.check),
                      label: const Text('Guardar salto'),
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
}

class SshKeyForm extends StatefulWidget {
  const SshKeyForm({super.key, required this.gateway, this.sshKey});
  final DatabaseGateway gateway;
  final Json? sshKey;
  @override
  State<SshKeyForm> createState() => _SshKeyFormState();
}

class _SshKeyFormState extends State<SshKeyForm> {
  final formKey = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.sshKey?['name'] ?? '');
  final passphrase = TextEditingController();
  bool busy = false;
  @override
  void dispose() {
    name.dispose();
    passphrase.dispose();
    super.dispose();
  }

  Future<void> save(bool import) async {
    if (!formKey.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await widget.gateway.call(
        import ? 'importSshKeyFile' : 'saveSshKey',
        import
            ? {
                if (widget.sshKey != null) 'id': widget.sshKey!['id'],
                'name': name.text.trim(),
                'passphrase': passphrase.text,
              }
            : {
                'key': {
                  'id': widget.sshKey!['id'],
                  'name': name.text.trim(),
                  'privateKeyPassphrase': passphrase.text,
                },
              },
      );
      passphrase.clear();
      if (mounted) Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) showMessage(context, failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.sshKey == null ? 'Importar clave SSH' : 'Editar clave SSH',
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
                const Text(
                  'Selecciona un archivo OpenSSH o PEM de hasta 256 KB. Android lo almacena cifrado sin devolver su contenido a la interfaz.',
                ),
                const SizedBox(height: 24),
                TextFormField(
                  controller: name,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'Nombre de la clave',
                  ),
                  validator: _required,
                ),
                const SizedBox(height: 16),
                SecretField(
                  controller: passphrase,
                  enabled: !busy,
                  label: 'Frase de paso',
                  saved: widget.sshKey?['hasPassphrase'] == true,
                  helper: widget.sshKey == null
                      ? 'Si el archivo está cifrado, introduce su frase de paso.'
                      : 'Vacía conserva la frase guardada al editar. Al reemplazar el archivo, introduce la frase del nuevo archivo.',
                ),
                const SizedBox(height: 24),
                if (busy) const LinearProgressIndicator(),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton.icon(
                      onPressed: busy ? null : () => save(true),
                      icon: const Icon(Icons.file_open_outlined),
                      label: Text(
                        widget.sshKey == null
                            ? 'Seleccionar archivo e importar'
                            : 'Reemplazar desde archivo',
                      ),
                    ),
                    if (widget.sshKey != null)
                      OutlinedButton(
                        onPressed: busy ? null : () => save(false),
                        child: const Text('Guardar cambios'),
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
}

/// Genera el par en Android. La clave privada nunca llega a Flutter.
class SshKeyGenerateDialog extends StatefulWidget {
  const SshKeyGenerateDialog({super.key, required this.gateway});
  final DatabaseGateway gateway;
  @override
  State<SshKeyGenerateDialog> createState() => _SshKeyGenerateDialogState();
}

class _SshKeyGenerateDialogState extends State<SshKeyGenerateDialog> {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController();
  String algorithm = 'ed25519';
  bool busy = false;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> generate() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      final created = jsonMap(
        await widget.gateway.call('generateSshKey', {
          'name': name.text.trim(),
          'algorithm': algorithm,
        }),
      );
      if (mounted) Navigator.pop(context, created);
    } catch (failure) {
      if (mounted) {
        setState(() => busy = false);
        showMessage(context, failure.toString());
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Generar clave SSH'),
    scrollable: true,
    content: Form(
      key: formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'La clave privada se crea y se guarda cifrada con Android Keystore en este dispositivo y no se puede exportar ni copiar. Si desinstalas la app o borras sus datos se pierde: conserva otro acceso al servidor.',
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: name,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Nombre de la clave'),
            validator: _required,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: algorithm,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Algoritmo'),
            items: const [
              DropdownMenuItem(
                value: 'ed25519',
                child: Text('Ed25519 (recomendado)'),
              ),
              DropdownMenuItem(
                value: 'rsa',
                child: Text('RSA 3072 (servidores antiguos)'),
              ),
            ],
            onChanged: busy
                ? null
                : (value) => setState(() => algorithm = value!),
          ),
          if (busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: busy ? null : generate,
        child: const Text('Generar'),
      ),
    ],
  );
}
