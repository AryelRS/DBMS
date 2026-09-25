import 'package:flutter/material.dart';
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

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    if (workspace.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (workspace.error != null) {
      return EmptyState(
        icon: Icons.cloud_off,
        title: 'No pudimos cargar tu espacio',
        message: workspace.error!,
        action: FilledButton.icon(
          onPressed: workspace.load,
          icon: const Icon(Icons.refresh),
          label: const Text('Reintentar'),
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
    connections.sort(
      (a, b) => (workspace.favorites.contains(b['id']) ? 1 : 0).compareTo(
        workspace.favorites.contains(a['id']) ? 1 : 0,
      ),
    );
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Mis conexiones',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${workspace.connections.length} configuradas · conexión directa desde Android',
                  ),
                ],
              ),
              FilledButton.icon(
                onPressed: () => edit(),
                icon: const Icon(Icons.add),
                label: const Text('Nueva conexión'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                onChanged: (value) => setState(() => search = value),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Buscar nombre, servidor o motor',
                  labelText: 'Buscar conexiones',
                ),
              ),
              const SizedBox(height: 10),
              FilterChip(
                label: const Text('Favoritas'),
                avatar: const Icon(Icons.star_outline, size: 18),
                selected: favoritesOnly,
                onSelected: (value) => setState(() => favoritesOnly = value),
              ),
            ],
          ),
        ),
        SizedBox(
          child: connections.isEmpty
              ? EmptyState(
                  icon: Icons.dns_outlined,
                  title: workspace.connections.isEmpty
                      ? 'Tus datos, en tu dispositivo'
                      : 'No hay coincidencias',
                  message: workspace.connections.isEmpty
                      ? 'Agrega PostgreSQL, MySQL, SQL Server, Redis, MongoDB o etcd. Tus credenciales se guardan cifradas en Android.'
                      : 'Prueba otro término o desactiva el filtro de favoritas.',
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 1000
                        ? 3
                        : constraints.maxWidth >= 650
                        ? 2
                        : 1;
                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                      itemCount: connections.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisExtent: MediaQuery.textScalerOf(
                          context,
                        ).scale(215),
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                      ),
                      itemBuilder: (context, index) {
                        final connection = connections[index];
                        final favorite = workspace.favorites.contains(
                          connection['id'],
                        );
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.storage_rounded),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        connection['name'] as String,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: favorite
                                          ? 'Quitar de favoritas'
                                          : 'Agregar a favoritas',
                                      onPressed: () async {
                                        try {
                                          await workspace.favorite(
                                            connection['id'] as String,
                                          );
                                        } catch (error) {
                                          if (context.mounted) {
                                            showMessage(
                                              context,
                                              error.toString(),
                                            );
                                          }
                                        }
                                      },
                                      icon: Icon(
                                        favorite
                                            ? Icons.star
                                            : Icons.star_outline,
                                      ),
                                    ),
                                    PopupMenuButton<String>(
                                      tooltip: 'Opciones de conexión',
                                      onSelected: (value) => value == 'edit'
                                          ? edit(connection)
                                          : remove(connection),
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(
                                          value: 'edit',
                                          child: Text('Editar'),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text('Eliminar'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                Text(
                                  databaseTypes[connection['dbType']] ?? '',
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '${connection['host']}:${connection['port']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const Spacer(),
                                Wrap(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (connection['readOnly'] == true)
                                      const Tooltip(
                                        message: 'Solo lectura',
                                        child: Icon(
                                          Icons.lock_outline,
                                          size: 18,
                                        ),
                                      ),
                                    if (connection['isProduction'] == true)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 8),
                                        child: Text(
                                          'Producción',
                                          style: TextStyle(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.error,
                                          ),
                                        ),
                                      ),
                                    TextButton.icon(
                                      onPressed: () {
                                        workspace.select(
                                          connection['id'] as String,
                                        );
                                        widget.onOpen();
                                      },
                                      icon: const Icon(
                                        Icons.arrow_forward,
                                        size: 18,
                                      ),
                                      label: const Text('Explorar'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}
