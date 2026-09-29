import 'package:flutter/material.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;
import '../../core/app_theme.dart';
import '../../core/database_gateway.dart';
import '../../core/ui.dart';
import '../../core/workspace.dart';
import 'browse_page.dart';
import 'relational/table_data_page.dart';
import 'relational/table_sql.dart';

/// Explorador compartido por el panel persistente y el panel temporal.
/// Los nodos se cargan al expandirse; nunca se infiere una conexión activa a
/// partir de una configuración guardada ni se inventan objetos del servidor.
class DatabaseExplorer extends StatefulWidget {
  const DatabaseExplorer({
    super.key,
    required this.workspace,
    this.onNavigate,
    this.navigatorKey,
  });
  final Workspace workspace;
  final VoidCallback? onNavigate;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<DatabaseExplorer> createState() => _DatabaseExplorerState();
}

class _Node {
  _Node({
    required this.name,
    required this.kind,
    required this.connection,
    this.database = '',
    this.schema = '',
    this.isView = false,
  });
  final String name;
  final String kind;
  final Json connection;
  final String database;
  final String schema;
  final bool isView;
  bool expanded = false;
  bool busy = false;
  bool loaded = false;
  bool more = false;
  int generation = 0;
  int offset = 0;
  String? error;
  List<_Node> children = [];
}

class _DatabaseExplorerState extends State<DatabaseExplorer> {
  static const pageSize = 50;
  final roots = <String, _Node>{};
  _Node? selected;
  String search = '';

  @override
  void initState() {
    super.initState();
    widget.workspace.addListener(changed);
    syncRoots();
  }

  @override
  void didUpdateWidget(DatabaseExplorer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.removeListener(changed);
      widget.workspace.addListener(changed);
      roots.clear();
    }
    syncRoots();
  }

  @override
  void dispose() {
    widget.workspace.removeListener(changed);
    for (final node in roots.values) {
      invalidate(node);
    }
    super.dispose();
  }

  void invalidate(_Node node) {
    node.generation++;
    for (final child in node.children) {
      invalidate(child);
    }
  }

  void syncRoots() {
    final connections = widget.workspace.connections;
    final ids = connections.map((item) => item['id']).toSet();
    roots.removeWhere((id, node) {
      if (ids.contains(id)) return false;
      invalidate(node);
      return true;
    });
    for (final connection in connections) {
      final id = connection['id'] as String;
      final existing = roots[id];
      if (existing == null ||
          existing.connection.toString() != connection.toString()) {
        if (existing != null) invalidate(existing);
        roots[id] = _Node(
          name: '${connection['name']}',
          kind: 'connection',
          connection: Map.of(connection),
        );
      }
    }
  }

  void changed() {
    if (!mounted) return;
    setState(syncRoots);
  }

  Future<void> load(_Node node, {bool next = false}) async {
    final request = ++node.generation;
    setState(() {
      node.busy = true;
      node.error = null;
    });
    final type = node.connection['dbType'];
    final kind = switch (node.kind) {
      'connection' => 'databases',
      'database' when type != 'mysql' => 'schemas',
      _ => 'tables',
    };
    final offset = next ? node.offset + pageSize : 0;
    try {
      final values = jsonList(
        await widget.workspace.gateway.call('metadata', {
          'connectionId': node.connection['id'],
          'database': node.database,
          'schema': node.schema,
          'kind': kind,
          'filter': '',
          'offset': offset,
          'limit': kind == 'tables' ? pageSize + 1 : 500,
        }),
      );
      if (!mounted || request != node.generation) return;
      setState(() {
        final entries = kind == 'tables' ? values.take(pageSize) : values;
        node.more = kind == 'tables' && values.length > pageSize;
        node.offset = offset;
        if (!next) {
          for (final child in node.children) {
            invalidate(child);
          }
          node.children = [];
        }
        if (kind == 'tables') {
          if (node.children.isEmpty) {
            node.children = [
              _Node(
                  name: 'Tablas',
                  kind: 'group',
                  connection: node.connection,
                  database: node.database,
                  schema: node.schema,
                )
                ..loaded = true
                ..expanded = true,
              _Node(
                name: 'Vistas',
                kind: 'group',
                connection: node.connection,
                database: node.database,
                schema: node.schema,
              )..loaded = true,
            ];
          }
          for (final entry in entries) {
            final view = isViewType('${entry['table_type'] ?? ''}');
            node.children[view ? 1 : 0].children.add(
              _Node(
                name: '${entry['name']}',
                kind: 'table',
                connection: node.connection,
                database: node.database,
                schema: node.schema,
                isView: view,
              ),
            );
          }
        } else {
          node.children = entries
              .map(
                (entry) => _Node(
                  name: '${entry['name']}',
                  kind: kind == 'databases' ? 'database' : 'schema',
                  connection: node.connection,
                  database: kind == 'databases'
                      ? '${entry['name']}'
                      : node.database,
                  schema: kind == 'schemas' ? '${entry['name']}' : '',
                ),
              )
              .toList();
        }
        node.loaded = true;
      });
    } catch (error) {
      if (mounted && request == node.generation) {
        setState(() => node.error = error.toString());
      }
    } finally {
      if (mounted && request == node.generation) {
        setState(() => node.busy = false);
      }
    }
  }

  Future<void> activateNode(_Node node) async {
    widget.workspace.select(node.connection['id'] as String);
    setState(() => selected = node);
    if (!isRelational(node.connection)) {
      final navigator =
          widget.navigatorKey?.currentState ?? Navigator.of(context);
      widget.onNavigate?.call();
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(node.name)),
            body: BrowsePage(workspace: widget.workspace),
          ),
        ),
      );
      return;
    }
    if (node.kind == 'table') {
      final navigator =
          widget.navigatorKey?.currentState ?? Navigator.of(context);
      widget.onNavigate?.call();
      final changed = await navigator.push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => TablePage(
            workspace: widget.workspace,
            connection: node.connection,
            database: node.database,
            schema: node.schema,
            table: node.name,
            isView: node.isView,
          ),
        ),
      );
      if (mounted && changed == true) {
        final owner = tableOwner(node);
        if (owner != null) await load(owner);
      }
      return;
    }
    setState(() => node.expanded = !node.expanded);
    if (node.expanded && !node.loaded && !node.busy) await load(node);
  }

  _Node? tableOwner(_Node table) {
    _Node? find(_Node node) {
      if (node.connection['id'] == table.connection['id'] &&
          node.database == table.database &&
          node.schema == table.schema &&
          (node.kind == 'schema' ||
              (node.kind == 'database' &&
                  node.connection['dbType'] == 'mysql'))) {
        return node;
      }
      for (final child in node.children) {
        final result = find(child);
        if (result != null) return result;
      }
      return null;
    }

    for (final node in roots.values) {
      final result = find(node);
      if (result != null) return result;
    }
    return null;
  }

  void query(_Node node) {
    widget.onNavigate?.call();
    widget.workspace.openInConsole(
      connectionId: node.connection['id'] as String,
      database: node.database,
      schema: node.schema,
      sql:
          'SELECT * FROM ${qualifiedTableName('${node.connection['dbType']}', node.schema, node.name)};',
    );
  }

  bool matches(_Node node) =>
      search.isEmpty ||
      node.name.toLowerCase().contains(search) ||
      node.children.any(matches);

  void flatten(_Node node, int depth, List<Widget> output) {
    if (!matches(node)) return;
    final colors = Theme.of(context).colorScheme;
    final connection = node.kind == 'connection';
    output.add(
      ExplorerRow(
        key: ObjectKey(node),
        title: node.name,
        depth: depth,
        subtitle: connection ? databaseTypes[node.connection['dbType']] : null,
        icon: switch (node.kind) {
          'connection' || 'database' => Icons.storage_outlined,
          'schema' => Icons.folder_outlined,
          'group' =>
            node.name == 'Vistas'
                ? Icons.visibility_outlined
                : Icons.folder_outlined,
          _ =>
            node.isView
                ? Icons.visibility_outlined
                : Icons.table_chart_outlined,
        },
        selected:
            identical(selected, node) ||
            (selected == null &&
                connection &&
                widget.workspace.selectedId == node.connection['id']),
        expanded: node.kind == 'table' || !isRelational(node.connection)
            ? null
            : node.expanded,
        loading: node.busy,
        onPressed: () => activateNode(node),
        trailing: node.kind == 'table'
            ? DbmsIconButton(
                icon: Icons.terminal,
                label: 'Consultar ${node.name}',
                onPressed: () => query(node),
              )
            : connection
            ? Tooltip(
                message: node.error != null
                    ? 'Error al cargar metadatos'
                    : node.busy
                    ? 'Cargando metadatos'
                    : node.loaded
                    ? 'Metadatos cargados; conexión bajo demanda'
                    : 'Sin comprobar; abre para conectar',
                child: Icon(
                  Icons.circle,
                  size: 7,
                  color: node.error != null
                      ? colors.error
                      : node.busy
                      ? (Theme.of(context).brightness == Brightness.dark
                            ? DbmsColors.warning
                            : colors.primary)
                      : node.loaded
                      ? (Theme.of(context).brightness == Brightness.dark
                            ? DbmsColors.success
                            : colors.primary)
                      : colors.onSurfaceVariant,
                ),
              )
            : node.kind == 'group'
            ? Text(
                '${node.children.length}',
                style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
              )
            : null,
      ),
    );
    if (!node.expanded && search.isEmpty) return;
    if (node.error != null) {
      output.add(
        Padding(
          padding: const EdgeInsets.all(DbmsSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                node.error!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.error, fontSize: 12),
              ),
              DbmsButton(
                onPressed: node.busy ? null : () => load(node),
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }
    for (final child in node.children) {
      flatten(child, depth + 1, output);
    }
    if (node.loaded && node.children.isEmpty) {
      output.add(
        Padding(
          padding: EdgeInsets.fromLTRB(24 + depth * 12, 10, 8, 10),
          child: Text(
            'Sin elementos',
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
          ),
        ),
      );
    }
    if (node.more) {
      output.add(
        DbmsButton(
          onPressed: node.busy ? null : () => load(node, next: true),
          child: const Text('Cargar más objetos'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (final root in roots.values) {
      flatten(root, 0, rows);
    }
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(
                left: DbmsSpacing.md,
                right: DbmsSpacing.xs,
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'BASES DE DATOS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                  DbmsIconButton(
                    icon: Icons.refresh,
                    label: 'Actualizar explorador',
                    onPressed: () {
                      final node = selected;
                      if (node != null &&
                          node.kind != 'table' &&
                          node.kind != 'group') {
                        load(node);
                      } else {
                        for (final root in roots.values.where(
                          (root) =>
                              root.expanded && isRelational(root.connection),
                        )) {
                          load(root);
                        }
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                DbmsSpacing.sm,
                0,
                DbmsSpacing.sm,
                DbmsSpacing.sm,
              ),
              child: shad.TextField(
                onChanged: (value) =>
                    setState(() => search = value.trim().toLowerCase()),
                placeholder: const Text('Buscar objetos cargados'),
                features: const [
                  shad.InputFeature.leading(Icon(Icons.search, size: 16)),
                ],
                padding: const EdgeInsets.all(12),
              ),
            ),
          ),
          if (rows.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(DbmsSpacing.md),
                child: Text(
                  roots.isEmpty
                      ? 'Crea una conexión para explorar.'
                      : 'Sin coincidencias entre los objetos cargados.',
                ),
              ),
            )
          else
            SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (_, index) => rows[index],
            ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.all(DbmsSpacing.sm),
                child: Text(
                  'Conexiones bajo demanda',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fila de explorer sin tarjetas, con foco, hover y área táctil de 44 dp.
class ExplorerRow extends StatelessWidget {
  const ExplorerRow({
    super.key,
    required this.title,
    required this.icon,
    required this.onPressed,
    this.subtitle,
    this.depth = 0,
    this.selected = false,
    this.expanded,
    this.loading = false,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onPressed;
  final int depth;
  final bool selected;
  final bool? expanded;
  final bool loading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      expanded: expanded,
      child: Container(
        color: selected ? colors.primary.withValues(alpha: 0.12) : null,
        padding: EdgeInsets.only(left: depth * 12.0),
        child: Row(
          children: [
            Expanded(
              child: shad.GhostButton(
                alignment: Alignment.centerLeft,
                density: shad.ButtonDensity.compact,
                onPressed: onPressed,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Row(
                    children: [
                      if (expanded != null) ...[
                        Icon(
                          expanded!
                              ? Icons.keyboard_arrow_down
                              : Icons.keyboard_arrow_right,
                          size: 18,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: DbmsSpacing.xs),
                      ],
                      if (loading)
                        const SizedBox.square(
                          dimension: 18,
                          child: shad.CircularProgressIndicator(),
                        )
                      else
                        Icon(
                          icon,
                          size: 18,
                          color: selected
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        ),
                      const SizedBox(width: DbmsSpacing.sm),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                            if (subtitle != null)
                              Text(
                                subtitle!,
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
                    ],
                  ),
                ),
              ),
            ),
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.only(right: DbmsSpacing.sm),
                child: trailing!,
              ),
          ],
        ),
      ),
    );
  }
}
