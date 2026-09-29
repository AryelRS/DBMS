import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';
import '../../core/app_theme.dart';
import 'query_page.dart' show QueryTable;
import 'sql_script.dart';

/// Resumen y paneles de resultados de un script ejecutado con `script`.
///
/// [statements] es la lista producida por [splitSqlScript] que generó el
/// script enviado; se usa para mostrar la línea de cada sentencia y, al
/// tocar un error, ubicar el cursor mediante [onLocateError].
class ScriptResults extends StatelessWidget {
  const ScriptResults({
    super.key,
    required this.result,
    required this.statements,
    this.onLocateError,
  });
  final Json result;
  final List<SqlStatement> statements;
  final void Function(SqlStatement statement)? onLocateError;

  @override
  Widget build(BuildContext context) {
    final results = List<Json>.from(
      (result['results'] as List? ?? []).map(
        (item) => Map<String, dynamic>.from(item as Map),
      ),
    );
    final executed = (result['executed'] as num?)?.toInt() ?? results.length;
    final failedIndex = (result['failedIndex'] as num?)?.toInt() ?? -1;
    final cancelled = result['cancelled'] == true;
    final transaction = result['transaction'] == true;
    final committed = result['committed'] == true;
    final rolledBack = result['rolledBack'] == true;
    final rowLimitReached = result['rowLimitReached'] == true;

    final summary = StringBuffer(
      '$executed sentencia${executed == 1 ? '' : 's'} ejecutada${executed == 1 ? '' : 's'}',
    );
    if (failedIndex >= 0) {
      final line = failedIndex < statements.length
          ? statements[failedIndex].line
          : null;
      summary.write(
        ' · error en la sentencia ${failedIndex + 1}'
        '${line != null ? ' · línea $line' : ''}',
      );
    }
    if (transaction) {
      if (committed) {
        summary.write(' · transacción confirmada');
      } else if (rolledBack) {
        summary.write(' · transacción revertida');
      }
    }
    if (cancelled) summary.write(' · cancelado');
    if (rowLimitReached) summary.write(' · límite de filas alcanzado');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          summary.toString(),
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < results.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _StatementPanel(
              index: i,
              entry: results[i],
              statement: i < statements.length ? statements[i] : null,
              onLocateError: onLocateError,
            ),
          ),
      ],
    );
  }
}

class _StatementPanel extends StatelessWidget {
  const _StatementPanel({
    required this.index,
    required this.entry,
    required this.statement,
    this.onLocateError,
  });
  final int index;
  final Json entry;
  final SqlStatement? statement;
  final void Function(SqlStatement statement)? onLocateError;

  @override
  Widget build(BuildContext context) {
    final error = entry['error'] as String?;
    final line = statement?.line;
    final title =
        'Sentencia ${index + 1}'
        '${line != null ? ' · línea $line' : ''}'
        ' · ${entry['execution_time_ms'] ?? 0} ms';
    final columns = entry['columns'] as List?;
    // Conjuntos de resultados adicionales que el motor contó sin devolver.
    final extra = (entry['extra_results'] as num?)?.toInt() ?? 0;
    final canLocate =
        error != null && statement != null && onLocateError != null;
    return Container(
      decoration: BoxDecoration(
        color: error != null
            ? Theme.of(context).colorScheme.error.withValues(alpha: .06)
            : Theme.of(context).colorScheme.surface,
        border: Border.all(
          color: error != null
              ? Theme.of(context).colorScheme.error.withValues(alpha: .25)
              : Theme.of(context).colorScheme.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(DbmsRadius.small),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                // SelectableText absorbe los toques: la ubicación en el
                // editor usa un botón explícito, no tocar la tarjeta.
                if (canLocate)
                  IconButton(
                    tooltip: 'Ubicar en el editor',
                    icon: const Icon(Icons.edit_location_alt_outlined),
                    onPressed: () => onLocateError!(statement!),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (error != null)
              SelectableText(
                error,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 13,
                ),
              )
            else if (columns != null && columns.isNotEmpty)
              QueryTable(result: entry)
            else
              Text('${entry['affected_rows'] ?? 0} filas afectadas'),
            if (extra > 0) ...[
              const SizedBox(height: 8),
              Text(
                '+$extra conjunto${extra == 1 ? '' : 's'} de resultados adicionales no mostrado${extra == 1 ? '' : 's'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
