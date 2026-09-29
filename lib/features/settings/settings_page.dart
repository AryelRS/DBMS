import 'package:flutter/material.dart';
import '../../core/app_info.dart';
import '../../core/screen_protection.dart';
import '../../core/workspace.dart';
import 'ssh_page.dart';
import '../../core/widgets.dart';
import '../../notifications/notifications_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.workspace,
    required this.notifications,
    required this.themeMode,
    required this.onTheme,
  });
  final Workspace workspace;
  final NotificationsService notifications;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onTheme;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final version = installedVersionLabel();
  String notificationStatus =
      'Comprueba el estado o activa las notificaciones para este dispositivo.';
  bool busy = false;
  bool screenProtection = false;
  bool screenProtectionLoading = true;

  @override
  void initState() {
    super.initState();
    screenProtectionEnabled().then((value) {
      if (!mounted) return;
      setState(() {
        screenProtection = value;
        screenProtectionLoading = false;
      });
    });
  }

  Future<void> toggleScreenProtection(bool value) async {
    setState(() => screenProtection = value);
    final applied = await setScreenProtectionEnabled(value);
    if (mounted && applied != value) setState(() => screenProtection = applied);
  }

  Future<void> notificationAction(Future<String> Function() action) async {
    setState(() => busy = true);
    try {
      final result = await action();
      if (mounted) setState(() => notificationStatus = result);
    } catch (error) {
      if (mounted) setState(() => notificationStatus = error.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> clear(bool history) async {
    if (!await confirmAction(
      context,
      title: history ? 'Borrar historial' : 'Borrar consultas guardadas',
      message:
          'Se eliminarán los registros locales. Esta acción no modifica tus bases de datos.',
    )) {
      return;
    }
    if (history) {
      widget.workspace.history.clear();
    } else {
      widget.workspace.snippets.clear();
    }
    try {
      await widget.workspace.persist();
      if (mounted) showMessage(context, 'Registros locales eliminados.');
    } catch (error) {
      if (mounted) showMessage(context, error.toString());
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text('Ajustes', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 20),
      Card(
        child: ListTile(
          leading: const Icon(Icons.key_outlined),
          title: const Text('Saltos y claves SSH'),
          subtitle: const Text(
            'Administrar servidores intermedios y claves cifradas',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => SshPage(gateway: widget.workspace.gateway),
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Apariencia', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              DropdownButtonFormField<ThemeMode>(
                isExpanded: true,
                initialValue: widget.themeMode,
                decoration: const InputDecoration(
                  labelText: 'Tema de esta sesión',
                ),
                items: const [
                  DropdownMenuItem(
                    value: ThemeMode.system,
                    child: Text('Según el sistema'),
                  ),
                  DropdownMenuItem(
                    value: ThemeMode.light,
                    child: Text('Claro'),
                  ),
                  DropdownMenuItem(
                    value: ThemeMode.dark,
                    child: Text('Oscuro'),
                  ),
                ],
                onChanged: (value) => widget.onTheme(value!),
              ),
              const SizedBox(height: 12),
              const Text(
                'Interfaz en español. Navegación inferior en móvil y lateral en tablet.',
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Notificaciones',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'La recepción depende de la configuración del proveedor y de la conectividad del dispositivo.',
              ),
              const SizedBox(height: 12),
              Text(notificationStatus),
              const SizedBox(height: 12),
              if (busy) const LinearProgressIndicator(),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => notificationAction(widget.notifications.enable),
                    child: const Text('Activar'),
                  ),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () =>
                              notificationAction(widget.notifications.disable),
                    child: const Text('Desactivar'),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => notificationAction(widget.notifications.status),
                    child: const Text('Ver estado'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      Card(
        child: SwitchListTile(
          title: const Text('Proteger pantalla'),
          subtitle: const Text(
            'Oculta el contenido de la app en capturas de pantalla y en la vista de '
            'aplicaciones recientes. Desactivada por defecto.',
          ),
          value: screenProtection,
          onChanged: screenProtectionLoading ? null : toggleScreenProtection,
        ),
      ),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Datos del dispositivo',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Credenciales y espacio de consultas cifrados mediante Android Keystore. El historial puede contener información sensible escrita en SQL.',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => clear(true),
                    child: const Text('Borrar historial'),
                  ),
                  OutlinedButton(
                    onPressed: () => clear(false),
                    child: const Text('Borrar consultas guardadas'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 20),
      FutureBuilder<String?>(
        future: version,
        builder: (context, snapshot) => Text(
          'DBMS${snapshot.data == null ? '' : ' · ${snapshot.data}'}\n'
          'Conexiones directas, sin servidor intermediario.\n'
          'Consulta el documento de progreso del repositorio para conocer la paridad y las tareas pendientes.',
        ),
      ),
    ],
  );
}
