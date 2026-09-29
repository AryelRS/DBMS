import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/adaptive.dart';
import '../../core/app_theme.dart';
import '../../core/ui.dart';
import '../browse/browse_page.dart';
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

/// Pie de un resultado: filas mostradas y página para una consulta, o filas
/// afectadas para una sentencia sin columnas.
String resultSummary(Json result, int offset) {
  final rows = (result['rows'] as List?)?.length ?? 0;
  if ((result['columns'] as List?)?.isEmpty ?? true) {
    return '${result['affected_rows'] ?? 0} filas afectadas';
  }
  final page = offset ~/ 50 + 1;
  if (rows == 0) return 'Sin filas · Página $page';
  return 'Filas ${offset + 1}–${offset + rows} · Página $page';
}

class QueryPage extends StatefulWidget {
  const QueryPage({super.key, required this.workspace, this.workspaceSize});
  final Workspace workspace;
  final WorkspaceSize? workspaceSize;
  @override
  State<QueryPage> createState() => QueryPageState();
}

class QueryPageState extends State<QueryPage> {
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
  int selectedPanel = 0;
  bool splitPanels = false;
  bool structureVisited = false;

  void focusEditor() {
    setState(() => selectedPanel = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) sqlFocus.requestFocus();
    });
  }

  void _revealResults() {
    if (!splitPanels) {
      selectedPanel = 1;
      sqlFocus.unfocus();
    }
  }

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

  Future<void> execute({
    bool next = false,
    bool previous = false,
    bool explain = false,
  }) async {
    final paging = next || previous;
    final connection = widget.workspace.selected;
    if (connection == null || running || (!paging && sql.text.trim().isEmpty)) {
      return;
    }
    if (paging && executedRequest == null) return;
    final write = (paging || explain)
        ? false
        : writeMode && connection['readOnly'] != true;
    PreparedSql? prepared;
    String? resolvedSql;
    if (!paging) {
      resolvedSql = _selectedOrCurrentSql(connection['dbType'] as String);
      if (resolvedSql == null || resolvedSql.isEmpty) return;
      try {
        prepared = prepareSql(resolvedSql, parameters.text);
      } on FormatException catch (failure) {
        showMessage(context, failure.message);
        return;
      }
    }
    final request = paging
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
    final targetOffset = next
        ? offset + 50
        : previous
        ? (offset - 50).clamp(0, offset)
        : 0;
    executionId = DateTime.now().microsecondsSinceEpoch.toString();
    request.addAll({'executionId': executionId, 'offset': targetOffset});
    setState(() {
      running = true;
      error = null;
      if (!paging) {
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
          _revealResults();
        });
      }
    } catch (exception) {
      failure = exception.toString();
      if (mounted &&
          generation == requestGeneration &&
          widget.workspace.selectedId == request['connectionId']) {
        setState(() {
          error = failure;
          _revealResults();
        });
      }
    } finally {
      if (!paging && !explain) {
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
        setState(() {
          scriptResult = data;
          _revealResults();
        });
      }
    } catch (exception) {
      failure = exception.toString();
      if (mounted &&
          generation == requestGeneration &&
          widget.workspace.selectedId == request['connectionId']) {
        setState(() {
          error = failure;
          _revealResults();
        });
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
    focusEditor();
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
        selectedPanel = 0;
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
      selectedPanel = 0;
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final size =
            widget.workspaceSize ?? workspaceSizeFor(constraints.maxWidth);
        splitPanels =
            size == WorkspaceSize.expanded && constraints.maxHeight >= 400;
        final showContext = constraints.maxHeight >= 330;
        final editing =
            sqlFocus.hasFocus && (splitPanels || selectedPanel == 0);
        // Escribiendo con poco alto (teléfono horizontal con teclado), la
        // barra de herramientas y las pestañas ceden su sitio al editor;
        // «Ejecutar» pasa a la barra de sugerencias.
        final typingTight = editing && constraints.maxHeight < 200;
        final editor = _editor(showContext: showContext);
        final results = _results();
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(
              LogicalKeyboardKey.enter,
              control: true,
            ): () =>
                execute(),
            const SingleActivator(
              LogicalKeyboardKey.keyL,
              control: true,
              shift: true,
            ): formatCurrentSql,
          },
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!typingTight) _toolbar(connection),
                if (!splitPanels && !typingTight) _panelTabs(),
                Expanded(
                  child: splitPanels
                      ? Column(
                          children: [
                            Expanded(flex: 5, child: editor),
                            Divider(
                              height: 1,
                              color: Theme.of(context).colorScheme.outline,
                            ),
                            Expanded(flex: 5, child: results),
                          ],
                        )
                      : IndexedStack(
                          index: selectedPanel,
                          children: [
                            editor,
                            results,
                            // La exploración comparte su estado mientras cambia
                            // la pestaña y solo carga metadatos al abrirla.
                            if (structureVisited)
                              BrowsePage(workspace: workspace)
                            else
                              const SizedBox.shrink(),
                          ],
                        ),
                ),
                if (editing)
                  SafeArea(
                    top: false,
                    child: CompletionBar(
                      result: running ? null : completion,
                      enabled: suggestionsEnabled,
                      onSelect: _applyCompletion,
                      onToggle: (value) => setState(() {
                        suggestionsEnabled = value;
                        if (!value) completion = null;
                      }),
                      trailing: !typingTight
                          ? null
                          : running
                          ? DbmsButton(
                              onPressed: cancel,
                              icon: const Icon(Icons.stop_outlined, size: 18),
                              child: const Text('Cancelar'),
                            )
                          : Tooltip(
                              message: 'Ejecutar · Ctrl+Enter',
                              child: DbmsButton(
                                primary: true,
                                onPressed: execute,
                                icon: const Icon(
                                  Icons.play_arrow_outlined,
                                  size: 18,
                                ),
                                child: const Text('Ejecutar'),
                              ),
                            ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _toolbar(Json connection) => Container(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Tooltip(
            message: 'Ejecutar · Ctrl+Enter',
            child: DbmsButton(
              primary: true,
              onPressed: running ? null : execute,
              icon: const Icon(Icons.play_arrow_outlined, size: 18),
              child: const Text('Ejecutar'),
            ),
          ),
          const SizedBox(width: 6),
          if (running)
            DbmsButton(
              onPressed: cancel,
              icon: const Icon(Icons.stop_outlined, size: 18),
              child: const Text('Cancelar'),
            ),
          const SizedBox(width: 6),
          _toolIcon(
            'Formatear',
            Icons.auto_fix_high_outlined,
            running ? null : formatCurrentSql,
          ),
          _toolIcon('Historial', Icons.history_outlined, () => library(true)),
          _toolIcon(
            'Opciones de consulta',
            Icons.tune_outlined,
            () => _showOptions(connection),
          ),
          PopupMenuButton<String>(
            tooltip: 'Más acciones',
            enabled: !running,
            onSelected: _handleMenuAction,
            icon: const Icon(Icons.more_horiz, size: 20),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'open', child: Text('Abrir .sql')),
              PopupMenuItem(value: 'save', child: Text('Guardar .sql')),
              PopupMenuItem(value: 'share', child: Text('Compartir .sql')),
              PopupMenuItem(
                value: 'snippet',
                child: Text('Guardar en biblioteca'),
              ),
              PopupMenuItem(value: 'library', child: Text('Biblioteca')),
            ],
          ),
          const SizedBox(width: 6),
          DbmsButton(
            onPressed: running ? null : runScript,
            icon: const Icon(Icons.playlist_play, size: 18),
            child: const Text('Ejecutar script'),
          ),
          const SizedBox(width: 8),
          Icon(
            writeMode ? Icons.edit_outlined : Icons.lock_outline,
            size: 14,
            color: writeMode
                ? DbmsColors.warning
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            writeMode ? 'Escritura con confirmación' : 'Solo lectura',
            style: TextStyle(
              fontSize: 12,
              color: writeMode
                  ? DbmsColors.warning
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    ),
  );

  Widget _toolIcon(String label, IconData icon, VoidCallback? action) =>
      Tooltip(
        message: label,
        child: DbmsButton(
          onPressed: action,
          child: Icon(icon, size: 18, semanticLabel: label),
        ),
      );

  Widget _panelTabs() => Container(
    height: 48,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: Row(
      children: [
        for (final (index, title, icon) in const [
          (0, 'Consulta', Icons.code_outlined),
          (1, 'Resultados', Icons.table_chart_outlined),
          (2, 'Estructura', Icons.account_tree_outlined),
        ])
          Expanded(
            child: Semantics(
              selected: selectedPanel == index,
              child: InkWell(
                onTap: () {
                  if (index != 0) sqlFocus.unfocus();
                  setState(() {
                    selectedPanel = index;
                    if (index == 2) structureVisited = true;
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 48,
                  decoration: BoxDecoration(
                    color: selectedPanel == index
                        ? Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: .09)
                        : null,
                    border: Border(
                      bottom: BorderSide(
                        color: selectedPanel == index
                            ? Theme.of(context).colorScheme.primary
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: 16,
                        color: selectedPanel == index
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: selectedPanel == index
                                ? Theme.of(context).colorScheme.onSurface
                                : Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _editor({required bool showContext}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (showContext)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              Expanded(child: _contextField(database, 'Base de datos')),
              const SizedBox(width: 8),
              Expanded(child: _contextField(schema, 'Esquema (opcional)')),
            ],
          ),
        ),
      Expanded(
        child: TextField(
          key: sqlFieldKey,
          controller: sql,
          focusNode: sqlFocus,
          expands: true,
          minLines: null,
          maxLines: null,
          enabled: !running,
          autocorrect: false,
          enableSuggestions: false,
          textAlignVertical: TextAlignVertical.top,
          keyboardType: TextInputType.multiline,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 14,
            height: 1.6,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          decoration: InputDecoration(
            labelText: 'Consulta SQL',
            floatingLabelBehavior: FloatingLabelBehavior.always,
            hintText: 'SELECT * FROM mi_tabla LIMIT 50;',
            hintStyle: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            contentPadding: EdgeInsets.all(16),
            filled: true,
            fillColor: Theme.of(context).scaffoldBackgroundColor,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
          ),
        ),
      ),
    ],
  );

  Widget _contextField(TextEditingController controller, String label) =>
      TextField(
        controller: controller,
        enabled: !running,
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 12,
          ),
        ),
      );

  Future<void> _showOptions(Json connection) async {
    sqlFocus.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) {
          void update(VoidCallback change) {
            setState(change);
            updateSheet(() {});
          }

          final canWrite = connection['readOnly'] != true;
          return SmokedGlass(
            child: SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .8,
                  ),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(20),
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Opciones de consulta',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Cerrar opciones',
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _contextField(database, 'Base de datos'),
                      const SizedBox(height: 12),
                      _contextField(schema, 'Esquema (opcional)'),
                      const SizedBox(height: 12),
                      ExpansionTile(
                        title: const Text('Parámetros JSON'),
                        subtitle: const Text(
                          'Usa :nombre, \${nombre} o {{nombre}}. Se aplican a una sentencia.',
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
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 13,
                            ),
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
                          subtitle: const Text(
                            'Cada ejecución requiere confirmación.',
                          ),
                          value: writeMode,
                          onChanged: running
                              ? null
                              : (value) => update(() {
                                  writeMode = value;
                                  if (!value) transactionMode = false;
                                }),
                        )
                      else
                        const ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.lock_outline, size: 18),
                          title: Text('Conexión protegida: solo lectura'),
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
                                : (value) =>
                                      update(() => stopOnError = value ?? true),
                          ),
                          if (writeMode && canWrite)
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Ejecutar en una transacción'),
                              subtitle: const Text(
                                'MySQL/MariaDB confirma el DDL implícitamente; esos cambios no se revierten.',
                              ),
                              value: transactionMode,
                              onChanged: running
                                  ? null
                                  : (value) =>
                                        update(() => transactionMode = value),
                            ),
                        ],
                      ),
                      if ([
                        'postgres',
                        'mysql',
                      ].contains(connection['dbType'])) ...[
                        const SizedBox(height: 12),
                        DbmsButton(
                          onPressed: running
                              ? null
                              : () {
                                  Navigator.pop(context);
                                  execute(explain: true);
                                },
                          icon: const Icon(
                            Icons.account_tree_outlined,
                            size: 18,
                          ),
                          child: const Text('Plan de ejecución'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _results() => ColoredBox(
    color: Theme.of(context).colorScheme.surface,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.table_chart_outlined,
                size: 16,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              const Text(
                'Resultados',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  running
                      ? 'Ejecutando…'
                      : result != null
                      ? '${(result!['rows'] as List? ?? []).length} filas · ${result!['execution_time_ms'] ?? 0} ms'
                      : '',
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (running) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: error == null && result == null && scriptResult == null
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                      'Ejecuta una consulta para ver sus resultados.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView(
                  key: const PageStorageKey('query-results'),
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    if (error != null)
                      Container(
                        padding: const EdgeInsets.all(16),
                        color: Theme.of(
                          context,
                        ).colorScheme.error.withValues(alpha: .08),
                        child: SelectableText(
                          error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    if (result != null) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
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
                                    Icon(Icons.ios_share_outlined, size: 18),
                                    SizedBox(width: 8),
                                    Text('Exportar página'),
                                  ],
                                ),
                              ),
                            ),
                            if (canExportFullResult)
                              DbmsButton(
                                onPressed: exportFullResult,
                                icon: const Icon(
                                  Icons.save_alt_outlined,
                                  size: 18,
                                ),
                                child: const Text('Exportar todo el resultado'),
                              ),
                          ],
                        ),
                      ),
                      QueryTable(result: result!),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Text(
                          resultSummary(result!, offset),
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (result!['limit_reached'] == true)
                        const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Text(
                            'Hay más filas de las que se pueden recorrer por páginas. '
                            'Usa «Exportar todo el resultado» para obtenerlas todas.',
                          ),
                        ),
                      if (!writeMode &&
                          (offset > 0 || result!['has_more'] == true))
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 8,
                            children: [
                              if (offset > 0)
                                DbmsButton(
                                  onPressed: running
                                      ? null
                                      : () => execute(previous: true),
                                  child: const Text('Página anterior'),
                                ),
                              if (result!['has_more'] == true)
                                DbmsButton(
                                  onPressed: running
                                      ? null
                                      : () => execute(next: true),
                                  child: const Text('Siguiente página'),
                                ),
                            ],
                          ),
                        ),
                    ],
                    if (scriptResult != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: ScriptResults(
                          result: scriptResult!,
                          statements: scriptStatements ?? const [],
                          onLocateError: _locateStatement,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    ),
  );
}

/// Resultados opacos y densos; el detalle conserva valores completos sin
/// intentar editar una consulta arbitraria que puede no tener clave primaria.
class QueryTable extends StatefulWidget {
  const QueryTable({super.key, required this.result});
  final Json result;
  @override
  State<QueryTable> createState() => _QueryTableState();
}

class _QueryTableState extends State<QueryTable> {
  int? selectedRow;

  @override
  void didUpdateWidget(QueryTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.result, widget.result)) selectedRow = null;
  }

  Future<void> _showRow(
    int index,
    List<String> columns,
    List<dynamic> values,
  ) async {
    setState(() => selectedRow = index);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 600),
      builder: (context) => SmokedGlass(
        child: SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * .8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Fila ${index + 1}',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cerrar detalle',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close, size: 20),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(20),
                    itemCount: columns.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 28,
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    itemBuilder: (context, i) {
                      final value = i < values.length ? values[i] : null;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            columns[i],
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            value == null ? 'NULL' : '$value',
                            style: TextStyle(
                              fontSize: 14,
                              fontFamily: 'monospace',
                              color: value == null
                                  ? Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant
                                  : Theme.of(context).colorScheme.onSurface,
                              fontStyle: value == null
                                  ? FontStyle.italic
                                  : FontStyle.normal,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: DbmsButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cerrar'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final columns = List<String>.from(widget.result['columns'] ?? []);
    final rows = widget.result['rows'] as List? ?? [];
    if (columns.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('La operación no devolvió columnas.'),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: constraints.maxWidth.isFinite ? constraints.maxWidth : 0,
          ),
          child: DataTable(
            showCheckboxColumn: false,
            headingRowHeight: 40,
            dataRowMinHeight: 40,
            dataRowMaxHeight: 40,
            horizontalMargin: 12,
            columnSpacing: 24,
            dividerThickness: .5,
            border: TableBorder(
              verticalInside: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
                width: .5,
              ),
              horizontalInside: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
                width: .5,
              ),
            ),
            headingRowColor: WidgetStatePropertyAll(
              Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            headingTextStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            dataTextStyle: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurface,
            ),
            columns: columns
                .map((column) => DataColumn(label: Text(column)))
                .toList(),
            rows: [
              for (var rowIndex = 0; rowIndex < rows.length; rowIndex++)
                DataRow(
                  selected: selectedRow == rowIndex,
                  color: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: .12);
                    }
                    if (states.contains(WidgetState.hovered)) {
                      return Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest;
                    }
                    return Theme.of(context).colorScheme.surface;
                  }),
                  onSelectChanged: (_) =>
                      _showRow(rowIndex, columns, rows[rowIndex] as List),
                  cells: List.generate(columns.length, (index) {
                    final values = rows[rowIndex] as List;
                    final value = index < values.length ? values[index] : null;
                    return DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 72,
                          maxWidth: 300,
                        ),
                        child: Text(
                          value == null ? 'NULL' : '$value',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: value == null
                                ? Theme.of(context).colorScheme.onSurfaceVariant
                                : Theme.of(context).colorScheme.onSurface,
                            fontStyle: value == null
                                ? FontStyle.italic
                                : FontStyle.normal,
                          ),
                        ),
                      ),
                    );
                  }),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
