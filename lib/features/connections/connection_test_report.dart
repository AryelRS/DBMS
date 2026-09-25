import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';

const _phaseLabels = {
  'config': 'Configuración',
  'dns': 'DNS',
  'ssh': 'Túnel SSH',
  'proxy': 'Proxy HTTP',
  'tcp': 'TCP',
  'tls': 'TLS',
  'auth': 'Autenticación',
  'database': 'Base de datos',
  'server': 'Servidor',
  'protocol': 'Protocolo',
  'driver': 'Controlador',
  'android': 'Android',
};

/// Resultado por fases de `testConnection`.
class ConnectionTestReport extends StatelessWidget {
  const ConnectionTestReport({super.key, required this.result});
  final Json result;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final steps = (result['steps'] as List? ?? const []).map(jsonMap);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final step in steps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _icon(step['status'] as String?, colors),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          _phaseLabels[step['phase']] ?? '${step['phase']}',
                          if (step['ms'] != null) '${step['ms']} ms',
                        ].join(' · '),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      SelectableText('${step['message'] ?? ''}'),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _icon(String? status, ColorScheme colors) => switch (status) {
    'ok' => Icon(
      Icons.check_circle_outline,
      color: colors.primary,
      semanticLabel: 'Correcto',
    ),
    'error' => Icon(
      Icons.error_outline,
      color: colors.error,
      semanticLabel: 'Error',
    ),
    'warning' => Icon(
      Icons.warning_amber_outlined,
      color: colors.tertiary,
      semanticLabel: 'Advertencia',
    ),
    _ => Icon(
      Icons.remove_circle_outline,
      color: colors.outline,
      semanticLabel: 'Omitido',
    ),
  };
}

Future<void> showConnectionTestReport(BuildContext context, Json result) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          result['ok'] == true ? 'Conexión establecida' : 'La conexión falló',
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: ConnectionTestReport(result: result),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
