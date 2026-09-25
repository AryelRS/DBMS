import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';
import '../../core/workspace.dart';
import '../../core/widgets.dart';
import 'sql_parameters.dart';
import 'result_export.dart';

class QueryPage extends StatefulWidget {
  const QueryPage({super.key, required this.workspace});
  final Workspace workspace;
  @override
  State<QueryPage> createState() => _QueryPageState();
}

class _QueryPageState extends State<QueryPage> {
  final sql = TextEditingController();
  final database = TextEditingController();
  final schema = TextEditingController();
  final parameters = TextEditingController();
  bool running = false;
  bool writeMode = false;
  String? executionId;
  String? error;
  Json? result;
  String? lastConnection;
  int offset = 0;
  Json? executedRequest;
  int generation = 0;
  @override
  void dispose() {
    sql.dispose();
    database.dispose();
    schema.dispose();
    parameters.dispose();
    super.dispose();
  }

  Future<void> execute({bool next = false, bool explain = false}) async {
    final connection = widget.workspace.selected;
    if (connection == null || running || (!next && sql.text.trim().isEmpty)) {
      return;
    }
    if (next && executedRequest == null) return;
    final write = (next || explain)
        ? false
        : writeMode && connection['readOnly'] != true;
    PreparedSql? prepared;
    if (!next) {
      try {
        prepared = prepareSql(sql.text.trim(), parameters.text);
      } on FormatException catch (failure) {
        showMessage(context, failure.message);
        return;
      }
    }
    final request = next
        ? Map<String, dynamic>.from(executedRequest!)
        : <String, dynamic>{
            'connectionId': connection['id'],
            'database': database.text.trim(),
            'schema': schema.text.trim(),
            'sql': explain ? 'EXPLAIN ${prepared!.sql}' : prepared!.sql,
            if (prepared.values.isNotEmpty) 'parameters': prepared.values,
            'sourceSql': sql.text.trim(),
            'parametersJson': parameters.text,
            'explain': explain,
            'readOnly': !write,
            'confirmedWrite': write,
            'productionConfirmation':
                write && connection['isProduction'] == true
                ? connection['name']
                : '',
            'pageSize': 50,
          };
    final connectionVersion = generation;
    if (write &&
        !await confirmAction(
          context,
          title: 'Permitir escritura',
          message:
              'La consulta podrá modificar datos. Revisa el SQL antes de continuar.',
          connectionName: connection['isProduction'] == true
              ? connection['name'] as String
              : null,
        )) {
      return;
    }
    if (!mounted ||
        generation != connectionVersion ||
        widget.workspace.selectedId != connection['id']) {
      return;
    }
    final requestGeneration = ++generation;
    final targetOffset = next ? offset + 50 : 0;
    executionId = DateTime.now().microsecondsSinceEpoch.toString();
    request.addAll({'executionId': executionId, 'offset': targetOffset});
    setState(() {
      running = true;
      error = null;
      if (!next) result = null;
    });
    bool success = false;
    String? failure;
    final watch = Stopwatch()..start();
    try {
      final data = jsonMap(
        await widget.workspace.gateway.call('query', request),
      );
      success = true;
      if (mounted &&
          generation == requestGeneration &&
          widget.workspace.selectedId == request['connectionId']) {
        setState(() {
          result = data;
          offset = targetOffset;
          executedRequest = request;
        });
      }
    } catch (exception) {
      failure = exception.toString();
      if (mounted &&
          generation == requestGeneration &&
          widget.workspace.selectedId == request['connectionId']) {
        setState(() => error = failure);
      }
    } finally {
      if (!next && !explain) {
        try {
          await widget.workspace.record({
            'connectionId': request['connectionId'],
            'connectionName': connection['name'],
            'database': request['database'],
            'schema': request['schema'],
            'sql': request['sourceSql'] ?? request['sql'],
            'parametersJson': request['parametersJson'] ?? '',
            'success': success,
            'error': failure,
            'executionTimeMs': watch.elapsedMilliseconds,
          });
        } catch (_) {
          if (mounted) {
            showMessage(
              context,
              'La consulta terminó, pero no se pudo guardar el historial cifrado.',
            );
          }
        }
      }
      if (mounted && generation == requestGeneration) {
        setState(() => running = false);
      }
    }
  }

  Future<void> exportPage(String mode) async {
    if (result == null) return;
    try {
      final message = await const ResultExporter().export(
        result!,
        csv: mode.contains('csv'),
        share: mode.startsWith('share'),
      );
      if (mounted) showMessage(context, message);
    } catch (_) {
      if (mounted) {
        showMessage(context, 'No se pudo exportar la página de resultados.');
      }
    }
  }

  Future<void> cancel() async {
    try {
      await widget.workspace.gateway.call('cancel', {
        'executionId': executionId,
      });
      if (mounted) showMessage(context, 'Cancelación solicitada.');
    } catch (failure) {
      if (mounted) showMessage(context, failure.toString());
    }
  }

  Future<void> saveSnippet() async {
    if (sql.text.trim().isEmpty) {
      showMessage(context, 'Escribe una consulta para guardarla.');
      return;
    }
    final name = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Guardar consulta'),
        scrollable: true,
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nombre'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isNotEmpty) Navigator.pop(context, true);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (accepted == true) {
      widget.workspace.snippets.insert(0, {
        'id': DateTime.now().microsecondsSinceEpoch.toString(),
        'name': name.text.trim(),
        'sql': sql.text,
        'parametersJson': parameters.text,
        'connectionId': widget.workspace.selectedId,
        'database': database.text,
        'schema': schema.text,
      });
      try {
        await widget.workspace.persist();
        if (mounted) {
          showMessage(context, 'Consulta guardada en el dispositivo.');
        }
      } catch (failure) {
        if (mounted) showMessage(context, failure.toString());
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    name.dispose();
  }

  Future<void> library(bool history) async {
    final entries = history
        ? widget.workspace.history
        : widget.workspace.snippets;
    final chosen = await showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  history ? 'Historial local' : 'Consultas guardadas',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Expanded(
                child: entries.isEmpty
                    ? const EmptyState(
                        icon: Icons.history,
                        title: 'Todavía no hay consultas',
                        message:
                            'Las consultas aparecerán aquí cuando las ejecutes o guardes.',
                      )
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (context, index) {
                          final entry = entries[index];
                          return ListTile(
                            leading: Icon(
                              history
                                  ? entry['success'] == true
                                        ? Icons.check_circle_outline
                                        : Icons.error_outline
                                  : Icons.bookmark_outline,
                            ),
                            title: Text(
                              '${entry[history ? 'sql' : 'name']}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              history
                                  ? '${entry['connectionName']} · ${entry['executedAt']}'
                                  : '${entry['sql']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.pop(context, entry),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      final id = chosen['connectionId'] as String?;
      if (!widget.workspace.connections.any(
        (connection) => connection['id'] == id,
      )) {
        showMessage(
          context,
          'La conexión original ya no existe. Selecciona otra conexión para reutilizar el SQL.',
        );
      } else {
        widget.workspace.select(id);
      }
      setState(() {
        lastConnection = widget.workspace.selectedId;
        sql.text = '${chosen['sql']}';
        parameters.text = '${chosen['parametersJson'] ?? ''}';
        database.text = '${chosen['database'] ?? ''}';
        schema.text = '${chosen['schema'] ?? ''}';
        result = null;
        writeMode = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    final connection = workspace.selected;
    if (lastConnection != workspace.selectedId) {
      generation++;
      running = false;
      executionId = null;
      executedRequest = null;
      error = null;
      lastConnection = workspace.selectedId;
      database.text = '${connection?['database'] ?? ''}';
      schema.clear();
      result = null;
      writeMode = false;
    }
    if (connection == null) {
      return const EmptyState(
        icon: Icons.terminal,
        title: 'Elige una conexión',
        message: 'Agrega una conexión en la primera pestaña para comenzar.',
      );
    }
    if (!isRelational(connection)) {
      return EmptyState(
        icon: Icons.data_object,
        title:
            '${databaseTypes[connection['dbType']]} tiene su propio explorador',
        message:
            'Usa Explorar para consultar claves y documentos. La consola SQL está disponible para PostgreSQL, MySQL y SQL Server.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Consola SQL', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: workspace.selectedId,
          key: ValueKey(workspace.selectedId),
          decoration: const InputDecoration(labelText: 'Conexión'),
          items: workspace.connections
              .where(isRelational)
              .map(
                (item) => DropdownMenuItem<String>(
                  value: item['id'] as String,
                  child: Text('${item['name']}'),
                ),
              )
              .toList(),
          onChanged: running ? null : workspace.select,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: 260,
              child: TextField(
                controller: database,
                enabled: !running,
                decoration: const InputDecoration(labelText: 'Base de datos'),
              ),
            ),
            SizedBox(
              width: 220,
              child: TextField(
                controller: schema,
                enabled: !running,
                decoration: const InputDecoration(
                  labelText: 'Esquema (opcional)',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: sql,
          minLines: 6,
          maxLines: 15,
          enabled: !running,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
          decoration: const InputDecoration(
            labelText: 'Consulta SQL',
            hintText: 'SELECT * FROM mi_tabla LIMIT 50;',
          ),
        ),
        ExpansionTile(
          title: const Text('Parámetros JSON'),
          subtitle: const Text(
            'Usa :nombre, \${nombre} o {{nombre}} en el SQL.',
          ),
          tilePadding: EdgeInsets.zero,
          children: [
            TextField(
              controller: parameters,
              enabled: !running,
              minLines: 2,
              maxLines: 8,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Valores de parámetros',
                hintText: '{"nombre": "ejemplo"}',
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
        if (connection['readOnly'] != true)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Permitir escritura'),
            subtitle: const Text('Cada ejecución requiere confirmación.'),
            value: writeMode,
            onChanged: running
                ? null
                : (value) => setState(() => writeMode = value),
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('🔒 Conexión protegida: solo lectura'),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: running ? null : execute,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Ejecutar'),
            ),
            if (['postgres', 'mysql'].contains(connection['dbType']))
              OutlinedButton.icon(
                onPressed: running ? null : () => execute(explain: true),
                icon: const Icon(Icons.account_tree_outlined),
                label: const Text('Plan de ejecución'),
              ),
            if (running)
              OutlinedButton.icon(
                onPressed: cancel,
                icon: const Icon(Icons.stop),
                label: const Text('Cancelar'),
              ),
            OutlinedButton.icon(
              onPressed: running ? null : saveSnippet,
              icon: const Icon(Icons.bookmark_add_outlined),
              label: const Text('Guardar SQL'),
            ),
            TextButton.icon(
              onPressed: running ? null : () => library(true),
              icon: const Icon(Icons.history),
              label: const Text('Historial'),
            ),
            TextButton.icon(
              onPressed: running ? null : () => library(false),
              icon: const Icon(Icons.folder_open),
              label: const Text('Biblioteca'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (running) const LinearProgressIndicator(),
        if (error != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(error!),
            ),
          ),
        if (result != null) ...[
          Text(
            'Resultados · ${result!['execution_time_ms'] ?? 0} ms',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            '${result!['affected_rows'] ?? 0} filas afectadas · Página ${offset ~/ 50 + 1}',
          ),
          const SizedBox(height: 12),
          PopupMenuButton<String>(
            tooltip: 'Exportar la página visible',
            onSelected: exportPage,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'save-csv',
                child: Text('Guardar página CSV'),
              ),
              PopupMenuItem(
                value: 'save-json',
                child: Text('Guardar página JSON'),
              ),
              PopupMenuItem(
                value: 'share-csv',
                child: Text('Compartir página CSV'),
              ),
              PopupMenuItem(
                value: 'share-json',
                child: Text('Compartir página JSON'),
              ),
            ],
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.ios_share),
                  SizedBox(width: 8),
                  Text('Exportar página'),
                ],
              ),
            ),
          ),
          QueryTable(result: result!),
          if (result!['truncated'] == true)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'El resultado alcanzó el límite de filas de esta página.',
              ),
            ),
          if (result!['has_more'] == true && !writeMode)
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                onPressed: running ? null : () => execute(next: true),
                child: const Text('Siguiente página'),
              ),
            ),
        ],
      ],
    );
  }
}

class QueryTable extends StatelessWidget {
  const QueryTable({super.key, required this.result});
  final Json result;
  @override
  Widget build(BuildContext context) {
    final columns = List<String>.from(result['columns'] ?? []);
    final rows = (result['rows'] as List? ?? []);
    if (columns.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('La operación no devolvió columnas.'),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: columns
            .map((column) => DataColumn(label: Text(column)))
            .toList(),
        rows: rows
            .map(
              (row) => DataRow(
                cells: List.generate(columns.length, (index) {
                  final values = row as List;
                  final value = index < values.length ? values[index] : null;
                  return DataCell(
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 300),
                      child: SelectableText(
                        value == null ? 'NULL' : '$value',
                        maxLines: 4,
                      ),
                    ),
                  );
                }),
              ),
            )
            .toList(),
      ),
    );
  }
}
