import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database_gateway.dart';
import '../../../core/workspace.dart';
import '../../../core/widgets.dart';

/// Pestaña «Estructura»: columnas ya cargadas por la página contenedora, más
/// índices y claves foráneas. `TabBarView` no construye una pestaña hasta que
/// se muestra por primera vez, así que la carga de índices/FK es perezosa de
/// forma natural; `AutomaticKeepAliveClientMixin` evita recargarlos cada vez
/// que la persona vuelve a esta pestaña.
class TableStructureTab extends StatefulWidget {
  const TableStructureTab({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
    required this.schema,
    required this.table,
    required this.columns,
  });
  final Workspace workspace;
  final Json connection;
  final String database, schema, table;
  final List<Json> columns;
  @override
  State<TableStructureTab> createState() => TableStructureTabState();
}

class TableStructureTabState extends State<TableStructureTab>
    with AutomaticKeepAliveClientMixin {
  bool busy = true;
  String? error;
  List<Json> indexes = [];
  List<Json> foreignKeys = [];
  @override
  bool get wantKeepAlive => true;

  Json get contextArguments => {
    'connectionId': widget.connection['id'],
    'database': widget.database,
    'schema': widget.schema,
    'table': widget.table,
  };

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final results = await Future.wait([
        widget.workspace.gateway.call('metadata', {
          ...contextArguments,
          'kind': 'indexes',
        }),
        widget.workspace.gateway.call('metadata', {
          ...contextArguments,
          'kind': 'foreign-keys',
        }),
      ]);
      if (!mounted) return;
      setState(() {
        indexes = jsonList(results[0]);
        foreignKeys = jsonList(results[1]);
      });
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> copyName(String name) async {
    await Clipboard.setData(ClipboardData(text: name));
    if (mounted) showMessage(context, 'Nombre copiado.');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Columnas', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        ...widget.columns.map(
          (column) => Card(
            child: ListTile(
              title: Row(
                children: [
                  Flexible(
                    child: Text(
                      '${column['name']}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (column['is_primary_key'] == true) ...[
                    const SizedBox(width: 6),
                    const Tooltip(
                      message: 'Clave primaria',
                      child: Icon(Icons.key, size: 16),
                    ),
                  ],
                ],
              ),
              subtitle: Text(
                [
                  '${column['data_type']}',
                  column['is_nullable'] == true
                      ? 'Permite NULL'
                      : 'No permite NULL',
                  if ('${column['column_default'] ?? ''}'.isNotEmpty)
                    'Predeterminado: ${column['column_default']}',
                  if (column['extra'] == 'YES') 'Autoincremento',
                  if ('${column['comment'] ?? ''}'.isNotEmpty)
                    '${column['comment']}',
                ].join(' · '),
              ),
              trailing: IconButton(
                tooltip: 'Copiar nombre de columna',
                onPressed: () => copyName('${column['name']}'),
                icon: const Icon(Icons.copy, size: 18),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text('Índices', style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            IconButton(
              tooltip: 'Actualizar estructura',
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(error!),
                  OutlinedButton(
                    onPressed: load,
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          ),
        if (!busy && error == null && indexes.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Sin índices visibles.'),
          ),
        ...indexes.map(
          (index) => Card(
            child: ListTile(
              title: Text('${index['name']}'),
              subtitle: Text(
                '${(index['columns'] as List? ?? const []).join(', ')}'
                '${index['is_unique'] == true ? ' · Único' : ''}',
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text('Claves foráneas', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (!busy && error == null && foreignKeys.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Sin claves foráneas visibles.'),
          ),
        ...foreignKeys.map((key) {
          final target = [
            key['ref_schema'],
            key['ref_table'],
          ].where((value) => '${value ?? ''}'.isNotEmpty).join('.');
          return Card(
            child: ListTile(
              title: Text('${key['name']}'),
              subtitle: Text('${key['column']} → $target.${key['ref_column']}'),
            ),
          );
        }),
      ],
    );
  }
}
