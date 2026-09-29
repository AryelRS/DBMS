import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database_gateway.dart';
import '../../../core/workspace.dart';
import '../../../core/widgets.dart';
import '../../../core/ui.dart';
import 'table_ddl.dart';

/// Pestaña «Estructura»: columnas ya cargadas por la página contenedora, más
/// índices y claves foráneas. `TabBarView` no construye una pestaña hasta que
/// se muestra por primera vez, así que la carga de índices/FK es perezosa de
/// forma natural; `AutomaticKeepAliveClientMixin` evita recargarlos cada vez
/// que la persona vuelve a esta pestaña.
///
/// Las operaciones de estructura (añadir/renombrar/eliminar columna, añadir/
/// eliminar índice o clave foránea, renombrar/eliminar tabla) solo se
/// ofrecen cuando la conexión no es de solo lectura, la tabla no es una
/// vista y el motor está entre los admitidos por [supportsTableDesigner]:
/// SQL Server queda pendiente de validación.
class TableStructureTab extends StatefulWidget {
  const TableStructureTab({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
    required this.schema,
    required this.table,
    required this.columns,
    required this.isView,
    required this.onColumnsChanged,
    required this.onTableGone,
  });
  final Workspace workspace;
  final Json connection;
  final String database, schema, table;
  final List<Json> columns;
  final bool isView;

  /// Se llama tras añadir, renombrar o eliminar una columna: la lista de
  /// columnas la posee la página contenedora (también la usa «Datos»).
  final Future<void> Function() onColumnsChanged;

  /// Se llama tras renombrar o eliminar la tabla: su identidad cambió, así
  /// que la página contenedora vuelve al explorador.
  final VoidCallback onTableGone;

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

  String get dbType => widget.connection['dbType'] as String;
  bool get canEditStructure =>
      !widget.isView &&
      widget.connection['readOnly'] != true &&
      supportsTableDesigner(dbType);
  bool get pendingDialect =>
      !widget.isView &&
      widget.connection['readOnly'] != true &&
      !supportsTableDesigner(dbType);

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

  /// Ejecuta `statements` con el método `script`, pidiendo confirmación (y el
  /// nombre exacto de la conexión si es de producción). MySQL/MariaDB no
  /// admite DDL transaccional: cada sentencia se confirma de inmediato y no
  /// se puede revertir si una posterior falla.
  Future<bool> runStatements(
    List<String> statements, {
    required String title,
    required String message,
  }) async {
    if (statements.isEmpty || busy) return false;
    final isProduction = widget.connection['isProduction'] == true;
    final warning = dbType == 'mysql'
        ? ' MySQL/MariaDB confirma cada sentencia de inmediato: si una '
              'posterior falla, las anteriores no se revierten.'
        : ' Se ejecuta en una única transacción: si una sentencia falla, se '
              'revierten todas.';
    final accepted = await confirmAction(
      context,
      title: title,
      message: '$message$warning',
      connectionName: isProduction ? '${widget.connection['name']}' : null,
    );
    if (!mounted || !accepted) return false;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final executionId = 'estructura-${DateTime.now().microsecondsSinceEpoch}';
      final result = jsonMap(
        await widget.workspace.gateway.call('script', {
          'connectionId': widget.connection['id'],
          'database': widget.database,
          'schema': widget.schema,
          'statements': statements,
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
      if (!mounted) return true;
      showMessage(context, 'Estructura actualizada.');
      return true;
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addColumn() async {
    final draft = await showDialog<ColumnDraft>(
      context: context,
      builder: (_) => _ColumnFormDialog(dbType: dbType),
    );
    if (draft == null || !mounted) return;
    List<String> statements;
    try {
      statements = buildAddColumnStatements(
        type: dbType,
        schema: widget.schema,
        table: widget.table,
        column: draft,
      );
    } on DatabaseException catch (failure) {
      showMessage(context, failure.message);
      return;
    }
    final ok = await runStatements(
      statements,
      title: 'Añadir columna',
      message:
          'Se añadirá la columna «${draft.name.trim()}» a ${widget.table}.',
    );
    if (ok) {
      await widget.onColumnsChanged();
      await load();
    }
  }

  Future<void> renameColumn(String oldName) async {
    final newName = await _promptText(
      context,
      title: 'Renombrar columna',
      label: 'Nuevo nombre de «$oldName»',
      initial: oldName,
    );
    if (newName == null || newName == oldName || !mounted) return;
    final statement = buildRenameColumnStatement(
      type: dbType,
      schema: widget.schema,
      table: widget.table,
      oldName: oldName,
      newName: newName,
    );
    final ok = await runStatements(
      [statement],
      title: 'Renombrar columna',
      message: '«$oldName» pasará a llamarse «$newName» en ${widget.table}.',
    );
    if (ok) await widget.onColumnsChanged();
  }

  Future<void> deleteColumn(String name) async {
    final statement = buildDropColumnStatement(
      type: dbType,
      schema: widget.schema,
      table: widget.table,
      column: name,
    );
    final ok = await runStatements(
      [statement],
      title: 'Eliminar columna',
      message:
          'Se eliminará la columna «$name» de ${widget.table} y sus datos. Esta acción no se puede deshacer.',
    );
    if (ok) {
      await widget.onColumnsChanged();
      await load();
    }
  }

  Future<void> addIndex() async {
    final draft = await showDialog<IndexDraft>(
      context: context,
      builder: (_) => _IndexFormDialog(
        columns: widget.columns.map((c) => '${c['name']}').toList(),
      ),
    );
    if (draft == null || !mounted) return;
    final statement = buildAddIndexStatement(
      type: dbType,
      schema: widget.schema,
      table: widget.table,
      index: draft,
    );
    final ok = await runStatements(
      [statement],
      title: 'Añadir índice',
      message: 'Se creará el índice «${draft.name.trim()}» en ${widget.table}.',
    );
    if (ok) await load();
  }

  Future<void> deleteIndex(String name) async {
    final statement = buildDropIndexStatement(
      type: dbType,
      schema: widget.schema,
      table: widget.table,
      index: name,
    );
    final ok = await runStatements(
      [statement],
      title: 'Eliminar índice',
      message: 'Se eliminará el índice «$name».',
    );
    if (ok) await load();
  }

  Future<void> addForeignKey() async {
    final draft = await showDialog<ForeignKeyDraft>(
      context: context,
      builder: (_) => _ForeignKeyFormDialog(
        workspace: widget.workspace,
        connection: widget.connection,
        database: widget.database,
        schema: widget.schema,
        columns: widget.columns.map((c) => '${c['name']}').toList(),
      ),
    );
    if (draft == null || !mounted) return;
    List<String> statements;
    try {
      statements = [
        buildAddForeignKeyStatement(
          type: dbType,
          schema: widget.schema,
          table: widget.table,
          foreignKey: draft,
        ),
      ];
    } on DatabaseException catch (failure) {
      showMessage(context, failure.message);
      return;
    }
    final ok = await runStatements(
      statements,
      title: 'Añadir clave foránea',
      message:
          'Se creará la clave foránea «${draft.name.trim()}» en ${widget.table}.',
    );
    if (ok) await load();
  }

  Future<void> deleteForeignKey(String name) async {
    final statement = buildDropForeignKeyStatement(
      type: dbType,
      schema: widget.schema,
      table: widget.table,
      foreignKey: name,
    );
    final ok = await runStatements(
      [statement],
      title: 'Eliminar clave foránea',
      message: 'Se eliminará la clave foránea «$name».',
    );
    if (ok) await load();
  }

  Future<void> renameTable() async {
    final newName = await _promptText(
      context,
      title: 'Renombrar tabla',
      label: 'Nuevo nombre de «${widget.table}»',
      initial: widget.table,
    );
    if (newName == null || newName == widget.table || !mounted) return;
    final statement = buildRenameTableStatement(
      type: dbType,
      schema: widget.schema,
      table: widget.table,
      newName: newName,
    );
    final ok = await runStatements(
      [statement],
      title: 'Renombrar tabla',
      message: '«${widget.table}» pasará a llamarse «$newName».',
    );
    if (ok) widget.onTableGone();
  }

  Future<void> deleteTable() async {
    final fullName = tableDisplayName(widget.schema, widget.table);
    final confirmed = await _confirmDropTable(context, fullName);
    if (!mounted || !confirmed) return;
    final statement = buildDropTableStatement(
      type: dbType,
      schema: widget.schema,
      table: widget.table,
    );
    final ok = await runStatements(
      [statement],
      title: 'Eliminar tabla',
      message:
          'Se eliminará $fullName y todos sus datos. Esta acción no se puede deshacer.',
    );
    if (ok) widget.onTableGone();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Columnas',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (canEditStructure)
              IconButton(
                tooltip: 'Añadir columna',
                onPressed: busy ? null : addColumn,
                icon: const Icon(Icons.add),
              ),
          ],
        ),
        const SizedBox(height: 8),
        ...widget.columns.map(
          (column) => _StructureSurface(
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
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Copiar nombre de columna',
                    onPressed: () => copyName('${column['name']}'),
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                  if (canEditStructure)
                    PopupMenuButton<String>(
                      tooltip: 'Acciones de la columna',
                      enabled: !busy,
                      onSelected: (value) {
                        final name = '${column['name']}';
                        if (value == 'rename') renameColumn(name);
                        if (value == 'delete') deleteColumn(name);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'rename',
                          child: Text('Renombrar columna'),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text('Eliminar columna'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                'Índices',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (canEditStructure)
              IconButton(
                tooltip: 'Añadir índice',
                onPressed: busy ? null : addIndex,
                icon: const Icon(Icons.add),
              ),
            IconButton(
              tooltip: 'Actualizar estructura',
              onPressed: busy ? null : load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          _StructureSurface(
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
          (index) => _StructureSurface(
            child: ListTile(
              title: Text('${index['name']}'),
              subtitle: Text(
                '${(index['columns'] as List? ?? const []).join(', ')}'
                '${index['is_unique'] == true ? ' · Único' : ''}',
              ),
              trailing: canEditStructure
                  ? IconButton(
                      tooltip: 'Eliminar índice',
                      onPressed: busy
                          ? null
                          : () => deleteIndex('${index['name']}'),
                      icon: const Icon(Icons.delete_outline),
                    )
                  : null,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                'Claves foráneas',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (canEditStructure)
              IconButton(
                tooltip: 'Añadir clave foránea',
                onPressed: busy ? null : addForeignKey,
                icon: const Icon(Icons.add),
              ),
          ],
        ),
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
          return _StructureSurface(
            child: ListTile(
              title: Text('${key['name']}'),
              subtitle: Text('${key['column']} → $target.${key['ref_column']}'),
              trailing: canEditStructure
                  ? IconButton(
                      tooltip: 'Eliminar clave foránea',
                      onPressed: busy
                          ? null
                          : () => deleteForeignKey('${key['name']}'),
                      icon: const Icon(Icons.delete_outline),
                    )
                  : null,
            ),
          );
        }),
        if (canEditStructure || pendingDialect) ...[
          const SizedBox(height: 16),
          Text('Tabla', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          if (pendingDialect)
            const _StructureSurface(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'El diseño de estructura está pendiente de validación en este motor.',
                ),
              ),
            )
          else
            _StructureSurface(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    DbmsButton(
                      onPressed: busy ? null : renameTable,
                      icon: const Icon(Icons.drive_file_rename_outline),
                      child: const Text('Renombrar tabla'),
                    ),
                    DbmsButton(
                      onPressed: busy ? null : deleteTable,
                      icon: const Icon(Icons.delete_forever_outlined),
                      child: const Text('Eliminar tabla'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// Cuadro de diálogo genérico de un único campo de texto, usado para
/// renombrar columnas y tablas.
Future<String?> _promptText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      scrollable: true,
      content: TextField(
        controller: controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: label),
      ),
      actions: [
        DbmsButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        DbmsButton(
          primary: true,
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('Guardar'),
        ),
      ],
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 250));
  controller.dispose();
  if (result == null || result.isEmpty) return null;
  return result;
}

/// Exige escribir el nombre completo de la tabla antes de eliminarla; se
/// suma a la confirmación de nombre de conexión cuando es de producción.
Future<bool> _confirmDropTable(BuildContext context, String fullName) async {
  final controller = TextEditingController();
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Eliminar tabla'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Esta acción no se puede deshacer. Escribe «$fullName» para confirmar.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Nombre completo de la tabla',
              ),
            ),
          ],
        ),
        actions: [
          DbmsButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          DbmsButton(
            primary: true,
            onPressed: controller.text == fullName
                ? () => Navigator.pop(context, true)
                : null,
            child: const Text('Eliminar'),
          ),
        ],
      ),
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 250));
  controller.dispose();
  return result ?? false;
}

/// Editor del valor predeterminado de una columna: ninguno, literal (texto,
/// número o verdadero/falso) o expresión avanzada con aviso.
class _DefaultValueEditor extends StatefulWidget {
  const _DefaultValueEditor({required this.column, required this.onChanged});
  final ColumnDraft column;
  final VoidCallback onChanged;
  @override
  State<_DefaultValueEditor> createState() => _DefaultValueEditorState();
}

class _DefaultValueEditorState extends State<_DefaultValueEditor> {
  late final value = TextEditingController(text: widget.column.defaultValue);
  @override
  void dispose() {
    value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      DropdownButtonFormField<String>(
        initialValue: widget.column.defaultMode,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Valor predeterminado'),
        items: columnDefaultModeLabels.entries
            .map(
              (entry) =>
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            )
            .toList(),
        onChanged: (selected) => setState(() {
          widget.column.defaultMode = selected!;
          widget.onChanged();
        }),
      ),
      if (widget.column.defaultMode == 'literal') ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: widget.column.defaultLiteralType,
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
          onChanged: (selected) => setState(() {
            widget.column.defaultLiteralType = selected!;
            widget.onChanged();
          }),
        ),
        const SizedBox(height: 8),
        if (widget.column.defaultLiteralType == 'boolean')
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Verdadero'),
            value: widget.column.defaultValue.trim().toLowerCase() == 'true',
            onChanged: (checked) => setState(() {
              widget.column.defaultValue = checked ? 'true' : 'false';
              widget.onChanged();
            }),
          )
        else
          TextField(
            controller: value,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: widget.column.defaultLiteralType == 'number'
                ? const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  )
                : TextInputType.text,
            decoration: const InputDecoration(labelText: 'Valor'),
            onChanged: (text) {
              widget.column.defaultValue = text;
              widget.onChanged();
            },
          ),
      ],
      if (widget.column.defaultMode == 'expression') ...[
        const SizedBox(height: 8),
        TextField(
          controller: value,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Expresión SQL (por ejemplo, CURRENT_TIMESTAMP)',
            helperText:
                'Se inserta tal cual en el DDL sin validar su sintaxis: revísala antes de continuar.',
            helperMaxLines: 3,
          ),
          onChanged: (text) {
            widget.column.defaultValue = text;
            widget.onChanged();
          },
        ),
      ],
    ],
  );
}

/// Formulario de una columna nueva para `ALTER TABLE ... ADD COLUMN`.
class _ColumnFormDialog extends StatefulWidget {
  const _ColumnFormDialog({required this.dbType});
  final String dbType;
  @override
  State<_ColumnFormDialog> createState() => _ColumnFormDialogState();
}

class _ColumnFormDialogState extends State<_ColumnFormDialog> {
  late final draft = ColumnDraft(
    dataType: (tableColumnTypes[widget.dbType] ?? const ['']).first,
  );
  final name = TextEditingController();
  final length = TextEditingController();
  final scale = TextEditingController();
  final comment = TextEditingController();
  List<String> get errors => validateColumnDraft(draft, widget.dbType);
  @override
  void dispose() {
    name.dispose();
    length.dispose();
    scale.dispose();
    comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Añadir columna'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: name,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Nombre de columna'),
            onChanged: (text) => setState(() => draft.name = text),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: draft.dataType,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Tipo de dato'),
            items: (tableColumnTypes[widget.dbType] ?? const [])
                .map((type) => DropdownMenuItem(value: type, child: Text(type)))
                .toList(),
            onChanged: (selected) => setState(() => draft.dataType = selected!),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: length,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Longitud'),
                  onChanged: (text) => setState(() => draft.length = text),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: scale,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Escala'),
                  onChanged: (text) => setState(() => draft.scale = text),
                ),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Permite NULL'),
            value: draft.nullable,
            onChanged: (checked) => setState(() => draft.nullable = checked),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Único'),
            value: draft.unique,
            onChanged: (checked) => setState(() => draft.unique = checked),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Autoincremento'),
            value: draft.autoIncrement,
            onChanged: (checked) =>
                setState(() => draft.autoIncrement = checked),
          ),
          const SizedBox(height: 8),
          _DefaultValueEditor(column: draft, onChanged: () => setState(() {})),
          const SizedBox(height: 12),
          TextField(
            controller: comment,
            decoration: const InputDecoration(
              labelText: 'Comentario (opcional)',
            ),
            onChanged: (text) => setState(() => draft.comment = text),
          ),
          if (errors.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...errors.map(
              (message) => Text(
                message,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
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
        onPressed: errors.isEmpty ? () => Navigator.pop(context, draft) : null,
        child: const Text('Añadir'),
      ),
    ],
  );
}

/// Formulario de un índice nuevo: nombre, columnas existentes y unicidad.
class _IndexFormDialog extends StatefulWidget {
  const _IndexFormDialog({required this.columns});
  final List<String> columns;
  @override
  State<_IndexFormDialog> createState() => _IndexFormDialogState();
}

class _IndexFormDialogState extends State<_IndexFormDialog> {
  final draft = IndexDraft();
  final name = TextEditingController();
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Añadir índice'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: name,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Nombre del índice'),
            onChanged: (text) => setState(() => draft.name = text),
          ),
          const SizedBox(height: 12),
          const Text('Columnas'),
          Wrap(
            spacing: 8,
            children: widget.columns
                .map(
                  (column) => FilterChip(
                    label: Text(column),
                    selected: draft.columns.contains(column),
                    onSelected: (selected) => setState(() {
                      if (selected) {
                        draft.columns.add(column);
                      } else {
                        draft.columns.remove(column);
                      }
                    }),
                  ),
                )
                .toList(),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Índice único'),
            value: draft.unique,
            onChanged: (checked) => setState(() => draft.unique = checked),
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
        onPressed: draft.name.trim().isEmpty || draft.columns.isEmpty
            ? null
            : () => Navigator.pop(context, draft),
        child: const Text('Añadir'),
      ),
    ],
  );
}

/// Formulario de una clave foránea nueva: la tabla y columna referenciadas
/// se eligen de los metadatos de la base, no se escriben a mano.
class _ForeignKeyFormDialog extends StatefulWidget {
  const _ForeignKeyFormDialog({
    required this.workspace,
    required this.connection,
    required this.database,
    required this.schema,
    required this.columns,
  });
  final Workspace workspace;
  final Json connection;
  final String database, schema;
  final List<String> columns;
  @override
  State<_ForeignKeyFormDialog> createState() => _ForeignKeyFormDialogState();
}

class _ForeignKeyFormDialogState extends State<_ForeignKeyFormDialog> {
  final draft = ForeignKeyDraft();
  final name = TextEditingController();
  bool loadingTables = true;
  List<String> tables = [];
  bool loadingColumns = false;
  List<String> referenceColumns = [];

  @override
  void initState() {
    super.initState();
    draft.column = widget.columns.isNotEmpty ? widget.columns.first : '';
    draft.referenceSchema = widget.schema;
    loadTables();
  }

  @override
  void dispose() {
    name.dispose();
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
        tables = result
            .map((table) => '${table['name'] ?? ''}')
            .where((table) => table.isNotEmpty)
            .toList();
        loadingTables = false;
      });
    } catch (_) {
      if (mounted) setState(() => loadingTables = false);
    }
  }

  Future<void> loadColumnsOf(String table) async {
    setState(() {
      loadingColumns = true;
      referenceColumns = [];
      draft.referenceColumn = '';
    });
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
      setState(() {
        referenceColumns = result
            .map((column) => '${column['name'] ?? ''}')
            .where((column) => column.isNotEmpty)
            .toList();
        if (referenceColumns.isNotEmpty) {
          draft.referenceColumn = referenceColumns.first;
        }
      });
    } finally {
      if (mounted) setState(() => loadingColumns = false);
    }
  }

  bool get valid =>
      draft.name.trim().isNotEmpty &&
      draft.column.trim().isNotEmpty &&
      draft.referenceTable.trim().isNotEmpty &&
      draft.referenceColumn.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Añadir clave foránea'),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: name,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Nombre de la restricción',
            ),
            onChanged: (text) => setState(() => draft.name = text),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: draft.column.isEmpty ? null : draft.column,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Columna de esta tabla',
            ),
            items: widget.columns
                .map(
                  (column) =>
                      DropdownMenuItem(value: column, child: Text(column)),
                )
                .toList(),
            onChanged: (selected) => setState(() => draft.column = selected!),
          ),
          const SizedBox(height: 12),
          if (loadingTables)
            const LinearProgressIndicator()
          else
            DropdownButtonFormField<String>(
              initialValue: draft.referenceTable.isEmpty
                  ? null
                  : draft.referenceTable,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Tabla referenciada',
              ),
              items: tables
                  .map(
                    (table) =>
                        DropdownMenuItem(value: table, child: Text(table)),
                  )
                  .toList(),
              onChanged: (selected) {
                setState(() => draft.referenceTable = selected!);
                loadColumnsOf(selected!);
              },
            ),
          const SizedBox(height: 12),
          if (loadingColumns)
            const LinearProgressIndicator()
          else if (referenceColumns.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: draft.referenceColumn.isEmpty
                  ? null
                  : draft.referenceColumn,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Columna referenciada',
              ),
              items: referenceColumns
                  .map(
                    (column) =>
                        DropdownMenuItem(value: column, child: Text(column)),
                  )
                  .toList(),
              onChanged: (selected) =>
                  setState(() => draft.referenceColumn = selected!),
            ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: draft.onDelete,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'ON DELETE'),
            items: referentialActions
                .map(
                  (action) => DropdownMenuItem(
                    value: action,
                    child: Text(referentialActionLabels[action]!),
                  ),
                )
                .toList(),
            onChanged: (selected) => setState(() => draft.onDelete = selected!),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: draft.onUpdate,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'ON UPDATE'),
            items: referentialActions
                .map(
                  (action) => DropdownMenuItem(
                    value: action,
                    child: Text(referentialActionLabels[action]!),
                  ),
                )
                .toList(),
            onChanged: (selected) => setState(() => draft.onUpdate = selected!),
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
        onPressed: valid ? () => Navigator.pop(context, draft) : null,
        child: const Text('Añadir'),
      ),
    ],
  );
}

/// Filas unidas por divisores; la estructura ocupa un solo panel técnico.
class _StructureSurface extends StatelessWidget {
  const _StructureSurface({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: child,
  );
}
