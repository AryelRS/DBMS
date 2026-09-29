import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database_gateway.dart';
import '../../../core/adaptive.dart';
import '../../../core/app_theme.dart';
import '../../../core/ui.dart';
import '../../../core/workspace.dart';
import '../../../core/workspace_navigation.dart';
import '../../../core/widgets.dart';
import '../../../core/cell_value.dart';
import '../../../core/full_export.dart';
import '../../query/result_export.dart';
import 'table_sql.dart';
import 'table_structure_tab.dart';

/// Página de una tabla o vista con pestañas «Datos» y «Estructura». Las
/// vistas se pueden consultar pero no editar.
class TablePage extends StatefulWidget {
  const TablePage({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
    required this.schema,
    required this.table,
    this.isView = false,
  });
  final Workspace workspace;
  final Json connection;
  final String database, schema, table;
  final bool isView;
  @override
  State<TablePage> createState() => _TablePageState();
}

class _TablePageState extends State<TablePage>
    with SingleTickerProviderStateMixin {
  late final tabController = TabController(length: 2, vsync: this);
  final dataKey = GlobalKey<_DataTabState>();
  final structureKey = GlobalKey<TableStructureTabState>();
  List<Json> columns = [];
  bool busy = true;
  String? error;
  bool get hasKey => columns.any((column) => column['is_primary_key'] == true);
  bool get editable =>
      !widget.isView && widget.connection['readOnly'] != true && hasKey;
  Json get contextArguments => {
    'connectionId': widget.connection['id'],
    'database': widget.database,
    'schema': widget.schema,
    'table': widget.table,
  };

  @override
  void initState() {
    super.initState();
    loadColumns();
  }

  WorkspaceNavigation? navigation;
  Route<dynamic>? guardedRoute;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (guardedRoute != null) navigation?.guards.remove(guardedRoute);
    navigation = WorkspaceNavigation.maybeOf(context);
    guardedRoute = ModalRoute.of(context);
    if (guardedRoute != null) {
      navigation?.guards[guardedRoute!] = prepareToLeave;
    }
  }

  @override
  void dispose() {
    if (guardedRoute != null) navigation?.guards.remove(guardedRoute);
    tabController.dispose();
    super.dispose();
  }

  Future<void> loadColumns() async {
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
      if (!mounted) return;
      setState(() => columns = metadata);
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openConsole() async {
    if (!await prepareToLeave() || !mounted) return;
    final type = widget.connection['dbType'] as String;
    final sql = openTableConsoleSql(type, widget.schema, widget.table);
    // Vacía la pila para volver a la navegación principal antes de saltar a
    // la consola, que vive en otra pestaña de la barra inferior/lateral.
    Navigator.of(context).popUntil((route) => route.isFirst);
    widget.workspace.openInConsole(
      connectionId: widget.connection['id'] as String,
      sql: sql,
      database: widget.database,
      schema: widget.schema,
    );
  }

  Future<void> copyName() async {
    await Clipboard.setData(ClipboardData(text: widget.table));
    if (mounted) showMessage(context, 'Nombre copiado.');
  }

  /// Tras una operación de estructura que cambia columnas (añadir, renombrar
  /// o eliminar una), vuelve a cargar metadatos y la primera página de datos:
  /// ambas pestañas comparten la lista de columnas de este estado.
  Future<void> reloadAfterStructureChange() async {
    await loadColumns();
    if (!mounted) return;
    final data = dataKey.currentState;
    if (data != null) await data.load(0);
  }

  /// La tabla dejó de existir con ese nombre (se renombró o se eliminó):
  /// vuelve al explorador, que recarga el nivel de tablas.
  void leaveAfterTableGone() {
    if (mounted) Navigator.pop(context, true);
  }

  Future<bool> prepareToLeave() async {
    final dataState = dataKey.currentState;
    if (dataState?.busy == true) return false;
    if (dataState != null && dataState.changes.isNotEmpty) {
      final accepted = await confirmAction(
        context,
        title: 'Descartar cambios pendientes',
        message:
            'Los ${dataState.changes.length} cambios todavía no se han enviado a la base.',
      );
      if (!mounted || !accepted) return false;
      dataState.setState(dataState.changes.clear);
      // PopScope debe recibir primero el nuevo estado de la cola.
      await WidgetsBinding.instance.endOfFrame;
    }
    return mounted;
  }

  Future<void> leave() async {
    if (await prepareToLeave() && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // La cola vive en el hijo y cambia sin reconstruir esta página. Resolver
    // la salida con su estado actual evita descartar cambios por un canPop obsoleto.
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) leave();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isView ? '${widget.table} · Vista' : widget.table,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        bottom: busy || error != null || columns.isEmpty
            ? null
            : TabBar(
                controller: tabController,
                tabs: const [
                  Tab(text: 'Datos'),
                  Tab(text: 'Estructura'),
                ],
              ),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: busy
                ? null
                : () {
                    if (tabController.index == 0) {
                      final data = dataKey.currentState;
                      if (data != null && !data.busy) data.load(data.offset);
                    } else {
                      final structure = structureKey.currentState;
                      if (structure != null && !structure.busy) {
                        structure.load();
                      }
                    }
                  },
            icon: const Icon(Icons.refresh),
          ),
          PopupMenuButton<String>(
            tooltip: 'Más acciones',
            onSelected: (value) {
              if (value == 'console') openConsole();
              if (value == 'copy') copyName();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'console', child: Text('Abrir en consola')),
              PopupMenuItem(value: 'copy', child: Text('Copiar nombre')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${widget.connection['name']} · ${widget.database} / ${widget.schema}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          if (busy) const LinearProgressIndicator(),
          Expanded(
            child: error != null
                ? EmptyState(
                    icon: Icons.error_outline,
                    title: 'No pudimos cargar la tabla',
                    message: error!,
                    action: OutlinedButton(
                      onPressed: loadColumns,
                      child: const Text('Reintentar'),
                    ),
                  )
                : busy && columns.isEmpty
                ? const SizedBox()
                : columns.isEmpty
                ? EmptyState(
                    icon: Icons.table_chart_outlined,
                    title: 'Sin columnas visibles',
                    message:
                        'La tabla no tiene columnas visibles o ya no existe.',
                    action: OutlinedButton(
                      onPressed: loadColumns,
                      child: const Text('Reintentar'),
                    ),
                  )
                : TabBarView(
                    controller: tabController,
                    children: [
                      _DataTab(
                        key: dataKey,
                        workspace: widget.workspace,
                        connection: widget.connection,
                        database: widget.database,
                        schema: widget.schema,
                        table: widget.table,
                        columns: columns,
                        editable: editable,
                        isView: widget.isView,
                      ),
                      TableStructureTab(
                        key: structureKey,
                        workspace: widget.workspace,
                        connection: widget.connection,
                        database: widget.database,
                        schema: widget.schema,
                        table: widget.table,
                        columns: columns,
                        isView: widget.isView,
                        onColumnsChanged: reloadAfterStructureChange,
                        onTableGone: leaveAfterTableGone,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    ),
  );
}

class _DataTab extends StatefulWidget {
  const _DataTab({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
    required this.schema,
    required this.table,
    required this.columns,
    required this.editable,
    required this.isView,
  });
  final Workspace workspace;
  final Json connection;
  final String database, schema, table;
  final List<Json> columns;
  final bool editable;
  final bool isView;
  @override
  State<_DataTab> createState() => _DataTabState();
}

class _DataTabState extends State<_DataTab> with AutomaticKeepAliveClientMixin {
  static const pageSizes = [20, 30, 50, 100];
  int pageSize = 30;
  List<String> names = [];
  List<List<dynamic>> rows = [];
  final List<Json> changes = [];
  final List<ColumnFilter> filters = [];
  String? sortColumn;
  String sortDirection = 'none';
  int offset = 0;
  bool busy = true, more = false;
  String? error;
  int? selectedRow;
  final horizontalScroll = ScrollController();
  final verticalScroll = ScrollController();
  @override
  bool get wantKeepAlive => true;
  bool get hasKey =>
      widget.columns.any((column) => column['is_primary_key'] == true);
  String get explanation => widget.isView
      ? 'Las vistas se pueden consultar, pero no se editan.'
      : widget.editable
      ? 'Los cambios quedan pendientes hasta revisar y confirmar la transacción.'
      : widget.connection['readOnly'] == true
      ? 'Conexión de solo lectura: la edición está deshabilitada.'
      : 'La tabla no tiene clave primaria; la edición está deshabilitada.';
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

  @override
  void dispose() {
    horizontalScroll.dispose();
    verticalScroll.dispose();
    super.dispose();
  }

  Future<void> load(int requestedOffset) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final query = buildTableQuery(
        type: widget.connection['dbType'] as String,
        schema: widget.schema,
        table: widget.table,
        columns: widget.columns,
        filters: filters,
        sortColumn: sortColumn,
        sortDirection: sortDirection,
        offset: requestedOffset,
        limit: pageSize + 1,
      );
      final result = jsonMap(
        await widget.workspace.gateway.call('query', {
          ...contextArguments,
          'sql': query.sql,
          'parameters': query.parameters,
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
        names = List<String>.from(result['columns'] as List);
        rows = loaded.take(pageSize).toList();
        offset = requestedOffset;
        selectedRow = null;
        more = loaded.length > pageSize || result['has_more'] == true;
      });
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Json primaryKey(List<dynamic> row) => {
    for (final column in widget.columns.where(
      (column) => column['is_primary_key'] == true,
    ))
      column['name'] as String: row[names.indexOf(column['name'] as String)],
  };
  bool canLocate(List<dynamic> row) => widget.columns
      .where((column) => column['is_primary_key'] == true)
      .every((column) {
        final index = names.indexOf(column['name'] as String);
        return index >= 0 && index < row.length && row[index] != null;
      });
  Json? pendingUpdate(List<dynamic> row) {
    final pk = jsonEncode(primaryKey(row));
    for (final change in changes) {
      if (change['kind'] == 'update' &&
          jsonEncode(change['primaryKey']) == pk) {
        return change;
      }
    }
    return null;
  }

  bool pendingDelete(List<dynamic> row) {
    final pk = jsonEncode(primaryKey(row));
    return changes.any(
      (change) =>
          change['kind'] == 'delete' && jsonEncode(change['primaryKey']) == pk,
    );
  }

  /// Fusiona la edición de un campo con el cambio `update` existente de la
  /// fila (localizada por su clave primaria original). Si el valor vuelve al
  /// original, el campo se retira del cambio; si el cambio queda vacío, se
  /// descarta por completo.
  void mergeFieldChange({
    required List<dynamic> row,
    required String column,
    required bool isNull,
    required String text,
    required dynamic original,
  }) {
    final pk = primaryKey(row);
    final encodedPk = jsonEncode(pk);
    final newValue = isNull ? null : text;
    final unchanged = isNull
        ? original == null
        : (original != null && '$original' == text);
    final index = changes.indexWhere(
      (change) =>
          change['kind'] == 'update' &&
          jsonEncode(change['primaryKey']) == encodedPk,
    );
    if (index == -1) {
      if (unchanged) return;
      if (changes.length >= 100) {
        showMessage(context, 'Se alcanzó el máximo de 100 cambios pendientes.');
        return;
      }
      setState(
        () => changes.add({
          'kind': 'update',
          'primaryKey': pk,
          'values': {column: newValue},
        }),
      );
      return;
    }
    setState(() {
      final values = Map<String, dynamic>.from(
        changes[index]['values'] as Json,
      );
      if (unchanged) {
        values.remove(column);
      } else {
        values[column] = newValue;
      }
      if (values.isEmpty) {
        changes.removeAt(index);
      } else {
        changes[index] = {...changes[index], 'values': values};
      }
    });
  }

  /// Añade o retira un cambio `delete`. Eliminar una fila descarta cualquier
  /// `update` pendiente sobre ella.
  void toggleDelete(List<dynamic> row) {
    if (!widget.editable || busy || !canLocate(row)) return;
    final pk = primaryKey(row);
    final encodedPk = jsonEncode(pk);
    final deleteIndex = changes.indexWhere(
      (change) =>
          change['kind'] == 'delete' &&
          jsonEncode(change['primaryKey']) == encodedPk,
    );
    if (deleteIndex != -1) {
      setState(() => changes.removeAt(deleteIndex));
      return;
    }
    final hadUpdate = changes.any(
      (change) =>
          change['kind'] == 'update' &&
          jsonEncode(change['primaryKey']) == encodedPk,
    );
    if (!hadUpdate && changes.length >= 100) {
      showMessage(context, 'Se alcanzó el máximo de 100 cambios pendientes.');
      return;
    }
    setState(() {
      changes.removeWhere(
        (change) =>
            change['kind'] == 'update' &&
            jsonEncode(change['primaryKey']) == encodedPk,
      );
      changes.add({'kind': 'delete', 'primaryKey': pk});
    });
  }

  Future<void> editCell(List<dynamic> row, Json columnMeta) async {
    final columnName = '${columnMeta['name']}';
    final index = names.indexOf(columnName);
    final original = index >= 0 && index < row.length ? row[index] : null;
    final update = pendingUpdate(row);
    final hasPending =
        update != null && (update['values'] as Json).containsKey(columnName);
    final currentValue = hasPending
        ? (update['values'] as Json)[columnName]
        : original;
    final result = await showDialog<({bool isNull, String text})>(
      context: context,
      builder: (_) => _CellEditor(
        column: columnName,
        dataType: '${columnMeta['data_type'] ?? ''}',
        nullable: columnMeta['is_nullable'] == true,
        initialNull: currentValue == null,
        initialText: currentValue == null ? '' : '$currentValue',
      ),
    );
    if (result == null || !mounted) return;
    mergeFieldChange(
      row: row,
      column: columnName,
      isNull: result.isNull,
      text: result.text,
      original: original,
    );
  }

  Future<void> editRow({List<dynamic>? row}) async {
    if (!widget.editable || busy) return;
    if (row == null && changes.length >= 100) {
      showMessage(context, 'Se alcanzó el máximo de 100 cambios pendientes.');
      return;
    }
    final update = row == null ? null : pendingUpdate(row);
    final values = await showDialog<Json>(
      context: context,
      builder: (_) => _RowEditor(
        columns: widget.columns,
        names: names,
        row: row,
        pendingValues: update == null ? const {} : update['values'] as Json,
      ),
    );
    if (!mounted || values == null) return;
    if (row == null) {
      setState(() => changes.add({'kind': 'insert', 'values': values}));
      return;
    }
    for (final entry in values.entries) {
      final index = names.indexOf(entry.key);
      final original = index >= 0 && index < row.length ? row[index] : null;
      mergeFieldChange(
        row: row,
        column: entry.key,
        isNull: entry.value == null,
        text: entry.value == null ? '' : '${entry.value}',
        original: original,
      );
    }
  }

  Future<void> openCellSheet(
    List<dynamic> row,
    Json columnMeta,
    dynamic value, {
    required bool deleting,
  }) {
    final columnName = '${columnMeta['name']}';
    final isPk = columnMeta['is_primary_key'] == true;
    final locatable = canLocate(row);
    return showCellSheet(
      context,
      column: columnName,
      value: value,
      row: row,
      subtitle: locatable ? 'Clave primaria: ${primaryKey(row)}' : null,
      actions: [
        if (widget.editable && !isPk && locatable && !deleting)
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              editCell(row, columnMeta);
            },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Editar valor'),
          ),
        if (widget.editable && locatable)
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              toggleDelete(row);
            },
            icon: Icon(deleting ? Icons.undo : Icons.delete_outline),
            label: Text(deleting ? 'Cancelar eliminación' : 'Eliminar fila'),
          ),
      ],
    );
  }

  void changePageSize(int size) {
    if (busy || changes.isNotEmpty || pageSize == size) return;
    setState(() => pageSize = size);
    load(0);
  }

  Future<void> addFilter() async {
    if (busy || changes.isNotEmpty) return;
    final filter = await showDialog<ColumnFilter>(
      context: context,
      builder: (_) => _FilterEditor(columns: widget.columns),
    );
    if (filter == null || !mounted) return;
    setState(() => filters.add(filter));
    await load(0);
  }

  void removeFilter(int index) {
    if (busy || changes.isNotEmpty) return;
    setState(() => filters.removeAt(index));
    load(0);
  }

  void cycleSort(String column) {
    if (busy || changes.isNotEmpty) return;
    setState(() {
      if (sortColumn != column) {
        sortColumn = column;
        sortDirection = 'asc';
      } else if (sortDirection == 'asc') {
        sortDirection = 'desc';
      } else {
        sortColumn = null;
        sortDirection = 'none';
      }
    });
    load(0);
  }

  Future<void> exportPage(String mode) async {
    try {
      final message = await const ResultExporter().export(
        {'columns': names, 'rows': rows},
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

  Future<void> exportAll() async {
    final query = buildTableExportQuery(
      type: widget.connection['dbType'] as String,
      schema: widget.schema,
      table: widget.table,
      columns: widget.columns,
      filters: filters,
      sortColumn: sortColumn,
      sortDirection: sortDirection,
    );
    await showFullExportDialog(
      context,
      gateway: widget.workspace.gateway,
      request: {
        'connectionId': widget.connection['id'],
        'database': widget.database,
        'schema': widget.schema,
        'sql': query.sql,
        'parameters': query.parameters,
      },
      baseName: widget.table,
    );
  }

  Future<void> review() async {
    if (busy || !widget.editable || changes.isEmpty) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Revisar cambios (${changes.length})'),
          scrollable: true,
          content: SizedBox(
            width: 640,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Los cambios se localizan por clave primaria; otros usuarios '
                  'pueden haber modificado esas filas mientras tanto. Si uno '
                  'falla, se revierte la transacción completa.',
                ),
                const SizedBox(height: 12),
                ...changes.asMap().entries.map((entry) {
                  final change = entry.value;
                  final preview = changeSqlPreview(
                    type: widget.connection['dbType'] as String,
                    schema: widget.schema,
                    table: widget.table,
                    change: change,
                  );
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${entry.key + 1}. ${changeSummary(change)}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            preview.sql,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                            ),
                          ),
                          if (preview.parameters.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: SelectableText(
                                'Valores: ${preview.parameters.map((value) => value == null ? 'NULL' : '$value').join(', ')}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: DbmsButton(
                              onPressed: () {
                                setDialogState(
                                  () => setState(
                                    () => changes.removeAt(entry.key),
                                  ),
                                );
                                if (changes.isEmpty) {
                                  Navigator.pop(dialogContext, false);
                                }
                              },
                              child: const Text('Quitar cambio'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
          actions: [
            DbmsButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            DbmsButton(
              primary: true,
              onPressed: changes.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('Continuar'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || proceed != true || changes.isEmpty) return;
    await commit();
  }

  Future<void> commit() async {
    if (busy || !widget.editable || changes.isEmpty) return;
    final snapshot = changes
        .map((change) => Map<String, dynamic>.from(change))
        .toList();
    final accepted = await confirmAction(
      context,
      title: 'Confirmar transacción',
      message:
          '${snapshot.length} cambios en ${widget.database} / ${widget.schema} / ${widget.table}. '
          'Android volverá a validar los metadatos y enviará todos los cambios en una transacción. '
          'Si alguno falla, se revertirá el conjunto completo. Las filas se localizan por su clave '
          'primaria; otros usuarios pueden haber cambiado sus valores.',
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

  TextStyle cellStyle(
    dynamic value, {
    required bool edited,
    required bool deleting,
  }) => TextStyle(
    fontSize: 13,
    color: deleting || value == null
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : edited
        ? DbmsColors.accent
        : Theme.of(context).colorScheme.onSurface,
    fontStyle: value == null ? FontStyle.italic : FontStyle.normal,
    fontWeight: edited ? FontWeight.w600 : FontWeight.normal,
    decoration: deleting ? TextDecoration.lineThrough : null,
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            workspaceSizeFor(constraints.maxWidth) == WorkspaceSize.compact;
        return Column(
          children: [
            Expanded(child: _content(context, changes.isNotEmpty, compact)),
            if (changes.isNotEmpty) _pendingBar(context),
          ],
        );
      },
    );
  }

  Future<void> discardChanges() async {
    if (busy || changes.isEmpty) return;
    final accepted = await confirmAction(
      context,
      title: 'Descartar cambios pendientes',
      message:
          'Los ${changes.length} cambios todavía no se han enviado a la base.',
    );
    if (mounted && accepted) setState(changes.clear);
  }

  Widget _pendingBar(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      border: Border(
        top: BorderSide(color: Theme.of(context).colorScheme.outline),
      ),
    ),
    child: SafeArea(
      top: false,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Text(
              'Cambios pendientes (${changes.length}/100)',
              style: TextStyle(fontSize: 12, color: DbmsColors.warning),
            ),
            const SizedBox(width: 12),
            DbmsButton(
              onPressed: busy ? null : discardChanges,
              child: Text('Descartar'),
            ),
            const SizedBox(width: 8),
            DbmsButton(
              onPressed: busy ? null : review,
              primary: true,
              child: Text('Revisar y confirmar'),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> showRowDetails(List<dynamic> row, int rowIndex) async {
    setState(() => selectedRow = rowIndex);
    final update = canLocate(row) ? pendingUpdate(row) : null;
    final deleting = canLocate(row) && pendingDelete(row);
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Fila #${offset + rowIndex + 1}'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (deleting)
                Text(
                  'Eliminación pendiente',
                  style: TextStyle(color: DbmsColors.warning),
                ),
              for (var i = 0; i < names.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        names[i],
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        displayCell(
                          update != null &&
                                  (update['values'] as Json).containsKey(
                                    names[i],
                                  )
                              ? (update['values'] as Json)[names[i]]
                              : i < row.length
                              ? row[i]
                              : null,
                        ),
                        style: cellStyle(
                          update != null &&
                                  (update['values'] as Json).containsKey(
                                    names[i],
                                  )
                              ? (update['values'] as Json)[names[i]]
                              : i < row.length
                              ? row[i]
                              : null,
                          edited:
                              update != null &&
                              (update['values'] as Json).containsKey(names[i]),
                          deleting: deleting,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          DbmsButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cerrar'),
          ),
          if (widget.editable && canLocate(row) && !busy) ...[
            DbmsButton(
              onPressed: () => Navigator.pop(context, 'delete'),
              child: Text(deleting ? 'Deshacer eliminación' : 'Eliminar fila'),
            ),
            if (!deleting)
              DbmsButton(
                onPressed: () => Navigator.pop(context, 'edit'),
                primary: true,
                child: Text('Editar fila'),
              ),
          ],
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'edit') await editRow(row: row);
    if (action == 'delete') toggleDelete(row);
  }

  Widget _exportMenu() => PopupMenuButton<String>(
    tooltip: 'Exportar resultados',
    enabled: rows.isNotEmpty && !busy,
    onSelected: (value) => value == 'all' ? exportAll() : exportPage(value),
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'save-csv', child: Text('Guardar página CSV')),
      PopupMenuItem(value: 'save-json', child: Text('Guardar página JSON')),
      PopupMenuItem(value: 'share-csv', child: Text('Compartir página CSV')),
      PopupMenuItem(value: 'share-json', child: Text('Compartir página JSON')),
      PopupMenuDivider(),
      PopupMenuItem(value: 'all', child: Text('Exportar todo…')),
    ],
    child: const SizedBox(
      height: 44,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.ios_share, size: 18),
            SizedBox(width: 8),
            Text('Exportar página'),
          ],
        ),
      ),
    ),
  );

  Widget _content(BuildContext context, bool locked, bool compact) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              DbmsButton(
                onPressed: !busy && widget.editable && changes.length < 100
                    ? () => editRow()
                    : null,
                icon: const Icon(Icons.add, size: 18),
                child: Text('Insertar fila'),
              ),
              const SizedBox(width: 8),
              DbmsButton(
                onPressed: busy || locked ? null : addFilter,
                icon: const Icon(Icons.filter_alt_outlined, size: 18),
                child: Text('Añadir filtro'),
              ),
              const SizedBox(width: 8),
              _exportMenu(),
              Tooltip(
                message:
                    '$explanation\n'
                    '${!hasKey ? 'Sin clave primaria, el orden entre páginas puede variar.\n' : ''}'
                    'La paginación no mantiene una instantánea: cambios concurrentes pueden desplazar filas.',
                child: const SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(Icons.info_outline, size: 18),
                ),
              ),
            ],
          ),
        ),
      ),
      if (!widget.editable)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            explanation,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      if (filters.isNotEmpty)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              for (final entry in filters.asMap().entries)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InputChip(
                    label: Text(filterChipLabel(entry.value)),
                    onDeleted: busy || locked
                        ? null
                        : () => removeFilter(entry.key),
                  ),
                ),
            ],
          ),
        ),
      if (locked)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Text(
            'Los filtros, el orden y el tamaño de página quedan bloqueados mientras haya cambios pendientes.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      if (busy) const LinearProgressIndicator(minHeight: 2),
      if (error != null)
        Container(
          constraints: const BoxConstraints(maxHeight: 72),
          padding: const EdgeInsets.all(12),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: SingleChildScrollView(
            child: SelectableText(
              error!,
              style: TextStyle(color: DbmsColors.error),
            ),
          ),
        ),
      Expanded(
        child: names.isEmpty || rows.isEmpty
            ? Center(
                child: Text(
                  busy
                      ? 'Cargando datos…'
                      : 'La tabla o página no contiene filas.',
                ),
              )
            : _dataGrid(locked: locked, compact: compact),
      ),
      Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Text(
                'Página ${offset ~/ pageSize + 1} · ${rows.length} filas',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 12),
              DbmsButton(
                onPressed: busy || locked || offset == 0
                    ? null
                    : () => load(offset - pageSize),
                child: Text('Anterior'),
              ),
              const SizedBox(width: 4),
              DbmsButton(
                onPressed: busy || locked || !more
                    ? null
                    : () => load(offset + pageSize),
                child: Text('Siguiente'),
              ),
              const SizedBox(width: 12),
              PopupMenuButton<int>(
                tooltip: 'Filas por página',
                enabled: !busy && !locked,
                onSelected: changePageSize,
                itemBuilder: (_) => [
                  for (final size in pageSizes)
                    PopupMenuItem(value: size, child: Text('$size filas')),
                ],
                child: SizedBox(
                  height: 44,
                  child: Center(
                    child: Text(
                      '$pageSize / página',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _dataGrid({required bool locked, required bool compact}) {
    const cellWidth = 180.0;
    final textScaler = MediaQuery.textScalerOf(context);
    final headingHeight =
        (textScaler.scale(13) * 1.4 + textScaler.scale(10) * 1.4 + 12).clamp(
          44.0,
          double.infinity,
        );
    final showActions = widget.editable && !compact;
    final actionWidth = showActions ? 96.0 : 0.0;
    final rowHeight = showActions ? 44.0 : 40.0;
    Widget cell(Widget child, {double width = cellWidth}) => Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: child,
    );
    return Scrollbar(
      controller: verticalScroll,
      notificationPredicate: (notification) =>
          notification.metrics.axis == Axis.vertical,
      child: LayoutBuilder(
        builder: (context, constraints) => Scrollbar(
          controller: horizontalScroll,
          thumbVisibility: true,
          notificationPredicate: (notification) =>
              notification.metrics.axis == Axis.horizontal,
          child: SingleChildScrollView(
            key: const ValueKey('table-horizontal-scroll'),
            controller: horizontalScroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: (names.length * cellWidth + actionWidth).clamp(
                constraints.maxWidth,
                double.infinity,
              ),
              height: constraints.maxHeight,
              child: Column(
                children: [
                  Container(
                    height: headingHeight,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      border: Border(
                        bottom: BorderSide(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        if (showActions)
                          cell(
                            Text(
                              'Acciones',
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            width: actionWidth,
                          ),
                        for (final name in names)
                          SizedBox(
                            width: cellWidth,
                            height: headingHeight,
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: busy || locked
                                    ? null
                                    : () => cycleSort(name),
                                child: cell(
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurface,
                                              ),
                                            ),
                                            Text(
                                              '${widget.columns.firstWhere((column) => column['name'] == name, orElse: () => const {})['data_type'] ?? ''}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (sortColumn == name)
                                        Icon(
                                          sortDirection == 'asc'
                                              ? Icons.arrow_upward
                                              : Icons.arrow_downward,
                                          size: 14,
                                          color: DbmsColors.accent,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      key: const ValueKey('table-rows'),
                      controller: verticalScroll,
                      itemCount: rows.length,
                      itemExtent: rowHeight,
                      padding: const EdgeInsets.only(bottom: 12),
                      itemBuilder: (context, rowIndex) {
                        final row = rows[rowIndex];
                        final locatable = canLocate(row);
                        final deleting = locatable && pendingDelete(row);
                        final update = locatable ? pendingUpdate(row) : null;
                        final selected = selectedRow == rowIndex;
                        return Semantics(
                          selected: selected,
                          label: 'Fila #${offset + rowIndex + 1}',
                          child: Material(
                            color: deleting
                                ? DbmsColors.error.withValues(alpha: .08)
                                : selected || update != null
                                ? DbmsColors.accent.withValues(alpha: .12)
                                : Theme.of(context).scaffoldBackgroundColor,
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.outlineVariant,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  if (showActions)
                                    SizedBox(
                                      width: actionWidth,
                                      child: !locatable
                                          ? const Tooltip(
                                              message:
                                                  'Fila sin clave primaria localizable',
                                              child: Icon(
                                                Icons.block,
                                                size: 18,
                                              ),
                                            )
                                          : Row(
                                              children: [
                                                if (!deleting)
                                                  IconButton(
                                                    tooltip: 'Editar fila',
                                                    constraints:
                                                        const BoxConstraints.tightFor(
                                                          width: 44,
                                                          height: 44,
                                                        ),
                                                    iconSize: 18,
                                                    onPressed: busy
                                                        ? null
                                                        : () =>
                                                              editRow(row: row),
                                                    icon: const Icon(
                                                      Icons.edit_outlined,
                                                    ),
                                                  ),
                                                IconButton(
                                                  tooltip: deleting
                                                      ? 'Deshacer eliminación'
                                                      : 'Preparar eliminación',
                                                  constraints:
                                                      const BoxConstraints.tightFor(
                                                        width: 44,
                                                        height: 44,
                                                      ),
                                                  iconSize: 18,
                                                  onPressed: busy
                                                      ? null
                                                      : () => toggleDelete(row),
                                                  icon: Icon(
                                                    deleting
                                                        ? Icons.undo
                                                        : Icons.delete_outline,
                                                  ),
                                                ),
                                              ],
                                            ),
                                    ),
                                  for (
                                    var index = 0;
                                    index < names.length;
                                    index++
                                  )
                                    Builder(
                                      builder: (context) {
                                        final name = names[index];
                                        final meta = widget.columns.firstWhere(
                                          (column) => column['name'] == name,
                                          orElse: () => {'name': name},
                                        );
                                        final edited =
                                            update != null &&
                                            (update['values'] as Json)
                                                .containsKey(name);
                                        final value = edited
                                            ? (update['values'] as Json)[name]
                                            : index < row.length
                                            ? row[index]
                                            : null;
                                        return InkWell(
                                          onTap: () {
                                            setState(
                                              () => selectedRow = rowIndex,
                                            );
                                            if (compact) {
                                              showRowDetails(row, rowIndex);
                                            } else {
                                              openCellSheet(
                                                row,
                                                meta,
                                                value,
                                                deleting: deleting,
                                              );
                                            }
                                          },
                                          child: cell(
                                            Text(
                                              displayCell(value),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: cellStyle(
                                                value,
                                                edited: edited,
                                                deleting: deleting,
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterEditor extends StatefulWidget {
  const _FilterEditor({required this.columns});
  final List<Json> columns;
  @override
  State<_FilterEditor> createState() => _FilterEditorState();
}

class _FilterEditorState extends State<_FilterEditor> {
  late String column = widget.columns.first['name'] as String;
  String operator = 'eq';
  final value = TextEditingController();
  @override
  void dispose() {
    value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Añadir filtro'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String>(
            initialValue: column,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Columna'),
            items: widget.columns
                .map(
                  (item) => DropdownMenuItem(
                    value: item['name'] as String,
                    child: Text('${item['name']}'),
                  ),
                )
                .toList(),
            onChanged: (selected) => setState(() => column = selected!),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: operator,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Operador'),
            items: filterOperatorLabels.entries
                .map(
                  (entry) => DropdownMenuItem(
                    value: entry.key,
                    child: Text(entry.value),
                  ),
                )
                .toList(),
            onChanged: (selected) => setState(() => operator = selected!),
          ),
          if (filterOperatorNeedsValue(operator)) ...[
            const SizedBox(height: 12),
            TextField(
              controller: value,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Valor'),
            ),
          ],
        ],
      ),
    ),
    actions: [
      DbmsButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      DbmsButton(
        primary: true,
        onPressed: () => Navigator.pop(
          context,
          ColumnFilter(
            column: column,
            operator: operator,
            value: filterOperatorNeedsValue(operator) ? value.text : null,
          ),
        ),
        child: const Text('Añadir'),
      ),
    ],
  );
}

class _CellEditor extends StatefulWidget {
  const _CellEditor({
    required this.column,
    required this.dataType,
    required this.nullable,
    required this.initialNull,
    required this.initialText,
  });
  final String column;
  final String dataType;
  final bool nullable;
  final bool initialNull;
  final String initialText;
  @override
  State<_CellEditor> createState() => _CellEditorState();
}

class _CellEditorState extends State<_CellEditor> {
  late final controller = TextEditingController(text: widget.initialText);
  late bool isNull = widget.nullable && widget.initialNull;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Editar ${widget.column}'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Tipo: ${widget.dataType}'),
          const SizedBox(height: 12),
          if (widget.nullable)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Valor NULL'),
              value: isNull,
              onChanged: (value) => setState(() => isNull = value),
            ),
          TextField(
            controller: controller,
            enabled: !isNull,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(labelText: 'Valor de ${widget.column}'),
            maxLines: 4,
            minLines: 1,
          ),
        ],
      ),
    ),
    actions: [
      DbmsButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      DbmsButton(
        primary: true,
        onPressed: () =>
            Navigator.pop(context, (isNull: isNull, text: controller.text)),
        child: const Text('Guardar'),
      ),
    ],
  );
}

class _RowEditor extends StatefulWidget {
  const _RowEditor({
    required this.columns,
    required this.names,
    this.row,
    this.pendingValues = const {},
  });
  final Json pendingValues;
  final List<Json> columns;
  final List<String> names;
  final List<dynamic>? row;
  @override
  State<_RowEditor> createState() => _RowEditorState();
}

class _RowEditorState extends State<_RowEditor> {
  final Map<String, TextEditingController> controllers = {};
  final Map<String, String> modes = {};
  Map<String, String> fieldErrors = {};
  final errorKey = GlobalKey();
  String? error;
  bool get inserting => widget.row == null;
  @override
  void initState() {
    super.initState();
    for (final column in widget.columns) {
      final name = column['name'] as String;
      final index = widget.names.indexOf(name);
      final value = widget.pendingValues.containsKey(name)
          ? widget.pendingValues[name]
          : !inserting && index >= 0 && index < widget.row!.length
          ? widget.row![index]
          : null;
      controllers[name] = TextEditingController(
        text: value == null ? '' : '$value',
      );
      modes[name] = inserting ? initialInsertMode(column) : 'omit';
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
    fieldErrors = rowDraftErrors(
      columns: widget.columns,
      modes: modes,
      texts: {
        for (final entry in controllers.entries) entry.key: entry.value.text,
      },
      inserting: inserting,
    );
    if (fieldErrors.isNotEmpty) {
      showError(
        'Revisa ${fieldErrors.length == 1 ? 'el campo' : 'los campos'} '
        '${fieldErrors.keys.map((name) => '«$name»').join(', ')}.',
      );
      return;
    }
    if (!inserting && values.isEmpty) {
      showError('Selecciona al menos un campo para modificar.');
      return;
    }
    Navigator.pop(context, values);
  }

  /// El aviso está al principio del formulario desplazable: se lleva a la vista.
  void showError(String message) {
    setState(() => error = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = errorKey.currentContext;
      if (target != null && target.mounted) Scrollable.ensureVisible(target);
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: EdgeInsets.symmetric(
      horizontal:
          workspaceSizeFor(MediaQuery.sizeOf(context).width) ==
              WorkspaceSize.compact
          ? 12
          : 40,
      vertical: 16,
    ),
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
                : 'Solo se enviarán los campos elegidos; se fusionan con otras ediciones pendientes de la misma fila. La clave primaria no se modifica.',
          ),
          if (error != null)
            Text(
              error!,
              key: errorKey,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ...widget.columns.map((column) {
            final name = column['name'] as String;
            final locked = !inserting && column['is_primary_key'] == true;
            final required = inserting && columnRequiresValue(column);
            final hint = inserting ? insertModeHint(column) : null;
            final fieldError = fieldErrors[name];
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
                        helperText: required
                            ? 'Obligatoria: no admite NULL ni tiene valor predeterminado.'
                            : modes[name] == 'omit'
                            ? hint
                            : null,
                        helperMaxLines: 2,
                        errorText: modes[name] == 'omit' ? fieldError : null,
                        errorMaxLines: 2,
                      ),
                      items: [
                        if (!required)
                          DropdownMenuItem(
                            value: 'omit',
                            child: Text(
                              inserting
                                  ? 'Omitir (predeterminado)'
                                  : 'Conservar',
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
                      onChanged: (value) => setState(() {
                        modes[name] = value!;
                        fieldErrors.remove(name);
                      }),
                    ),
                    if (modes[name] == 'value')
                      TextField(
                        controller: controllers[name],
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: 'Valor de $name',
                          errorText: fieldError,
                          errorMaxLines: 2,
                        ),
                        onChanged: fieldError == null
                            ? null
                            : (_) => setState(() => fieldErrors.remove(name)),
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
      DbmsButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      DbmsButton(
        primary: true,
        onPressed: save,
        child: const Text('Añadir a pendientes'),
      ),
    ],
  );
}
