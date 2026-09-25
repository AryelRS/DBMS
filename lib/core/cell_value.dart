import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'widgets.dart';

/// Texto de una celda en una línea de tabla. NULL se distingue del texto vacío.
String displayCell(dynamic value) {
  if (value == null) return 'NULL';
  if (value is Map || value is List) return jsonEncode(value);
  return '$value';
}

/// Texto completo de una celda: JSON con sangría, valores simples sin cambios.
String cellText(dynamic value) {
  if (value == null) return '';
  if (value is Map || value is List) {
    return const JsonEncoder.withIndent('  ').convert(value);
  }
  if (value is String) {
    final trimmed = value.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        return const JsonEncoder.withIndent('  ').convert(jsonDecode(value));
      } on FormatException {
        return value;
      }
    }
  }
  return '$value';
}

/// Fila como valores separados por tabuladores, sin saltos de línea internos.
String rowAsTsv(List<dynamic> row) => row
    .map(
      (value) => value == null
          ? 'NULL'
          : displayCell(value).replaceAll(RegExp(r'[\t\r\n]+'), ' '),
    )
    .join('\t');

/// Estilo de celda NULL: cursiva y atenuado.
TextStyle? nullCellStyle(BuildContext context, dynamic value) => value == null
    ? TextStyle(
        fontStyle: FontStyle.italic,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      )
    : null;

/// Hoja inferior con el valor completo de una celda y acciones de copia.
/// [actions] añade botones propios de la pantalla (por ejemplo, editar).
Future<void> showCellSheet(
  BuildContext context, {
  required String column,
  required dynamic value,
  List<dynamic>? row,
  String? subtitle,
  List<Widget> actions = const [],
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (sheetContext) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheetContext).height * .8,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(column, style: Theme.of(sheetContext).textTheme.titleLarge),
            if (subtitle != null) Text(subtitle),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: value == null
                    ? Text('NULL', style: nullCellStyle(sheetContext, null))
                    : SelectableText(
                        cellText(value),
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(
                        text: value == null ? 'NULL' : cellText(value),
                      ),
                    );
                    if (sheetContext.mounted) {
                      showMessage(sheetContext, 'Celda copiada.');
                    }
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copiar celda'),
                ),
                if (row != null)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: rowAsTsv(row)),
                      );
                      if (sheetContext.mounted) {
                        showMessage(sheetContext, 'Fila copiada como TSV.');
                      }
                    },
                    icon: const Icon(Icons.table_rows_outlined),
                    label: const Text('Copiar fila'),
                  ),
                ...actions,
              ],
            ),
          ],
        ),
      ),
    ),
  ),
);
