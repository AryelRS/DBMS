import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';
import '../../core/widgets.dart';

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
          FilledButton.icon(
            onPressed: loading ? null : () => edit(profile),
            icon: Icon(profile ? Icons.add : Icons.file_open_outlined),
            label: Text(profile ? 'Añadir salto' : 'Importar clave'),
          ),
          if (values.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                profile
                    ? 'Todavía no hay saltos guardados.'
                    : 'Todavía no hay claves importadas.',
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
                        : '${value['keyType']} · ${value['usageCount'] ?? 0} saltos\n${value['fingerprint']}',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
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

  Future<void> save() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await widget.gateway.call('saveSshProfile', {
        'profile': {
          if (widget.profile != null) 'id': widget.profile!['id'],
          'name': name.text.trim(),
          'host': host.text.trim(),
          'port': int.parse(port.text),
          'username': username.text.trim(),
          'hostKeyFingerprint': fingerprint.text.trim(),
          'authMethod': method,
          'keyId': method == 'private-key' ? keyId : '',
          'password': method == 'password' ? password.text : '',
        },
      });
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
                  field(
                    password,
                    'Contraseña SSH',
                    secret: true,
                    helper: widget.profile?['hasPassword'] == true
                        ? 'Vacía conserva la contraseña guardada.'
                        : null,
                    validator: (value) => widget.profile?['hasPassword'] == true
                        ? null
                        : _required(value),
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
                FilledButton(
                  onPressed: busy ? null : save,
                  child: const Text('Guardar salto'),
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
                TextFormField(
                  controller: passphrase,
                  enabled: !busy,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Frase de paso',
                    helperMaxLines: 4,
                    helperText: widget.sshKey == null
                        ? 'Si el archivo está cifrado, introduce su frase de paso.'
                        : 'Vacía conserva la frase guardada al editar. Al reemplazar el archivo, introduce la frase del nuevo archivo.',
                  ),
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
