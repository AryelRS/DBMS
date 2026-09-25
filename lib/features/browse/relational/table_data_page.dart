import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/database_gateway.dart';
import '../../../core/workspace.dart';
import '../../../core/widgets.dart';
import 'table_sql.dart';

class TableDataPage extends StatefulWidget {
  const TableDataPage({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
    required this.schema,
    required this.table,
  });
  final Workspace workspace;
  final Json connection;
  final String database, schema, table;
  @override
  State<TableDataPage> createState() => _TableDataPageState();
}

class _TableDataPageState extends State<TableDataPage> {
  static const pageSize = 30;
  List<Json> columns = [];
  List<String> names = [];
  List<List<dynamic>> rows = [];
  final List<Json> changes = [];
  int offset = 0;
  bool busy = true, more = false;
  String? error;
  bool get hasKey => columns.any((column) => column['is_primary_key'] == true);
  bool get editable => widget.connection['readOnly'] != true && hasKey;
  Json get contextArguments => {
    'connectionId': widget.connection['id'],
    'database': widget.database,
    'schema': widget.schema,
    'table': widget.table,
  };

  @override
  void initState() {
    super.initState();
    load(0);
  }

  Future<void> load(int requestedOffset) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final metadata = jsonList(
        await widget.workspace.gateway.call('metadata', {
          ...contextArguments,
          'kind': 'columns',
        }),
      );
      if (metadata.isEmpty) {
        throw const DatabaseException(
          'La tabla no tiene columnas visibles o ya no existe.',
        );
      }
      final result = jsonMap(
        await widget.workspace.gateway.call('query', {
          ...contextArguments,
          'sql': tableSelectSql(
            type: widget.connection['dbType'] as String,
            schema: widget.schema,
            table: widget.table,
            columns: metadata,
            offset: requestedOffset,
          ),
          'readOnly': true,
          'offset': 0,
          'pageSize': pageSize + 1,
          'executionId': 'tabla-${DateTime.now().microsecondsSinceEpoch}',
        }),
      );
      if (!mounted) return;
      final loaded = (result['rows'] as List)
          .map((row) => List<dynamic>.from(row as List))
          .toList();
      setState(() {
        columns = metadata;
        names = List<String>.from(result['columns'] as List);
        rows = loaded.take(pageSize).toList();
        offset = requestedOffset;
        more = loaded.length > pageSize || result['has_more'] == true;
      });
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Json primaryKey(List<dynamic> row) => {
    for (final column in columns.where(
      (column) => column['is_primary_key'] == true,
    ))
      column['name'] as String: row[names.indexOf(column['name'] as String)],
  };
  bool canLocate(List<dynamic> row) => columns
      .where((column) => column['is_primary_key'] == true)
      .every((column) {
        final index = names.indexOf(column['name'] as String);
        return index >= 0 && index < row.length && row[index] != null;
      });
  bool staged(List<dynamic> row) =>
      canLocate(row) &&
      changes.any(
        (change) =>
            change['primaryKey'] != null &&
            jsonEncode(change['primaryKey']) == jsonEncode(primaryKey(row)),
      );

  Future<void> edit({List<dynamic>? row}) async {
    if (!editable || busy || changes.length >= 100) return;
    final values = await showDialog<Json>(
      context: context,
      builder: (_) => _RowEditor(columns: columns, names: names, row: row),
    );
    if (!mounted || values == null) return;
    setState(
      () => changes.add({
        'kind': row == null ? 'insert' : 'update',
        'values': values,
        if (row != null) 'primaryKey': primaryKey(row),
      }),
    );
  }

  void delete(List<dynamic> row) {
    if (!editable || busy || changes.length >= 100 || !canLocate(row)) return;
    setState(
      () => changes.add({'kind': 'delete', 'primaryKey': primaryKey(row)}),
    );
  }

  Future<void> commit() async {
    if (busy || !editable || changes.isEmpty) return;
    final snapshot = changes
        .map((change) => Map<String, dynamic>.from(change))
        .toList();
    final accepted = await confirmAction(
      context,
      title: 'Confirmar transacción',
      message:
          '${snapshot.length} cambios en ${widget.database} / ${widget.schema} / ${widget.table}. '
          'Android volverá a validar los metadatos y enviará todos los cambios en una transacción. '
          'Si alguno falla, se revertirá el conjunto. Las filas se localizan por su clave primaria; '
          'otros usuarios pueden haber cambiado sus valores.\n\n${const JsonEncoder.withIndent('  ').convert(snapshot)}',
      connectionName: widget.connection['isProduction'] == true
          ? '${widget.connection['name']}'
          : null,
    );
    if (!mounted || !accepted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = jsonMap(
        await widget.workspace.gateway.call('tableTransaction', {
          ...contextArguments,
          'changes': snapshot,
          'confirmedWrite': true,
          'productionConfirmation': widget.connection['isProduction'] == true
              ? widget.connection['name']
              : '',
        }),
      );
      if (result['committed'] != true) {
        throw const DatabaseException(
          'El motor no confirmó la transacción. Revisa la base antes de reintentar.',
        );
      }
      if (!mounted) return;
      setState(changes.clear);
      showMessage(
        context,
        'Transacción confirmada: ${result['affectedRows']} filas afectadas.',
      );
      await load(offset);
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = failure.toString();
          busy = false;
        });
      }
    }
  }

  Future<void> leave() async {
    if (busy) return;
    if (changes.isNotEmpty) {
      final accepted = await confirmAction(
        context,
        title: 'Descartar cambios pendientes',
        message:
            'Los ${changes.length} cambios todavía no se han enviado a la base.',
      );
      if (!mounted || !accepted) return;
      setState(changes.clear);
      // PopScope debe recibir primero el nuevo estado de la cola.
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy && changes.isEmpty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) leave();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.table),
        actions: [
          IconButton(
            tooltip: 'Actualizar tabla',
            onPressed: busy || changes.isNotEmpty ? null : () => load(offset),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${widget.connection['name']} · ${widget.database} / ${widget.schema}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(error!),
              ),
            ),
          if (!busy && columns.isEmpty)
            OutlinedButton(
              onPressed: () => load(0),
              child: const Text('Reintentar'),
            ),
          if (columns.isNotEmpty) ...[
            Text(
              editable
                  ? 'Los cambios quedan pendientes hasta revisar y confirmar la transacción.'
                  : widget.connection['readOnly'] == true
                  ? 'Conexión de solo lectura.'
                  : 'La tabla no tiene clave primaria; la edición está deshabilitada.',
            ),
            if (!hasKey)
              const Text(
                'Sin clave primaria, el orden entre páginas puede variar.',
              ),
            const Text(
              'La paginación no mantiene una instantánea: cambios concurrentes pueden desplazar filas.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: !busy && editable && changes.length < 100
                      ? () => edit()
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Insertar fila'),
                ),
                OutlinedButton(
                  onPressed: busy || changes.isNotEmpty || offset == 0
                      ? null
                      : () => load(offset - pageSize),
                  child: const Text('Anterior'),
                ),
                OutlinedButton(
                  onPressed: busy || changes.isNotEmpty || !more
                      ? null
                      : () => load(offset + pageSize),
                  child: const Text('Siguiente'),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Página ${offset ~/ pageSize + 1} · ${rows.length} filas',
              ),
            ),
            if (rows.isEmpty)
              const Text('La tabla o página no contiene filas.'),
            if (names.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: [
                    const DataColumn(label: Text('Acciones')),
                    ...names.map((name) => DataColumn(label: Text(name))),
                  ],
                  rows: rows.map((row) {
                    final queued = staged(row);
                    final enabled =
                        !busy &&
                        editable &&
                        canLocate(row) &&
                        !queued &&
                        changes.length < 100;
                    return DataRow(
                      cells: [
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (queued)
                                const Text('Pendiente')
                              else ...[
                                IconButton(
                                  tooltip: 'Editar fila',
                                  onPressed: enabled
                                      ? () => edit(row: row)
                                      : null,
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                                IconButton(
                                  tooltip: 'Preparar eliminación',
                                  onPressed: enabled ? () => delete(row) : null,
                                  icon: const Icon(Icons.delete_outline),
                                ),
                              ],
                            ],
                          ),
                        ),
                        ...List.generate(
                          names.length,
                          (index) => DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 260),
                              child: SelectableText(
                                index >= row.length || row[index] == null
                                    ? 'NULL'
                                    : '${row[index]}',
                                maxLines: 3,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ExpansionTile(
              title: const Text('Columnas y tipos'),
              children: columns
                  .map(
                    (column) => ListTile(
                      title: Text('${column['name']}'),
                      subtitle: Text(
                        '${column['data_type']} · ${column['is_primary_key'] == true ? 'Clave primaria · ' : ''}${column['is_nullable'] == true ? 'Permite NULL' : 'No permite NULL'}',
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          if (changes.isNotEmpty) ...[
            const Divider(),
            Text(
              'Cambios pendientes (${changes.length}/100)',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            ...changes.asMap().entries.map(
              (entry) => Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${entry.key + 1}. ${{'insert': 'Insertar', 'update': 'Actualizar', 'delete': 'Eliminar'}[entry.value['kind']]}',
                      ),
                      SelectableText(
                        const JsonEncoder.withIndent('  ').convert(entry.value),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() => changes.removeAt(entry.key)),
                        child: const Text('Quitar cambio'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            FilledButton(
              onPressed: busy ? null : commit,
              child: const Text('Revisar y confirmar'),
            ),
          ],
        ],
      ),
    ),
  );
}

class _RowEditor extends StatefulWidget {
  const _RowEditor({required this.columns, required this.names, this.row});
  final List<Json> columns;
  final List<String> names;
  final List<dynamic>? row;
  @override
  State<_RowEditor> createState() => _RowEditorState();
}

class _RowEditorState extends State<_RowEditor> {
  final Map<String, TextEditingController> controllers = {};
  final Map<String, String> modes = {};
  String? error;
  bool get inserting => widget.row == null;
  @override
  void initState() {
    super.initState();
    for (final column in widget.columns) {
      final name = column['name'] as String;
      final index = widget.names.indexOf(name);
      final value = !inserting && index >= 0 && index < widget.row!.length
          ? widget.row![index]
          : null;
      controllers[name] = TextEditingController(
        text: value == null ? '' : '$value',
      );
      modes[name] = 'omit';
    }
  }

  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  void save() {
    final values = <String, dynamic>{};
    for (final column in widget.columns) {
      final name = column['name'] as String;
      if (modes[name] == 'null') values[name] = null;
      if (modes[name] == 'value') values[name] = controllers[name]!.text;
    }
    if (!inserting && values.isEmpty) {
      setState(() => error = 'Selecciona al menos un campo para modificar.');
      return;
    }
    Navigator.pop(context, values);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(inserting ? 'Preparar inserción' : 'Preparar actualización'),
    scrollable: true,
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            inserting
                ? 'Omitir utiliza el valor predeterminado de la base. NULL y texto vacío son valores distintos.'
                : 'Solo se enviarán los campos elegidos. La clave primaria no se modifica.',
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ...widget.columns.map((column) {
            final name = column['name'] as String;
            final locked = !inserting && column['is_primary_key'] == true;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$name · ${column['data_type']}'),
                  if (locked)
                    SelectableText('Clave primaria: ${controllers[name]!.text}')
                  else ...[
                    DropdownButtonFormField<String>(
                      initialValue: modes[name],
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Acción para $name',
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'omit',
                          child: Text(
                            inserting ? 'Omitir (predeterminado)' : 'Conservar',
                          ),
                        ),
                        const DropdownMenuItem(
                          value: 'value',
                          child: Text('Asignar valor'),
                        ),
                        if (column['is_nullable'] == true)
                          const DropdownMenuItem(
                            value: 'null',
                            child: Text('Asignar NULL'),
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => modes[name] = value!),
                    ),
                    if (modes[name] == 'value')
                      TextField(
                        controller: controllers[name],
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: 'Valor de $name',
                        ),
                        maxLines: 3,
                        minLines: 1,
                      ),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: save, child: const Text('Añadir a pendientes')),
    ],
  );
}
