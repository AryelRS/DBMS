import 'package:flutter/material.dart';

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 24), action!],
          ],
        ),
      ),
    ),
  );
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String? connectionName,
}) async {
  final controller = TextEditingController();
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message),
            if (connectionName != null) ...[
              const SizedBox(height: 16),
              Text(
                'Escribe «$connectionName» para confirmar la conexión de producción.',
              ),
              TextField(
                controller: controller,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Nombre de la conexión',
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed:
                connectionName == null || controller.text == connectionName
                ? () => Navigator.pop(context, true)
                : null,
            child: const Text('Confirmar'),
          ),
        ],
      ),
    ),
  );
  // El diálogo conserva el controlador hasta terminar su animación de salida.
  await Future<void>.delayed(const Duration(milliseconds: 250));
  controller.dispose();
  return result ?? false;
}

/// Confirmación de confianza en el primer uso (TOFU) para un salto SSH sin huella
/// fijada (S6). El motor no continúa la conexión hasta que se confirma o se
/// rechaza aquí: rechazarla no conecta; confirmarla la guarda y reintenta.
Future<bool> confirmSshHostKey(
  BuildContext context, {
  required String fingerprint,
  required String hopName,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Text('Confirma la huella del servidor SSH'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$hopName no tiene una huella SHA256 guardada. Compruébala con quien '
            'administra el servidor antes de confirmar: si no coincide, la '
            'conexión podría estar dirigiéndose a un servidor suplantado.',
          ),
          const SizedBox(height: 16),
          SelectableText(
            fingerprint,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Rechazar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Confirmar y guardar'),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Campo para contraseñas y frases de paso.
///
/// Siempre está ofuscado y no ofrece «Mostrar»: Flutter desactiva copiar y
/// cortar en texto ofuscado y el menú solo permite pegar. Un secreto guardado
/// nunca vuelve de Android: se representa con puntos y se reemplaza al escribir
/// otro. Vacío conserva el valor cifrado.
class SecretField extends StatelessWidget {
  const SecretField({
    super.key,
    required this.controller,
    required this.label,
    this.saved = false,
    this.enabled = true,
    this.required = false,
    this.helper,
  });
  final TextEditingController controller;
  final String label;
  final bool saved;
  final bool enabled;
  final bool required;
  final String? helper;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    enabled: enabled,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    contextMenuBuilder: (context, state) =>
        AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: state.contextMenuButtonItems
              .where(
                (item) =>
                    item.type == ContextMenuButtonType.paste ||
                    item.type == ContextMenuButtonType.selectAll,
              )
              .toList(),
        ),
    decoration: InputDecoration(
      labelText: label,
      hintText: saved ? '••••••••' : null,
      floatingLabelBehavior: saved ? FloatingLabelBehavior.always : null,
      suffixIcon: saved
          ? const Icon(Icons.lock_outline, semanticLabel: 'Guardada y cifrada')
          : null,
      helperMaxLines: 3,
      helperText:
          helper ??
          (saved
              ? 'Guardada cifrada en este dispositivo; no se muestra ni se puede copiar. Escribe otra para reemplazarla.'
              : null),
    ),
    validator: required && !saved
        ? (value) => value == null || value.isEmpty
              ? 'Este campo es obligatorio'
              : null
        : null,
  );
}
