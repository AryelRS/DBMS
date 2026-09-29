import 'package:flutter/material.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;
import '../../core/adaptive.dart';
import '../../core/database_gateway.dart';
import '../../core/ui.dart';
import '../../core/workspace.dart';
import '../browse/database_explorer.dart';

const _destinations = [
  (Icons.dns_outlined, 'Conexiones'),
  (Icons.account_tree_outlined, 'Explorar'),
  (Icons.terminal_outlined, 'Consultas'),
  (Icons.tune_outlined, 'Ajustes'),
];

class WorkspaceShell extends StatelessWidget {
  const WorkspaceShell({
    super.key,
    required this.workspace,
    this.navigatorKey,
    this.beforeConnectionChange,
    required this.size,
    required this.selected,
    required this.onNavigate,
    required this.onCommands,
    required this.child,
  });
  final Workspace workspace;
  final GlobalKey<NavigatorState>? navigatorKey;
  final Future<bool> Function()? beforeConnectionChange;
  final WorkspaceSize size;
  final int selected;
  final ValueChanged<int> onNavigate;
  final VoidCallback onCommands;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final compact = size == WorkspaceSize.compact;
    final barHeight =
        56 +
        (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0.0, 42.0) * 3;
    final colors = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    // Con el teclado abierto en un teléfono horizontal apenas quedan 120 dp
    // útiles: la cabecera se oculta para dejar sitio al editor.
    final keyboardTight =
        media.viewInsets.bottom > 0 &&
        media.size.height - media.viewInsets.bottom - media.padding.top < 240;
    void explorer() => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .85,
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(width: 16),
                const Expanded(child: Text('Explorador de bases de datos')),
                DbmsIconButton(
                  icon: Icons.close,
                  label: 'Cerrar explorador',
                  onPressed: () => Navigator.pop(sheetContext),
                ),
              ],
            ),
            const Divider(),
            Expanded(
              child: DatabaseExplorer(
                workspace: workspace,
                navigatorKey: navigatorKey,
                onNavigate: () => Navigator.pop(sheetContext),
              ),
            ),
          ],
        ),
      ),
    );
    final navigation = _WorkspaceNavigation(
      selected: selected,
      onNavigate: onNavigate,
      compact: compact,
    );
    final content = switch (size) {
      WorkspaceSize.compact => CompactWorkspace(child: child),
      WorkspaceSize.medium => MediumWorkspace(
        navigation: navigation,
        child: child,
      ),
      WorkspaceSize.expanded => ExpandedWorkspace(
        navigation: navigation,
        explorer: DatabaseExplorer(
          workspace: workspace,
          navigatorKey: navigatorKey,
        ),
        child: child,
      ),
    };
    return Scaffold(
      appBar: keyboardTight
          ? null
          : PreferredSize(
              preferredSize: Size.fromHeight(barHeight),
              child: SafeArea(
                bottom: false,
                child: Container(
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: colors.surface,
                    border: Border(
                      bottom: BorderSide(color: colors.outlineVariant),
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      if (!compact) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Icon(
                            Icons.storage_outlined,
                            size: 22,
                            color: colors.primary,
                          ),
                        ),
                        const Text(
                          'DBMS',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 24),
                      ],
                      if (size != WorkspaceSize.expanded)
                        DbmsIconButton(
                          icon: Icons.account_tree_outlined,
                          label: 'Abrir explorador',
                          onPressed: explorer,
                        ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _ConnectionTrigger(
                            workspace: workspace,
                            beforeChange: beforeConnectionChange,
                          ),
                        ),
                      ),
                      DbmsIconButton(
                        icon: Icons.search_outlined,
                        label: 'Buscar comandos (Ctrl+K)',
                        onPressed: onCommands,
                      ),
                    ],
                  ),
                ),
              ),
            ),
      body: SafeArea(top: keyboardTight, bottom: false, child: content),
      bottomNavigationBar:
          compact && MediaQuery.viewInsetsOf(context).bottom == 0
          ? SafeArea(top: false, child: navigation)
          : null,
    );
  }
}

class CompactWorkspace extends StatelessWidget {
  const CompactWorkspace({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class MediumWorkspace extends StatelessWidget {
  const MediumWorkspace({
    super.key,
    required this.navigation,
    required this.child,
  });
  final Widget navigation;
  final Widget child;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      navigation,
      const VerticalDivider(width: 1),
      Expanded(child: child),
    ],
  );
}

class ExpandedWorkspace extends StatelessWidget {
  const ExpandedWorkspace({
    super.key,
    required this.navigation,
    required this.explorer,
    required this.child,
  });
  final Widget navigation;
  final Widget explorer;
  final Widget child;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      navigation,
      const VerticalDivider(width: 1),
      Expanded(
        child: shad.ResizablePanel.horizontal(
          draggerThickness: 12,
          children: [
            shad.ResizablePane(
              initialSize: 248,
              minSize: 216,
              maxSize: 360,
              child: explorer,
            ),
            shad.ResizablePane.flex(minSize: 420, child: child),
          ],
        ),
      ),
    ],
  );
}

class _WorkspaceNavigation extends StatelessWidget {
  const _WorkspaceNavigation({
    required this.selected,
    required this.onNavigate,
    required this.compact,
  });
  final int selected;
  final ValueChanged<int> onNavigate;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget destination(int index) => Semantics(
      selected: selected == index,
      label: _destinations[index].$2,
      child: Tooltip(
        message: compact ? '' : _destinations[index].$2,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: DbmsButton(
            key: ValueKey('navigation-$index'),
            selected: selected == index,
            onPressed: () => onNavigate(index),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _destinations[index].$1,
                  size: 21,
                  color: selected == index
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
                if (compact) ...[
                  const SizedBox(height: 4),
                  Text(
                    const ['Bases', 'Explorar', 'SQL', 'Ajustes'][index],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: selected == index
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return ColoredBox(
      color: colors.surface,
      child: compact
          ? Row(
              children: List.generate(
                _destinations.length,
                (index) => Expanded(child: destination(index)),
              ),
            )
          : SizedBox(
              width: 64,
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    const SizedBox(height: 8),
                    for (var index = 0; index < _destinations.length; index++)
                      SizedBox(
                        width: 64,
                        height: 56,
                        child: destination(index),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _ConnectionTrigger extends StatelessWidget {
  const _ConnectionTrigger({required this.workspace, this.beforeChange});
  final Future<bool> Function()? beforeChange;
  final Workspace workspace;
  @override
  Widget build(BuildContext context) {
    final connection = workspace.selected;
    final colors = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: DbmsButton(
        onPressed: () => showConnectionSelector(
          context,
          workspace,
          beforeChange: beforeChange,
        ),
        tooltip: 'Cambiar conexión',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.circle,
              size: 7,
              color: workspace.error != null
                  ? colors.error
                  : colors.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    connection == null
                        ? 'Seleccionar conexión'
                        : '${connection['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (connection != null)
                    Text(
                      '${databaseTypes[connection['dbType']] ?? connection['dbType']} · ${connection['readOnly'] == true ? 'Solo lectura' : 'Lectura y escritura'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.unfold_more, size: 16),
          ],
        ),
      ),
    );
  }
}

Future<void> showConnectionSelector(
  BuildContext context,
  Workspace workspace, {
  Future<bool> Function()? beforeChange,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _ConnectionSelector(workspace: workspace, beforeChange: beforeChange),
);

class _ConnectionSelector extends StatefulWidget {
  const _ConnectionSelector({required this.workspace, this.beforeChange});
  final Future<bool> Function()? beforeChange;
  final Workspace workspace;
  @override
  State<_ConnectionSelector> createState() => _ConnectionSelectorState();
}

class _ConnectionSelectorState extends State<_ConnectionSelector> {
  String search = '';
  @override
  Widget build(BuildContext context) {
    final connections = widget.workspace.connections
        .where(
          (connection) =>
              '${connection['name']} ${connection['host']} ${connection['dbType']}'
                  .toLowerCase()
                  .contains(search.toLowerCase()),
        )
        .toList();
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      child: SmokedGlass(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: 440,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .7,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Cambiar conexión',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    DbmsIconButton(
                      icon: Icons.close,
                      label: 'Cerrar selector',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Buscar conexión',
                  ),
                  onChanged: (value) => setState(() => search = value),
                ),
                const SizedBox(height: 8),
                if (connections.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No hay conexiones que coincidan.'),
                  ),
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: connections.length,
                  itemBuilder: (context, index) {
                    final connection = connections[index];
                    final selected =
                        widget.workspace.selectedId == connection['id'];
                    return DbmsButton(
                      selected: selected,
                      icon: Icon(
                        selected ? Icons.check : Icons.dns_outlined,
                        size: 18,
                      ),
                      onPressed: () async {
                        if (!selected &&
                            widget.beforeChange != null &&
                            !await widget.beforeChange!()) {
                          return;
                        }
                        if (!context.mounted) return;
                        widget.workspace.select(connection['id'] as String);
                        Navigator.pop(context);
                      },
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${connection['name']}',
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${connection['host'] ?? ''}:${connection['port'] ?? ''}',
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
