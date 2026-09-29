import 'package:flutter/material.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;
import '../../core/app_theme.dart';
import '../../core/ui.dart';
import '../../core/database_gateway.dart';
import '../../core/workspace.dart';
import '../../core/widgets.dart';
import 'connection_form.dart';

class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({
    super.key,
    required this.workspace,
    required this.onOpen,
  });
  final Workspace workspace;
  final VoidCallback onOpen;
  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage> {
  String search = '';
  bool favoritesOnly = false;
  Future<void> edit([Json? connection]) async {
    try {
      final editor = connection == null
          ? null
          : jsonMap(
              await widget.workspace.gateway.call('getConnection', {
                'id': connection['id'],
              }),
            );
      if (!mounted) return;
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ConnectionForm(
            gateway: widget.workspace.gateway,
            connection: editor,
          ),
        ),
      );
      if (saved == true) await widget.workspace.load();
    } catch (error) {
      if (mounted) showMessage(context, error.toString());
    }
  }

  Future<void> remove(Json connection) async {
    if (!await confirmAction(
      context,
      title: 'Eliminar conexión',
      message:
          'Se borrarán la configuración y las credenciales de «${connection['name']}» en este dispositivo.',
    )) {
      return;
    }
    try {
      await widget.workspace.gateway.call('deleteConnection', {
        'id': connection['id'],
      });
      await widget.workspace.load();
    } catch (error) {
      if (mounted) showMessage(context, error.toString());
    }
  }

  Future<void> favorite(Json connection) async {
    try {
      await widget.workspace.favorite(connection['id'] as String);
    } catch (error) {
      if (mounted) showMessage(context, error.toString());
    }
  }

  void open(Json connection) {
    widget.workspace.select(connection['id'] as String);
    widget.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    if (workspace.loading) {
      return const Center(child: shad.CircularProgressIndicator());
    }
    if (workspace.error != null) {
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: 'No pudimos cargar tu espacio',
        message: workspace.error!,
        action: DbmsButton(
          onPressed: workspace.load,
          icon: const Icon(Icons.refresh, size: 18),
          child: const Text('Reintentar'),
        ),
      );
    }
    final connections = workspace.connections
        .where(
          (connection) =>
              (!favoritesOnly ||
                  workspace.favorites.contains(connection['id'])) &&
              '${connection['name']} ${connection['host']} ${connection['dbType']}'
                  .toLowerCase()
                  .contains(search.toLowerCase()),
        )
        .toList();
    connections.sort((a, b) {
      final priority = (workspace.favorites.contains(b['id']) ? 1 : 0)
          .compareTo(workspace.favorites.contains(a['id']) ? 1 : 0);
      return priority != 0
          ? priority
          : '${a['name']}'.toLowerCase().compareTo(
              '${b['name']}'.toLowerCase(),
            );
    });
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(DbmsSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: DbmsSpacing.md,
                  runSpacing: DbmsSpacing.sm,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Conexiones',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: DbmsSpacing.xs),
                        Text(
                          '${workspace.connections.length} configuradas · acceso directo',
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    DbmsButton(
                      onPressed: () => edit(),
                      icon: const Icon(Icons.add, size: 18),
                      primary: true,
                      child: const Text('Nueva conexión'),
                    ),
                  ],
                ),
                const SizedBox(height: DbmsSpacing.lg),
                shad.TextField(
                  onChanged: (value) => setState(() => search = value),
                  placeholder: const Text('Buscar nombre, servidor o motor'),
                  features: const [
                    shad.InputFeature.leading(Icon(Icons.search, size: 18)),
                  ],
                  padding: const EdgeInsets.all(12),
                ),
                const SizedBox(height: DbmsSpacing.sm),
                Semantics(
                  selected: favoritesOnly,
                  child: DbmsButton(
                    onPressed: () =>
                        setState(() => favoritesOnly = !favoritesOnly),
                    icon: Icon(
                      favoritesOnly ? Icons.star : Icons.star_outline,
                      size: 18,
                    ),
                    child: Text(
                      favoritesOnly ? 'Todas las conexiones' : 'Favoritas',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (connections.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.dns_outlined,
              title: workspace.connections.isEmpty
                  ? 'Tus datos, en tu dispositivo'
                  : 'No hay coincidencias',
              message: workspace.connections.isEmpty
                  ? 'Agrega PostgreSQL, MySQL, SQL Server, Redis, MongoDB o etcd. Tus credenciales se guardan cifradas en Android.'
                  : 'Prueba otro término o desactiva el filtro de favoritas.',
            ),
          )
        else
          SliverList.builder(
            itemCount: connections.length,
            itemBuilder: (context, index) {
              final connection = connections[index];
              final isFavorite = workspace.favorites.contains(connection['id']);
              return _ConnectionRow(
                connection: connection,
                selected: workspace.selectedId == connection['id'],
                favorite: isFavorite,
                onOpen: () => open(connection),
                onFavorite: () => favorite(connection),
                onEdit: () => edit(connection),
                onDelete: () => remove(connection),
              );
            },
          ),
        const SliverPadding(padding: EdgeInsets.only(bottom: DbmsSpacing.lg)),
      ],
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({
    required this.connection,
    required this.selected,
    required this.favorite,
    required this.onOpen,
    required this.onFavorite,
    required this.onEdit,
    required this.onDelete,
  });
  final Json connection;
  final bool selected;
  final bool favorite;
  final VoidCallback onOpen;
  final VoidCallback onFavorite;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: Container(
      decoration: BoxDecoration(
        color: selected
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.07)
            : null,
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: DbmsSpacing.sm,
        vertical: DbmsSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: shad.GhostButton(
              alignment: Alignment.centerLeft,
              onPressed: onOpen,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: DbmsSpacing.sm),
                child: Row(
                  children: [
                    Icon(
                      Icons.storage_outlined,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: DbmsSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${connection['name']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: DbmsSpacing.xs),
                          Text(
                            '${databaseTypes[connection['dbType']] ?? connection['dbType']} · ${connection['host'] ?? ''}:${connection['port'] ?? ''}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: DbmsSpacing.xs),
                          Wrap(
                            spacing: DbmsSpacing.sm,
                            runSpacing: DbmsSpacing.xs,
                            children: [
                              if (connection['readOnly'] == true)
                                Text(
                                  'Solo lectura',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              if (connection['isProduction'] == true)
                                Text(
                                  'Producción',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color:
                                        Theme.of(context).brightness ==
                                            Brightness.dark
                                        ? DbmsColors.warning
                                        : Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              Text(
                                'Explorar',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Tooltip(
            message: favorite ? 'Quitar de favoritas' : 'Agregar a favoritas',
            child: SizedBox.square(
              dimension: 44,
              child: shad.GhostButton(
                onPressed: onFavorite,
                density: shad.ButtonDensity.icon,
                child: Icon(
                  favorite ? Icons.star : Icons.star_outline,
                  size: 20,
                  color: favorite
                      ? (Theme.of(context).brightness == Brightness.dark
                            ? DbmsColors.warning
                            : Theme.of(context).colorScheme.primary)
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Builder(
            builder: (context) => Tooltip(
              message: 'Opciones de conexión',
              child: SizedBox.square(
                dimension: 44,
                child: shad.GhostButton(
                  density: shad.ButtonDensity.icon,
                  onPressed: () => shad.showDropdown(
                    context: context,
                    follow: false,
                    builder: (_) => shad.DropdownMenu(
                      children: [
                        shad.MenuButton(
                          onPressed: (_) => onEdit(),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 32),
                            child: const Align(
                              alignment: Alignment.centerLeft,
                              child: Text('Editar'),
                            ),
                          ),
                        ),
                        shad.MenuButton(
                          onPressed: (_) => onDelete(),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 32),
                            child: const Align(
                              alignment: Alignment.centerLeft,
                              child: Text('Eliminar'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  child: const Icon(Icons.more_horiz, size: 20),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
