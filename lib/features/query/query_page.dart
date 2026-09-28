import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/database_gateway.dart';
import '../../core/workspace.dart';
import '../../core/widgets.dart';
import '../../core/full_export.dart';
import 'sql_parameters.dart';
import 'result_export.dart';
import 'sql_script.dart';
import 'script_results.dart';
import 'sql_completion.dart';
import 'sql_metadata_cache.dart';
import 'completion_bar.dart';

class QueryPage extends StatefulWidget {
  const QueryPage({super.key, required this.workspace});
  final Workspace workspace;
  @override
  State<QueryPage> createState() => _QueryPageState();
}

class _QueryPageState extends State<QueryPage> {
  final sql = TextEditingController();
  final sqlFocus = FocusNode();
  final sqlFieldKey = GlobalKey();
  final database = TextEditingController();
  final schema = TextEditingController();
  final parameters = TextEditingController();
  bool running = false;
  bool writeMode = false;
  bool stopOnError = true;
  bool transactionMode = false;
  String? executionId;
  String? error;
  Json? result;
  Json? scriptResult;
  List<SqlStatement>? scriptStatements;
  String? lastConnection;
  int offset = 0;
  Json? executedRequest;
  int generation = 0;
  late final metadataCache = SqlMetadataCache(widget.workspace.gateway);
  bool suggestionsEnabled = true;
  SqlCompletionResult? completion;

  @override
  void initState() {
    super.initState();
    sql.addListener(_updateCompletion);
    database.addListener(_updateCompletion);
    schema.addListener(_updateCompletion);
    metadataCache.addListener(_updateCompletion);
    sqlFocus.addListener(_onSqlFocusChange);
  }

  /// La barra de sugerencias solo se muestra con el editor enfocado.
  void _onSqlFocusChange() => setState(() {});

  @override
  void dispose() {
    sql.removeListener(_updateCompletion);
    database.removeListener(_updateCompletion);
    schema.removeListener(_updateCompletion);
    metadataCache.removeListener(_updateCompletion);
    sqlFocus.removeListener(_onSqlFocusChange);
    metadataCache.dispose();
    sql.dispose();
    sqlFocus.dispose();
    database.dispose();
    schema.dispose();
    parameters.dispose();
    super.dispose();
  }

  /// Recalcula las sugerencias para la posición actual del cursor. Se llama
  /// al escribir SQL, cambiar base/esquema y cuando el caché de metadatos
  /// recibe una respuesta (puede llegar después de varias pulsaciones).
  void _updateCompletion() {
    final connection = widget.workspace.selected;
    if (!suggestionsEnabled ||
        running ||
        connection == null ||
        !isRelational(connection)) {
      if (completion != null) setState(() => completion = null);
      return;
    }
    metadataCache.configure(
      connectionId: connection['id'] as String,
      database: database.text.trim(),
      schema: schema.text.trim(),
    );
    final selection = sql.selection;
    if (!selection.isValid || !selection.isCollapsed) {
      if (completion != null) setState(() => completion = null);
      return;
    }
    final result = sqlCompletions(
      script: sql.text,
      caret: selection.baseOffset,
      dbType: connection['dbType'] as String,
      currentSchema: schema.text.trim(),
      tables: metadataCache.tables,
      columnsByTable: metadataCache.columnsByTable,
    );
    setState(() => completion = result);
    if (result.relationSearch != null) {
      metadataCache.searchTables(result.relationSearch!);
    }
    for (final table in result.referencedTables) {
      metadataCache.ensureColumns(table);
    }
  }

  /// Inserta [item] en el lugar del token bajo el cursor y conserva el foco.
  void _applyCompletion(SqlCompletionItem item) {
    final current = completion;
    if (current == null) return;
    final applied = applySqlCompletion(sql.text, current, item);
    sql.value = TextEditingValue(
      text: applied.sql,
      selection: TextSelection.collapsed(offset: applied.caret),
    );
    sqlFocus.requestFocus();
  }

  /// SQL a ejecutar con «Ejecutar»: la selección del editor si la hay; si
  /// no, la sentencia bajo el cursor cuando hay varias; con una sola, esa.
  String? _selectedOrCurrentSql(String dbType) {
    final text = sql.text;
    if (text.trim().isEmpty) return null;
    final selection = sql.selection;
    if (selection.isValid && !selection.isCollapsed) {
      final selected = selection.textInside(text).trim();
      if (selected.isNotEmpty) return selected;
    }
    List<SqlStatement> statements;
    try {
      statements = splitSqlScript(text, dbType: dbType);
    } on FormatException {
      return text.trim();
    }
    if (statements.isEmpty) return null;
    if (statements.length == 1) return statements.single.sql;
    final cursor = selection.isValid ? selection.baseOffset : text.length;
    return (statementAt(statements, cursor) ?? statements.first).sql;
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
    String? resolvedSql;
    if (!next) {
      resolvedSql = _selectedOrCurrentSql(connection['dbType'] as String);
      if (resolvedSql == null || resolvedSql.isEmpty) return;
      try {
        prepared = prepareSql(resolvedSql, parameters.text);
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
            'sourceSql': resolvedSql,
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
      if (!next) {
        result = null;
        scriptResult = null;
        scriptStatements = null;
      }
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

  Future<void> runScript() async {
    final connection = widget.workspace.selected;
    if (connection == null || running) return;
    if (sql.text.trim().isEmpty) {
      showMessage(context, 'Escribe un script para ejecutarlo.');
      return;
    }
    if (parameters.text.trim().isNotEmpty) {
      showMessage(
        context,
        'Los parámetros JSON solo se aplican a una sentencia; bórralos para ejecutar el script completo.',
      );
      return;
    }
    List<SqlStatement> statements;
    try {
      statements = splitSqlScript(
        sql.text,
        dbType: connection['dbType'] as String,
      );
    } on FormatException catch (failure) {
      showMessage(context, failure.message);
      return;
    }
    if (statements.isEmpty) {
      showMessage(context, 'No hay sentencias para ejecutar en el script.');
      return;
    }
    if (statements.length > 500) {
      showMessage(
        context,
        'El script supera el límite de 500 sentencias (${statements.length}).',
      );
      return;
    }
    final totalBytes = statements.fold<int>(
      0,
      (sum, statement) => sum + utf8.encode(statement.sql).length,
    );
    if (totalBytes > 2 * 1024 * 1024) {
      showMessage(context, 'El script supera el límite de 2 MiB.');
      return;
    }
    final write = writeMode && connection['readOnly'] != true;
    final wantsTransaction = write && transactionMode;
    final connectionVersion = generation;
    if (write &&
        !await confirmAction(
          context,
          title: 'Permitir escritura de script',
          message:
              'El script podrá modificar datos en ${statements.length} '
              'sentencia${statements.length == 1 ? '' : 's'}. Revisa el SQL antes de continuar.',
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
    executionId = DateTime.now().microsecondsSinceEpoch.toString();
    final request = <String, dynamic>{
      'connectionId': connection['id'],
      'database': database.text.trim(),
      'schema': schema.text.trim(),
      'statements': [for (final statement in statements) statement.sql],
      'executionId': executionId,
      'readOnly': !write,
      'confirmedWrite': write,
      'productionConfirmation': write && connection['isProduction'] == true
          ? connection['name']
          : '',
      'stopOnError': stopOnError,
      'transaction': wantsTransaction,
      'pageSize': 100,
    };
    setState(() {
      running = true;
      error = null;
      result = null;
      scriptResult = null;
      scriptStatements = statements;
    });
    bool success = false;
    String? failure;
    final watch = Stopwatch()..start();
    try {
      final data = jsonMap(
        await widget.workspace.gateway.call('script', request),
      );
      success =
          data['cancelled'] != true &&
          ((data['failedIndex'] as num?)?.toInt() ?? -1) < 0;
      if (mounted &&
          generation == requestGeneration &&
          widget.workspace.selectedId == request['connectionId']) {
        setState(() => scriptResult = data);
      }
    } catch (exception) {
      failure = exception.toString();
      if (mounted &&
          generation == requestGeneration &&
          widget.workspace.selectedId == request['connectionId']) {
        setState(() => error = failure);
      }
    } finally {
      try {
        await widget.workspace.record({
          'connectionId': request['connectionId'],
          'connectionName': connection['name'],
          'database': request['database'],
          'schema': request['schema'],
          'sql': sql.text,
          'parametersJson': '',
          'script': true,
          'success': success,
          'error': failure,
          'executionTimeMs': watch.elapsedMilliseconds,
        });
      } catch (_) {
        if (mounted) {
          showMessage(
            context,
            'El script terminó, pero no se pudo guardar el historial cifrado.',
          );
        }
      }
      if (mounted && generation == requestGeneration) {
        setState(() => running = false);
      }
    }
  }

  /// Sitúa el cursor del editor sobre `statement`, por ejemplo al tocar el
  /// error de una tarjeta de resultado de script.
  void _locateStatement(SqlStatement statement) {
    final length = sql.text.length;
    final start = statement.start.clamp(0, length).toInt();
    final end = statement.end.clamp(0, length).toInt();
    sql.selection = TextSelection(baseOffset: start, extentOffset: end);
    sqlFocus.requestFocus();
    final fieldContext = sqlFieldKey.currentContext;
    if (fieldContext != null) {
      Scrollable.ensureVisible(
        fieldContext,
        duration: const Duration(milliseconds: 200),
      );
    }
  }

  void formatCurrentSql() {
    if (sql.text.trim().isEmpty) return;
    try {
      final formatted = formatSql(
        sql.text,
        dbType: '${widget.workspace.selected?['dbType'] ?? 'postgres'}',
      );
      setState(() => sql.text = formatted);
    } on FormatException catch (failure) {
      showMessage(context, 'No se pudo formatear: ${failure.message}');
    }
  }

  Future<void> openScriptFile() async {
    try {
      final opened = await const ResultExporter().openScript();
      if (opened == null || !mounted) return;
      setState(() {
        sql.text = '${opened['text'] ?? ''}';
        result = null;
        scriptResult = null;
        scriptStatements = null;
        error = null;
      });
      showMessage(
        context,
        'Archivo «${opened['name'] ?? 'script.sql'}» cargado.',
      );
    } on FormatException catch (failure) {
      if (mounted) showMessage(context, failure.message);
    } catch (_) {
      if (mounted) showMessage(context, 'No se pudo abrir el archivo.');
    }
  }

  Future<void> saveScriptFile({required bool share}) async {
    if (sql.text.trim().isEmpty) {
      showMessage(context, 'Escribe una consulta o script para guardarlo.');
      return;
    }
    try {
      final message = await const ResultExporter().saveOrShareScript(
        sql.text,
        share: share,
      );
      if (mounted) showMessage(context, message);
    } on FormatException catch (failure) {
      if (mounted) showMessage(context, failure.message);
    } catch (_) {
      if (mounted) {
        showMessage(
          context,
          'No se pudo completar la operación con el archivo.',
        );
      }
    }
  }

  Future<void> _handleMenuAction(String value) async {
    switch (value) {
      case 'format':
        formatCurrentSql();
        break;
      case 'open':
        await openScriptFile();
        break;
      case 'save':
        await saveScriptFile(share: false);
        break;
      case 'share':
        await saveScriptFile(share: true);
        break;
      case 'snippet':
        await saveSnippet();
        break;
      case 'history':
        await library(true);
        break;
      case 'library':
        await library(false);
        break;
    }
  }

  /// Solo para el resultado de una sentencia ejecutada en modo lectura (no
  /// para scripts ni para una escritura confirmada).
  bool get canExportFullResult =>
      result != null &&
      executedRequest != null &&
      executedRequest!['readOnly'] == true;

  Future<void> exportFullResult() async {
    final request = executedRequest;
    final connection = widget.workspace.selected;
    if (request == null || connection == null || !canExportFullResult) return;
    await showFullExportDialog(
      context,
      gateway: widget.workspace.gateway,
      request: {
        'connectionId': request['connectionId'],
        'database': request['database'],
        'schema': request['schema'],
        'sql': request['sql'],
        if (request['parameters'] != null) 'parameters': request['parameters'],
      },
      baseName: '${connection['name']}',
    );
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
                                        '${entry['script'] == true ? ' · script' : ''}'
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
        scriptResult = null;
        scriptStatements = null;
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
      scriptResult = null;
      scriptStatements = null;
      writeMode = false;
      transactionMode = false;
    }
    // Un borrador del explorador (Workspace.openInConsole) prevalece sobre el
    // reinicio anterior: llega con su propia base y esquema.
    final draft = workspace.takeQueryDraft();
    if (draft != null) {
      sql.text = '${draft['sql'] ?? ''}';
      database.text = '${draft['database'] ?? ''}';
      schema.text = '${draft['schema'] ?? ''}';
      result = null;
      scriptResult = null;
      scriptStatements = null;
      error = null;
      writeMode = false;
      transactionMode = false;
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
    final canWrite = connection['readOnly'] != true;
    final form = ListView(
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
          key: sqlFieldKey,
          controller: sql,
          focusNode: sqlFocus,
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
            'Usa :nombre, \${nombre} o {{nombre}} en el SQL. Solo se aplican '
            'a «Ejecutar»; un script los ignora.',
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
        if (canWrite)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Permitir escritura'),
            subtitle: const Text('Cada ejecución requiere confirmación.'),
            value: writeMode,
            onChanged: running
                ? null
                : (value) => setState(() {
                    writeMode = value;
                    if (!value) transactionMode = false;
                  }),
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('🔒 Conexión protegida: solo lectura'),
          ),
        ExpansionTile(
          title: const Text('Opciones de script'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Detener en el primer error'),
              value: stopOnError,
              onChanged: running
                  ? null
                  : (value) => setState(() => stopOnError = value ?? true),
            ),
            if (writeMode && canWrite)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ejecutar en una transacción'),
                subtitle: const Text(
                  'MySQL/MariaDB confirma implícitamente las sentencias DDL: '
                  'esos cambios no se revierten aunque la transacción falle.',
                ),
                value: transactionMode,
                onChanged: running
                    ? null
                    : (value) => setState(() => transactionMode = value),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: running ? null : execute,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Ejecutar'),
            ),
            OutlinedButton.icon(
              onPressed: running ? null : runScript,
              icon: const Icon(Icons.playlist_play),
              label: const Text('Ejecutar script'),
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
            PopupMenuButton<String>(
              tooltip: 'Más acciones',
              enabled: !running,
              onSelected: (value) => _handleMenuAction(value),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'format', child: Text('Formatear')),
                PopupMenuItem(value: 'open', child: Text('Abrir .sql')),
                PopupMenuItem(value: 'save', child: Text('Guardar .sql')),
                PopupMenuItem(value: 'share', child: Text('Compartir .sql')),
                PopupMenuItem(
                  value: 'snippet',
                  child: Text('Guardar en biblioteca'),
                ),
                PopupMenuItem(value: 'history', child: Text('Historial')),
                PopupMenuItem(value: 'library', child: Text('Biblioteca')),
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.more_horiz),
                    SizedBox(width: 8),
                    Text('Más'),
                  ],
                ),
              ),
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
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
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
              if (canExportFullResult)
                OutlinedButton.icon(
                  onPressed: exportFullResult,
                  icon: const Icon(Icons.save_alt),
                  label: const Text('Exportar todo el resultado'),
                ),
            ],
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
        if (scriptResult != null)
          ScriptResults(
            result: scriptResult!,
            statements: scriptStatements ?? const [],
            onLocateError: _locateStatement,
          ),
      ],
    );
    // Bajo el editor, el teclado taparía la barra (sobre todo en horizontal):
    // mientras se escribe queda fija al pie, justo encima del teclado.
    return Column(
      children: [
        Expanded(child: form),
        if (sqlFocus.hasFocus)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: CompletionBar(
                result: running ? null : completion,
                enabled: suggestionsEnabled,
                onSelect: _applyCompletion,
                onToggle: (value) => setState(() {
                  suggestionsEnabled = value;
                  if (!value) completion = null;
                }),
              ),
            ),
          ),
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
