import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'database_gateway.dart';
import 'widgets.dart';

/// Formatos de la exportación completa y su etiqueta.
const fullExportFormats = {
  'csv': 'CSV (hoja de cálculo, texto)',
  'xlsx': 'Excel (.xlsx)',
  'json': 'JSON',
};

/// Máximo de filas que Android escribe en una exportación completa.
const fullExportMaxRows = 1000000;

/// Nombre sugerido: `base-AAAAMMDD-HHMMSS.ext`, solo con caracteres seguros.
String fullExportFileName(String base, String format, DateTime now) {
  String two(int value) => value.toString().padLeft(2, '0');
  final safe = base
      .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
      .replaceAll(RegExp(r'_+'), '_');
  final trimmed = safe.length > 60 ? safe.substring(0, 60) : safe;
  final stamp =
      '${now.year}${two(now.month)}${two(now.day)}-'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  return '${trimmed.isEmpty ? 'resultados' : trimmed}-$stamp.$format';
}

/// Exporta el resultado completo de una consulta de lectura.
///
/// Android vuelve a ejecutar [request] (`connectionId`, `database`, `schema`,
/// `sql` y `parameters` opcionales) en modo lectura y escribe las filas en
/// un archivo de la caché privada sin pasarlas por Flutter; después se guarda
/// con el selector del sistema o se comparte.
Future<void> showFullExportDialog(
  BuildContext context, {
  required DatabaseGateway gateway,
  required Json request,
  String baseName = 'resultados',
  MethodChannel files = const MethodChannel('dev.aryel.dbms/files'),
}) async {
  final choice = await showDialog<({String format, bool share})>(
    context: context,
    builder: (_) => const _FullExportOptions(),
  );
  if (choice == null || !context.mounted) return;
  final executionId = 'exportar-${DateTime.now().microsecondsSinceEpoch}';
  final fileName = fullExportFileName(baseName, choice.format, DateTime.now());
  var cancelled = false;
  final progress = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Exportando resultados'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(),
            SizedBox(height: 16),
            Text(
              'Android ejecuta la consulta completa en modo lectura y escribe '
              'el archivo en el almacenamiento privado de la aplicación.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              gateway
                  .call('cancel', {'executionId': executionId})
                  .catchError((_) => null);
            },
            child: const Text('Cancelar'),
          ),
        ],
      ),
    ),
  );
  String message;
  try {
    final result = jsonMap(
      await gateway.call('exportQuery', {
        ...request,
        'format': choice.format,
        'executionId': executionId,
        'maxRows': fullExportMaxRows,
      }),
    );
    final exportId = '${result['exportId']}';
    final saved = await files.invokeMethod<String>(
      choice.share ? 'shareExport' : 'saveExport',
      {'exportId': exportId, 'fileName': fileName},
    );
    final rows = result['rows'] ?? 0;
    message =
        '${saved ?? 'Operación terminada.'} $rows filas.'
        '${result['truncated'] == true ? ' Se alcanzó el límite: el archivo no contiene todas las filas.' : ''}';
  } on DatabaseException catch (error) {
    message = cancelled ? 'Exportación cancelada.' : error.message;
  } on MissingPluginException {
    message =
        'La exportación completa requiere la aplicación Android y sus controladores nativos.';
  } on PlatformException catch (error) {
    message = error.message ?? 'No se pudo completar la exportación.';
  }
  if (context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
    await progress;
  }
  if (context.mounted) showMessage(context, message);
}

class _FullExportOptions extends StatefulWidget {
  const _FullExportOptions();
  @override
  State<_FullExportOptions> createState() => _FullExportOptionsState();
}

class _FullExportOptionsState extends State<_FullExportOptions> {
  String format = 'csv';
  bool share = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Exportar todo el resultado'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Se vuelve a ejecutar la consulta completa, solo en modo lectura, '
          'hasta 1.000.000 de filas. Los datos pueden ser sensibles: '
          'revisa dónde guardas o con quién compartes el archivo.',
        ),
        const SizedBox(height: 12),
        RadioGroup<String>(
          groupValue: format,
          onChanged: (value) => setState(() => format = value!),
          child: Column(
            children: [
              for (final entry in fullExportFormats.entries)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: entry.key,
                  title: Text(entry.value),
                ),
            ],
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Compartir en lugar de guardar'),
          value: share,
          onChanged: (value) => setState(() => share = value),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (format: format, share: share)),
        child: const Text('Exportar'),
      ),
    ],
  );
}
