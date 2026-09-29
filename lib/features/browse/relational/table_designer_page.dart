import 'package:flutter/material.dart';
import '../../../core/database_gateway.dart';
import '../../../core/workspace.dart';
import '../../../core/widgets.dart';
import 'table_ddl.dart';

/// Diseñador visual de una tabla nueva: columnas, índices, claves foráneas,
/// opciones y vista previa SQL en pestañas desplazables. Solo se abre para
/// motores admitidos por [supportsTableDesigner]; el explorador no ofrece
/// esta página para SQL Server ni para conexiones de solo lectura.
///
/// La vista previa nunca oculta errores de validación con una sentencia a
/// medias: [statements] queda vacía mientras existan errores, y «Crear
/// tabla»/«Abrir en consola» quedan deshabilitados.
class TableDesignerPage extends StatefulWidget {
  const TableDesignerPage({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
    required this.schema,
  });
  final Workspace workspace;
  final Json connection;
  final String database, schema;
  @override
  State<TableDesignerPage> createState() => _TableDesignerPageState();
}

class _TableDesignerPageState extends State<TableDesignerPage>
    with SingleTickerProviderStateMixin {
  late final tabController = TabController(length: 5, vsync: this);
  String get dbType => widget.connection['dbType'] as String;
  late final draft = newTableDraft(widget.schema, dbType);
  bool busy = false;
  String? error;
  bool loadingTables = true;
  List<String> availableTables = [];
  final Map<String, List<String>> referenceColumnsCache = {};
  final Set<String> loadingReferenceColumns = {};

  List<String> get errors => validateCreateTableDraft(draft, dbType);
  List<String> get statements {
    if (errors.isNotEmpty) return const [];
    try {
      return buildCreateTableStatements(draft, dbType);
    } on DatabaseException {
      return const [];
    }
  }

  @override
  void initState() {
    super.initState();
    loadTables();
  }

  @override
  void dispose() {
    tabController.dispose();
    super.dispose();
  }

  Future<void> loadTables() async {
    try {
      final result = jsonList(
        await widget.workspace.gateway.call('metadata', {
          'connectionId': widget.connection['id'],
          'database': widget.database,
          'schema': widget.schema,
          'kind': 'tables',
          'table': '',
          'filter': '',
          'limit': 500,
          'offset': 0,
        }),
      );
      if (!mounted) return;
      setState(() {
        availableTables = result
            .map((table) => '${table['name'] ?? ''}')
            .where((table) => table.isNotEmpty)
            .toList();
        loadingTables = false;
      });
    } catch (_) {
      if (mounted) setState(() => loadingTables = false);
    }
  }

  Future<void> ensureReferenceColumns(String table) async {
    if (table.isEmpty ||
        referenceColumnsCache.containsKey(table) ||
        loadingReferenceColumns.contains(table)) {
      return;
    }
    loadingReferenceColumns.add(table);
    setState(() {});
    try {
      final result = jsonList(
        await widget.workspace.gateway.call('metadata', {
          'connectionId': widget.connection['id'],
          'database': widget.database,
          'schema': widget.schema,
          'kind': 'columns',
          'table': table,
          'filter': '',
          'limit': 500,
          'offset': 0,
        }),
      );
      if (!mounted) return;
      referenceColumnsCache[table] = result
          .map((column) => '${column['name'] ?? ''}')
          .where((column) => column.isNotEmpty)
          .toList();
    } catch (_) {
      // Deja elegir la tabla igualmente: la columna se escribe al validar.
    } finally {
      loadingReferenceColumns.remove(table);
      if (mounted) setState(() {});
    }
  }

  void refresh() => setState(() {});

  void addColumn() => setState(
    () => draft.columns.add(
      ColumnDraft(dataType: (tableColumnTypes[dbType] ?? const ['']).first),
    ),
  );

  void removeColumn(int index) {
    if (draft.columns.length <= 1) return;
    setState(() => draft.columns.removeAt(index));
  }

  void addIndex() => setState(() => draft.indexes.add(IndexDraft()));
  void removeIndex(int index) => setState(() => draft.indexes.removeAt(index));

  void addForeignKey() => setState(
    () => draft.foreignKeys.add(
      ForeignKeyDraft()..referenceSchema = widget.schema,
    ),
  );
  void removeForeignKey(int index) =>
      setState(() => draft.foreignKeys.removeAt(index));

  void openConsole() {
    if (errors.isNotEmpty) {
      tabController.animateTo(4);
      showMessage(
        context,
        'Corrige los errores de validación antes de abrir en consola.',
      );
      return;
    }
    final sql = joinStatementsForConsole(statements);
    Navigator.of(context).popUntil((route) => route.isFirst);
    widget.workspace.openInConsole(
      connectionId: widget.connection['id'] as String,
      sql: sql,
      database: widget.database,
      schema: draft.schema,
    );
  }

  Future<void> create() async {
    if (busy || errors.isNotEmpty) return;
    final pending = statements;
    if (pending.isEmpty) return;
    final isProduction = widget.connection['isProduction'] == true;
    final warning = dbType == 'mysql'
        ? ' MySQL/MariaDB confirma cada sentencia de inmediato: si una '
              'posterior falla, las anteriores no se revierten.'
        : ' Se ejecutan en una única transacción: si una sentencia falla, '
              'se revierten todas.';
    final accepted = await confirmAction(
      context,
      title: 'Crear tabla',
      message:
          'Se enviarán ${pending.length} sentencia${pending.length == 1 ? '' : 's'} '
          'a ${[widget.database, draft.schema].where((value) => value.isNotEmpty).join(' / ')}.$warning',
      connectionName: isProduction ? '${widget.connection['name']}' : null,
    );
    if (!mounted || !accepted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final executionId =
          'crear-tabla-${DateTime.now().microsecondsSinceEpoch}';
      final result = jsonMap(
        await widget.workspace.gateway.call('script', {
          'connectionId': widget.connection['id'],
          'database': widget.database,
          'schema': draft.schema,
          'statements': pending,
          'executionId': executionId,
          'readOnly': false,
          'confirmedWrite': true,
          'productionConfirmation': isProduction
              ? widget.connection['name']
              : '',
          'stopOnError': true,
          'transaction': dbType == 'postgres',
          'pageSize': 100,
        }),
      );
      if (result['cancelled'] == true) {
        throw const DatabaseException('La operación se canceló.');
      }
      final failedIndex = (result['failedIndex'] as num?)?.toInt() ?? -1;
      if (failedIndex >= 0) {
        final results = jsonList(result['results'] ?? const []);
        final detail = failedIndex < results.length
            ? '${results[failedIndex]['error'] ?? ''}'
            : '';
        throw DatabaseException(
          'Error en la sentencia ${failedIndex + 1}${detail.isEmpty ? '.' : ': $detail'}',
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentErrors = errors;
    final currentStatements = statements;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nueva tabla'),
        bottom: TabBar(
          controller: tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: 'Columnas (${draft.columns.length})'),
            Tab(text: 'Índices (${draft.indexes.length})'),
            Tab(text: 'Claves foráneas (${draft.foreignKeys.length})'),
            const Tab(text: 'Opciones'),
            const Tab(text: 'Vista previa SQL'),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    initialValue: draft.name,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Nombre de la tabla',
                    ),
                    onChanged: (text) {
                      draft.name = text;
                      refresh();
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    initialValue: draft.schema,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(labelText: 'Esquema'),
                    onChanged: (text) {
                      draft.schema = text;
                      refresh();
                    },
                  ),
                ),
              ],
            ),
          ),
          Text(
            [
              widget.connection['name'],
              widget.database,
              draft.schema,
            ].where((value) => '$value'.isNotEmpty).join(' / '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Expanded(
            child: TabBarView(
              controller: tabController,
              children: [
                _ColumnsTab(
                  draft: draft,
                  dbType: dbType,
                  onAdd: addColumn,
                  onRemove: removeColumn,
                  onChanged: refresh,
                ),
                _IndexesTab(
                  draft: draft,
                  onAdd: addIndex,
                  onRemove: removeIndex,
                  onChanged: refresh,
                ),
                _ForeignKeysTab(
                  draft: draft,
                  onAdd: addForeignKey,
                  onRemove: removeForeignKey,
                  onChanged: refresh,
                  loadingTables: loadingTables,
                  availableTables: availableTables,
                  referenceColumnsCache: referenceColumnsCache,
                  loadingReferenceColumns: loadingReferenceColumns,
                  ensureReferenceColumns: ensureReferenceColumns,
                ),
                _OptionsTab(draft: draft, dbType: dbType, onChanged: refresh),
                _PreviewTab(
                  errors: currentErrors,
                  statements: currentStatements,
                ),
              ],
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SelectableText(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Text(
                    currentErrors.isEmpty
                        ? 'Estructura válida.'
                        : '${currentErrors.length} error${currentErrors.length == 1 ? '' : 'es'} de validación.',
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: currentErrors.isEmpty ? openConsole : null,
                        child: const Text('Abrir en consola'),
                      ),
                      FilledButton(
                        onPressed: busy || currentErrors.isNotEmpty
                            ? null
                            : create,
                        child: const Text('Crear tabla'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColumnsTab extends StatelessWidget {
  const _ColumnsTab({
    required this.draft,
    required this.dbType,
    required this.onAdd,
    required this.onRemove,
    required this.onChanged,
  });
  final CreateTableDraft draft;
  final String dbType;
  final VoidCallback onAdd;
  final void Function(int index) onRemove;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Añadir columna'),
          ),
        ),
      ),
      Expanded(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
          itemCount: draft.columns.length,
          itemBuilder: (context, index) {
            final column = draft.columns[index];
            return Card(
              key: ValueKey(column),
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: column.name,
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: const InputDecoration(
                              labelText: 'Nombre',
                            ),
                            onChanged: (text) {
                              column.name = text;
                              onChanged();
                            },
                          ),
                        ),
                        IconButton(
                          tooltip: 'Eliminar columna',
                          onPressed: draft.columns.length > 1
                              ? () => onRemove(index)
                              : null,
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: column.dataType,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Tipo de dato',
                      ),
                      items: (tableColumnTypes[dbType] ?? const [])
                          .map(
                            (type) => DropdownMenuItem(
                              value: type,
                              child: Text(type),
                            ),
                          )
                          .toList(),
                      onChanged: (selected) {
                        column.dataType = selected!;
                        onChanged();
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: column.length,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Longitud',
                            ),
                            onChanged: (text) {
                              column.length = text;
                              onChanged();
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            initialValue: column.scale,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Escala',
                            ),
                            onChanged: (text) {
                              column.scale = text;
                              onChanged();
                            },
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 4,
                      children: [
                        FilterChip(
                          label: const Text('Permite NULL'),
                          selected: column.nullable,
                          onSelected: (checked) {
                            column.nullable = checked;
                            onChanged();
                          },
                        ),
                        FilterChip(
                          label: const Text('Clave primaria'),
                          selected: column.primaryKey,
                          onSelected: (checked) {
                            column.primaryKey = checked;
                            onChanged();
                          },
                        ),
                        FilterChip(
                          label: const Text('Autoincremento'),
                          selected: column.autoIncrement,
                          onSelected: (checked) {
                            column.autoIncrement = checked;
                            onChanged();
                          },
                        ),
                        FilterChip(
                          label: const Text('Único'),
                          selected: column.unique,
                          onSelected: (checked) {
                            column.unique = checked;
                            onChanged();
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _DefaultValueEditor(column: column, onChanged: onChanged),
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: column.comment,
                      decoration: const InputDecoration(
                        labelText: 'Comentario (opcional)',
                      ),
                      onChanged: (text) {
                        column.comment = text;
                        onChanged();
                      },
                    ),
                    ...validateColumnDraft(column, dbType).map(
                      (message) => Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          message,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}

/// Editor del valor predeterminado de una columna: ninguno, literal (texto,
/// número o verdadero/falso) o expresión avanzada con aviso.
class _DefaultValueEditor extends StatelessWidget {
  const _DefaultValueEditor({required this.column, required this.onChanged});
  final ColumnDraft column;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      DropdownButtonFormField<String>(
        initialValue: column.defaultMode,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Valor predeterminado'),
        items: columnDefaultModeLabels.entries
            .map(
              (entry) =>
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            )
            .toList(),
        onChanged: (selected) {
          column.defaultMode = selected!;
          onChanged();
        },
      ),
      if (column.defaultMode == 'literal') ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: column.defaultLiteralType,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tipo del literal'),
          items: columnDefaultLiteralTypeLabels.entries
              .map(
                (entry) => DropdownMenuItem(
                  value: entry.key,
                  child: Text(entry.value),
                ),
              )
              .toList(),
          onChanged: (selected) {
            column.defaultLiteralType = selected!;
            onChanged();
          },
        ),
        const SizedBox(height: 8),
        if (column.defaultLiteralType == 'boolean')
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Verdadero'),
            value: column.defaultValue.trim().toLowerCase() == 'true',
            onChanged: (checked) {
              column.defaultValue = checked ? 'true' : 'false';
              onChanged();
            },
          )
        else
          TextFormField(
            initialValue: column.defaultValue,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: column.defaultLiteralType == 'number'
                ? const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  )
                : TextInputType.text,
            decoration: const InputDecoration(labelText: 'Valor'),
            onChanged: (text) {
              column.defaultValue = text;
              onChanged();
            },
          ),
      ],
      if (column.defaultMode == 'expression') ...[
        const SizedBox(height: 8),
        TextFormField(
          initialValue: column.defaultValue,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Expresión SQL (por ejemplo, CURRENT_TIMESTAMP)',
            helperText:
                'Se inserta tal cual en el DDL sin validar su sintaxis: revísala antes de continuar.',
            helperMaxLines: 3,
          ),
          onChanged: (text) {
            column.defaultValue = text;
            onChanged();
          },
        ),
      ],
    ],
  );
}

class _IndexesTab extends StatelessWidget {
  const _IndexesTab({
    required this.draft,
    required this.onAdd,
    required this.onRemove,
    required this.onChanged,
  });
  final CreateTableDraft draft;
  final VoidCallback onAdd;
  final void Function(int index) onRemove;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final columnNames = draft.columns
        .map((column) => column.name.trim())
        .where((name) => name.isNotEmpty)
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Añadir índice'),
            ),
          ),
        ),
        if (draft.indexes.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Todavía no hay índices añadidos.'),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            itemCount: draft.indexes.length,
            itemBuilder: (context, index) {
              final item = draft.indexes[index];
              return Card(
                key: ValueKey(item),
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              initialValue: item.name,
                              autocorrect: false,
                              enableSuggestions: false,
                              decoration: const InputDecoration(
                                labelText: 'Nombre del índice',
                              ),
                              onChanged: (text) {
                                item.name = text;
                                onChanged();
                              },
                            ),
                          ),
                          IconButton(
                            tooltip: 'Eliminar índice',
                            onPressed: () => onRemove(index),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Columnas'),
                      ),
                      Wrap(
                        spacing: 8,
                        children: columnNames
                            .map(
                              (column) => FilterChip(
                                label: Text(column),
                                selected: item.columns.contains(column),
                                onSelected: (selected) {
                                  if (selected) {
                                    item.columns.add(column);
                                  } else {
                                    item.columns.remove(column);
                                  }
                                  onChanged();
                                },
                              ),
                            )
                            .toList(),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Índice único'),
                        value: item.unique,
                        onChanged: (checked) {
                          item.unique = checked;
                          onChanged();
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ForeignKeysTab extends StatelessWidget {
  const _ForeignKeysTab({
    required this.draft,
    required this.onAdd,
    required this.onRemove,
    required this.onChanged,
    required this.loadingTables,
    required this.availableTables,
    required this.referenceColumnsCache,
    required this.loadingReferenceColumns,
    required this.ensureReferenceColumns,
  });
  final CreateTableDraft draft;
  final VoidCallback onAdd;
  final void Function(int index) onRemove;
  final VoidCallback onChanged;
  final bool loadingTables;
  final List<String> availableTables;
  final Map<String, List<String>> referenceColumnsCache;
  final Set<String> loadingReferenceColumns;
  final Future<void> Function(String table) ensureReferenceColumns;

  @override
  Widget build(BuildContext context) {
    final columnNames = draft.columns
        .map((column) => column.name.trim())
        .where((name) => name.isNotEmpty)
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Añadir clave foránea'),
            ),
          ),
        ),
        if (draft.foreignKeys.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Todavía no hay claves foráneas añadidas.'),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            itemCount: draft.foreignKeys.length,
            itemBuilder: (context, index) {
              final fk = draft.foreignKeys[index];
              final referenceColumns =
                  referenceColumnsCache[fk.referenceTable] ?? const [];
              return Card(
                key: ValueKey(fk),
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              initialValue: fk.name,
                              autocorrect: false,
                              enableSuggestions: false,
                              decoration: const InputDecoration(
                                labelText: 'Nombre de la restricción',
                              ),
                              onChanged: (text) {
                                fk.name = text;
                                onChanged();
                              },
                            ),
                          ),
                          IconButton(
                            tooltip: 'Eliminar clave foránea',
                            onPressed: () => onRemove(index),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        initialValue: fk.referenceSchema,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Esquema referenciado',
                        ),
                        onChanged: (text) {
                          fk.referenceSchema = text;
                          onChanged();
                        },
                      ),
                      const SizedBox(height: 8),
                      if (loadingTables)
                        const LinearProgressIndicator()
                      else
                        DropdownButtonFormField<String>(
                          initialValue:
                              availableTables.contains(fk.referenceTable)
                              ? fk.referenceTable
                              : null,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Tabla referenciada',
                          ),
                          items: availableTables
                              .map(
                                (table) => DropdownMenuItem(
                                  value: table,
                                  child: Text(table),
                                ),
                              )
                              .toList(),
                          onChanged: (selected) {
                            fk.referenceTable = selected ?? '';
                            fk.clearReferenceColumns();
                            onChanged();
                            if (selected != null) {
                              ensureReferenceColumns(selected);
                            }
                          },
                        ),
                      if (loadingReferenceColumns.contains(fk.referenceTable))
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: LinearProgressIndicator(),
                        ),
                      for (var pair = 0; pair < fk.columns.length; pair++)
                        _ForeignKeyPairFields(
                          key: ValueKey(
                            '$pair-${fk.columns.length}-${fk.referenceTable}',
                          ),
                          foreignKey: fk,
                          index: pair,
                          columnNames: columnNames,
                          referenceColumns: referenceColumns,
                          onChanged: onChanged,
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () {
                            fk.addPair();
                            onChanged();
                          },
                          icon: const Icon(Icons.add),
                          label: const Text('Añadir columna a la clave'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: fk.onDelete,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'ON DELETE',
                        ),
                        items: referentialActions
                            .map(
                              (action) => DropdownMenuItem(
                                value: action,
                                child: Text(referentialActionLabels[action]!),
                              ),
                            )
                            .toList(),
                        onChanged: (selected) {
                          fk.onDelete = selected!;
                          onChanged();
                        },
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: fk.onUpdate,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'ON UPDATE',
                        ),
                        items: referentialActions
                            .map(
                              (action) => DropdownMenuItem(
                                value: action,
                                child: Text(referentialActionLabels[action]!),
                              ),
                            )
                            .toList(),
                        onChanged: (selected) {
                          fk.onUpdate = selected!;
                          onChanged();
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _OptionsTab extends StatelessWidget {
  const _OptionsTab({
    required this.draft,
    required this.dbType,
    required this.onChanged,
  });
  final CreateTableDraft draft;
  final String dbType;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      TextFormField(
        initialValue: draft.comment,
        maxLines: 3,
        minLines: 1,
        decoration: const InputDecoration(labelText: 'Comentario de la tabla'),
        onChanged: (text) {
          draft.comment = text;
          onChanged();
        },
      ),
      if (dbType == 'mysql') ...[
        const SizedBox(height: 16),
        Text(
          'Opciones de MySQL/MariaDB',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: draft.engine,
          decoration: const InputDecoration(
            labelText: 'Motor de almacenamiento',
          ),
          onChanged: (text) {
            draft.engine = text;
            onChanged();
          },
        ),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: draft.charset,
          decoration: const InputDecoration(labelText: 'Juego de caracteres'),
          onChanged: (text) {
            draft.charset = text;
            onChanged();
          },
        ),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: draft.collation,
          decoration: const InputDecoration(labelText: 'Colación (opcional)'),
          onChanged: (text) {
            draft.collation = text;
            onChanged();
          },
        ),
      ] else ...[
        const SizedBox(height: 16),
        const Text(
          'El comentario de la tabla y de cada columna se aplican con '
          'COMMENT ON como sentencias separadas tras crear la tabla.',
        ),
      ],
    ],
  );
}

class _PreviewTab extends StatelessWidget {
  const _PreviewTab({required this.errors, required this.statements});
  final List<String> errors;
  final List<String> statements;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      if (errors.isNotEmpty)
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Corrige antes de continuar',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                ...errors.map((message) => Text('• $message')),
              ],
            ),
          ),
        )
      else if (statements.isEmpty)
        const Text('Añade al menos una columna para generar el SQL.')
      else
        for (var i = 0; i < statements.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sentencia ${i + 1}',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      statements[i],
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
    ],
  );
}

/// Un par «columna de esta tabla → columna referenciada» de una clave
/// foránea del diseñador; las claves compuestas tienen varios.
class _ForeignKeyPairFields extends StatelessWidget {
  const _ForeignKeyPairFields({
    super.key,
    required this.foreignKey,
    required this.index,
    required this.columnNames,
    required this.referenceColumns,
    required this.onChanged,
  });
  final ForeignKeyDraft foreignKey;
  final int index;
  final List<String> columnNames;
  final List<String> referenceColumns;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final fk = foreignKey;
    final suffix = fk.columns.length > 1 ? ' (${index + 1})' : '';
    final local = fk.columns[index];
    final reference = fk.referenceColumns[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: columnNames.contains(local) ? local : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Columna de esta tabla$suffix',
                ),
                items: columnNames
                    .map(
                      (column) =>
                          DropdownMenuItem(value: column, child: Text(column)),
                    )
                    .toList(),
                onChanged: (selected) {
                  fk.columns[index] = selected ?? '';
                  onChanged();
                },
              ),
            ),
            if (fk.columns.length > 1)
              IconButton(
                tooltip: 'Quitar columna ${index + 1} de la clave',
                onPressed: () {
                  fk.removePair(index);
                  onChanged();
                },
                icon: const Icon(Icons.remove_circle_outline),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (referenceColumns.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: referenceColumns.contains(reference)
                ? reference
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Columna referenciada$suffix',
            ),
            items: referenceColumns
                .map(
                  (column) =>
                      DropdownMenuItem(value: column, child: Text(column)),
                )
                .toList(),
            onChanged: (selected) {
              fk.referenceColumns[index] = selected ?? '';
              onChanged();
            },
          )
        else
          TextFormField(
            initialValue: reference,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Columna referenciada$suffix',
              helperText: 'Elige la tabla para ver sus columnas.',
            ),
            onChanged: (text) {
              fk.referenceColumns[index] = text;
              onChanged();
            },
          ),
      ],
    );
  }
}
