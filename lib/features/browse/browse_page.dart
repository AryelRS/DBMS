import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';
import '../../core/workspace.dart';
import '../../core/widgets.dart';
import 'nosql/nosql_actions_page.dart';
import 'relational/table_data_page.dart';
import 'relational/table_ddl.dart';
import 'relational/table_designer_page.dart';
import 'relational/table_sql.dart';
import 'relational/diagnostics_page.dart';

class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key, required this.workspace});
  final Workspace workspace;
  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  static const pageSize = 50;
  final filter = TextEditingController();
  String? connectionId;
  String database = '';
  String schema = '';
  String collection = '';
  String level = 'databases';
  String cursor = '0';
  int offset = 0;
  bool more = false;
  bool truncated = false;
  bool busy = false;
  String? error;
  List<dynamic>? entries;
  int generation = 0;
  @override
  void dispose() {
    filter.dispose();
    super.dispose();
  }

  void reset() {
    generation++;
    connectionId = widget.workspace.selectedId;
    database = '${widget.workspace.selected?['database'] ?? ''}';
    schema = '';
    collection = '';
    cursor = '0';
    offset = 0;
    filter.clear();
    level = 'databases';
    entries = null;
    error = null;
    busy = false;
    more = false;
    truncated = false;
  }

  Future<void> load({bool next = false}) async {
    final connection = widget.workspace.selected;
    if (connection == null) return;
    final requestGeneration = ++generation;
    setState(() {
      busy = true;
      error = null;
    });
    final type = connection['dbType'];
    // El nivel «tablas» pide un resultado de más (centinela) para saber si
    // hay una página siguiente sin que el puente devuelva ese dato aparte.
    final tablesLevel = isRelational(connection) && level == 'tables';
    final params = <String, dynamic>{
      'connectionId': connection['id'],
      'database': database,
      'schema': schema,
      'limit': tablesLevel ? pageSize + 1 : pageSize,
      'offset': next ? offset + pageSize : 0,
    };
    try {
      dynamic result;
      if (isRelational(connection)) {
        result = await widget.workspace.gateway.call('metadata', {
          ...params,
          'kind': level,
          'table': collection,
          'filter': filter.text.trim(),
        });
      } else if (type == 'redis') {
        result = await widget.workspace.gateway.call('redis', {
          ...params,
          'database': database.isEmpty ? '0' : database,
          'action': 'scan',
          'cursor': next ? cursor : '0',
          'pattern': filter.text.isEmpty ? '*' : filter.text,
          'count': 100,
        });
      } else if (type == 'mongodb') {
        result = await widget.workspace.gateway.call('mongo', {
          ...params,
          'action': level,
          'collection': collection,
          'filter': filter.text.trim().isEmpty ? '{}' : filter.text.trim(),
        });
      } else {
        result = await widget.workspace.gateway.call('etcd', {
          ...params,
          'action': 'list',
          'prefix': filter.text,
          'limit': 200,
        });
      }
      if (!mounted || generation != requestGeneration) return;
      setState(() {
        if (result is List) {
          var list = List<dynamic>.from(result);
          final hasMore = tablesLevel && list.length > pageSize;
          if (hasMore) list = list.take(pageSize).toList();
          final search = filter.text.trim().toLowerCase();
          entries = list.where((entry) {
            final name = entry is Map ? '${entry['name'] ?? ''}' : '$entry';
            return search.isEmpty || name.toLowerCase().contains(search);
          }).toList();
          more = hasMore;
          truncated = false;
        } else {
          final data = jsonMap(result);
          entries =
              (data['keys'] ?? data['documents'] ?? data['entries'] ?? [])
                  as List;
          cursor = '${data['cursor'] ?? '0'}';
          truncated = type == 'etcd' && data['more'] == true;
          more = type == 'redis' ? cursor != '0' : data['hasMore'] == true;
        }
        offset = next ? offset + pageSize : 0;
      });
    } catch (failure) {
      if (mounted && generation == requestGeneration) {
        setState(() => error = failure.toString());
      }
    } finally {
      if (mounted && generation == requestGeneration) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> editNoSql([dynamic entry]) async {
    final connection = widget.workspace.selected;
    if (connection == null) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NoSqlActionsPage(
          workspace: widget.workspace,
          connection: Map<String, dynamic>.from(connection),
          database: connection['dbType'] == 'redis' && database.isEmpty
              ? '0'
              : database,
          collection: collection,
          entry: entry,
        ),
      ),
    );
    if (mounted &&
        changed == true &&
        widget.workspace.selectedId == connection['id']) {
      await load();
    }
  }

  Future<void> open(dynamic entry) async {
    final connection = widget.workspace.selected!;
    final type = connection['dbType'];
    final name = entry is Map ? '${entry['name'] ?? entry['key']}' : '$entry';
    if (isRelational(connection)) {
      if (level == 'databases') {
        setState(() {
          database = name;
          level = type == 'mysql' ? 'tables' : 'schemas';
          filter.clear();
        });
        await load();
      } else if (level == 'schemas') {
        setState(() {
          schema = name;
          level = 'tables';
          filter.clear();
        });
        await load();
      } else if (level == 'tables') {
        final tableType = entry is Map ? '${entry['table_type'] ?? ''}' : '';
        final changed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => TablePage(
              workspace: widget.workspace,
              connection: Map<String, dynamic>.from(connection),
              database: database,
              schema: schema,
              table: name,
              isView: isViewType(tableType),
            ),
          ),
        );
        if (mounted &&
            changed == true &&
            widget.workspace.selectedId == connection['id']) {
          await load();
        }
      }
    } else if (type == 'mongodb') {
      if (level == 'databases') {
        setState(() {
          database = name;
          level = 'collections';
          filter.clear();
        });
        await load();
      } else if (level == 'collections') {
        setState(() {
          collection = name;
          level = 'documents';
          filter.clear();
        });
        await load();
      } else {
        await editNoSql(entry);
      }
    } else if (type == 'redis') {
      setState(() => busy = true);
      try {
        final value = await widget.workspace.gateway.call('redis', {
          'connectionId': connection['id'],
          'database': database.isEmpty ? '0' : database,
          'action': 'detail',
          'key': name,
        });
        if (mounted && widget.workspace.selectedId == connection['id']) {
          await editNoSql(value);
        }
      } catch (failure) {
        if (mounted) showMessage(context, failure.toString());
      } finally {
        if (mounted) setState(() => busy = false);
      }
    } else {
      await editNoSql(entry);
    }
  }

  Future<void> newTable() async {
    final connection = widget.workspace.selected;
    if (connection == null) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TableDesignerPage(
          workspace: widget.workspace,
          connection: Map<String, dynamic>.from(connection),
          database: database,
          schema: schema,
        ),
      ),
    );
    if (mounted &&
        changed == true &&
        widget.workspace.selectedId == connection['id']) {
      await load();
    }
  }

  void back() {
    setState(() {
      filter.clear();
      switch (level) {
        case 'tables':
          level = widget.workspace.selected?['dbType'] == 'mysql'
              ? 'databases'
              : 'schemas';
          schema = '';
        case 'documents':
          level = 'collections';
          collection = '';
        default:
          level = 'databases';
          database = '';
      }
    });
    load();
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    if (connectionId != workspace.selectedId) reset();
    final connection = workspace.selected;
    if (connection == null) {
      return const EmptyState(
        icon: Icons.account_tree_outlined,
        title: 'Explora tus bases de datos',
        message:
            'Crea una conexión para navegar por tablas, documentos y claves.',
      );
    }
    final type = connection['dbType'];
    final label = {
      'databases': 'Bases de datos',
      'schemas': 'Esquemas',
      'tables': 'Tablas',
      'collections': 'Colecciones',
      'documents': 'Documentos',
    }[level]!;
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Explorador',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                isExpanded: true,
                key: ValueKey(workspace.selectedId),
                initialValue: workspace.selectedId,
                decoration: const InputDecoration(labelText: 'Conexión'),
                items: workspace.connections
                    .map(
                      (item) => DropdownMenuItem<String>(
                        value: item['id'] as String,
                        child: Text(
                          '${item['name']} · ${databaseTypes[item['dbType']]}',
                        ),
                      ),
                    )
                    .toList(),
                onChanged: busy ? null : workspace.select,
              ),
              const SizedBox(height: 16),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (level != 'databases')
                    IconButton(
                      tooltip: 'Subir un nivel',
                      onPressed: busy ? null : back,
                      icon: const Icon(Icons.arrow_back),
                    ),
                  Text(
                    type == 'redis' || type == 'etcd' ? 'Claves' : label,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    [
                      database,
                      schema,
                      collection,
                    ].where((value) => value.isNotEmpty).join(' / '),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (isRelational(connection))
                    OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => DiagnosticsPage(
                                  workspace: workspace,
                                  connection: Map<String, dynamic>.from(
                                    connection,
                                  ),
                                  database: database,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.monitor_heart_outlined),
                      label: const Text('Diagnósticos'),
                    ),
                  if (isRelational(connection) &&
                      level == 'tables' &&
                      connection['readOnly'] != true &&
                      supportsTableDesigner(type))
                    FilledButton.icon(
                      onPressed: busy ? null : newTable,
                      icon: const Icon(Icons.add),
                      label: const Text('Nueva tabla'),
                    ),
                  if (!isRelational(connection) &&
                      connection['readOnly'] != true &&
                      (type != 'mongodb' || level == 'documents'))
                    FilledButton.icon(
                      onPressed: busy ? null : () => editNoSql(),
                      icon: const Icon(Icons.add),
                      label: Text(
                        type == 'mongodb' ? 'Nuevo documento' : 'Nueva clave',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: filter,
                enabled: !busy,
                onSubmitted: (_) => load(),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: type == 'redis'
                      ? 'Patrón de claves (por ejemplo, usuario:*)'
                      : type == 'etcd'
                      ? 'Prefijo de claves'
                      : type == 'mongodb' && level == 'documents'
                      ? 'Filtro JSON (opcional)'
                      : 'Filtro de nombre',
                  suffixIcon: IconButton(
                    tooltip: 'Cargar datos',
                    onPressed: busy ? null : load,
                    icon: const Icon(Icons.refresh),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        SizedBox(
          child: error != null
              ? EmptyState(
                  icon: Icons.error_outline,
                  title: 'No pudimos cargar los datos',
                  message: error!,
                  action: OutlinedButton(
                    onPressed: load,
                    child: const Text('Reintentar'),
                  ),
                )
              : entries == null
              ? EmptyState(
                  icon: Icons.travel_explore,
                  title: 'Todo listo para explorar',
                  message: 'Carga los datos de la conexión seleccionada.',
                  action: FilledButton.icon(
                    onPressed: busy ? null : load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Cargar datos'),
                  ),
                )
              : entries!.isEmpty
              ? const EmptyState(
                  icon: Icons.inbox_outlined,
                  title: 'Sin resultados',
                  message:
                      'No hay elementos para este filtro o nivel. En Redis, el recorrido puede continuar aunque una página esté vacía.',
                )
              : ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: entries!.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final entry = entries![index];
                    final title = entry is Map
                        ? '${entry['name'] ?? entry['key'] ?? entry}'
                        : '$entry';
                    final rawTableType = level == 'tables' && entry is Map
                        ? '${entry['table_type'] ?? ''}'
                        : '';
                    final isView =
                        rawTableType.isNotEmpty && isViewType(rawTableType);
                    final subtitle =
                        level == 'tables' && rawTableType.isNotEmpty
                        ? tableTypeLabel(rawTableType)
                        : entry is Map
                        ? '${entry['data_type'] ?? entry['value'] ?? ''}'
                        : '';
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      leading: Icon(
                        type == 'redis' || type == 'etcd'
                            ? Icons.key
                            : level == 'documents'
                            ? Icons.description_outlined
                            : level == 'tables' && isView
                            ? Icons.visibility_outlined
                            : Icons.table_chart_outlined,
                      ),
                      title: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: subtitle.isEmpty
                          ? null
                          : Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: busy ? null : () => open(entry),
                    );
                  },
                ),
        ),
        if (truncated)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Text(
              'Se muestran hasta 200 claves. Hay más resultados; utiliza un prefijo más específico.',
            ),
          ),
        if (more)
          Padding(
            padding: const EdgeInsets.all(12),
            child: OutlinedButton(
              onPressed: busy ? null : () => load(next: true),
              child: const Text('Siguiente página'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Text(
            isRelational(connection)
                ? 'Toca una tabla o vista para ver sus datos; la edición depende de la conexión y de si tiene clave primaria.'
                : 'Exploración de claves y documentos. Toca un elemento para verlo o editarlo según los permisos de la conexión.',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }
}
