import 'package:flutter/material.dart';
import '../../core/ui.dart';
import 'sql_completion.dart';

/// Barra horizontal de sugerencias de autocompletado, pegada al editor SQL.
///
/// Cada sugerencia es un chip con un icono según [SqlCompletionItem.kind];
/// tocarlo llama a [onSelect]. El interruptor de la izquierda desactiva las
/// sugerencias (solo en memoria, vía [onToggle]) sin ocultar la barra, para
/// que siga siendo alcanzable con el teclado abierto.
class CompletionBar extends StatelessWidget {
  const CompletionBar({
    super.key,
    required this.result,
    required this.enabled,
    required this.onSelect,
    required this.onToggle,
    this.trailing,
  });

  final SqlCompletionResult? result;
  final bool enabled;
  final ValueChanged<SqlCompletionItem> onSelect;
  final ValueChanged<bool> onToggle;

  /// Acción al final de la barra; la consola pone aquí «Ejecutar» cuando el
  /// teclado deja tan poco alto que oculta su barra de herramientas.
  final Widget? trailing;

  static IconData _iconFor(SqlCompletionItem item) => switch (item.kind) {
    SqlCompletionKind.keyword => Icons.code,
    SqlCompletionKind.table =>
      item.isView ? Icons.visibility_outlined : Icons.table_chart_outlined,
    SqlCompletionKind.column => Icons.view_column_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final items = enabled ? (result?.items ?? const []) : const [];
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: enabled ? 'Desactivar sugerencias' : 'Activar sugerencias',
            iconSize: 20,
            onPressed: () => onToggle(!enabled),
            icon: Icon(
              Icons.lightbulb_outline,
              color: enabled ? Theme.of(context).colorScheme.primary : null,
            ),
          ),
          Expanded(
            child: !enabled
                ? const _BarHint(text: 'Sugerencias desactivadas')
                : items.isEmpty
                ? const _BarHint(text: 'Sin sugerencias en esta posición')
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    itemCount: items.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(width: 6),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return DbmsButton(
                        icon: Icon(_iconFor(item), size: 16),
                        child: Text(
                          item.detail == null
                              ? item.label
                              : '${item.label} · ${item.detail}',
                        ),
                        onPressed: () => onSelect(item),
                      );
                    },
                  ),
          ),
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: trailing,
            ),
        ],
      ),
    );
  }
}

class _BarHint extends StatelessWidget {
  const _BarHint({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      overflow: TextOverflow.ellipsis,
    ),
  );
}
