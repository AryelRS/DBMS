import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../core/database_gateway.dart';
import 'sql_completion.dart';

/// Metadatos de tablas y columnas para el autocompletado SQL, cacheados por
/// conexión/base/esquema.
///
/// La primera carga de tablas pide hasta 500 filas; si el esquema tiene más
/// (la respuesta llega llena), [searchTables] repite la consulta nativa con
/// el prefijo escrito, con antirrebote. Las columnas se cargan bajo demanda
/// por tabla mediante [ensureColumns]. Las respuestas tardías se descartan
/// con un contador de generación que se incrementa al cambiar de conexión,
/// base o esquema; los errores de metadatos no se propagan: sin ellos, el
/// autocompletado solo ofrece palabras clave.
class SqlMetadataCache extends ChangeNotifier {
  SqlMetadataCache(this.gateway);
  final DatabaseGateway gateway;

  static const _tablesLimit = 500;

  String? _connectionId;
  String _database = '';
  String _schema = '';
  int _generation = 0;

  List<SqlTableInfo> tables = const [];
  bool _tablesTruncated = false;
  final Map<String, List<SqlColumnInfo>> _columnsByTable = {};
  final Set<String> _pendingColumns = {};
  Timer? _debounce;

  /// Contexto actual, para que quien llama sepa si ya está sincronizado.
  String? get connectionId => _connectionId;
  String get database => _database;
  String get schema => _schema;

  /// Actualiza el contexto (conexión, base, esquema). Si cambió respecto al
  /// anterior, descarta la caché y lanza la primera carga de tablas; si es
  /// igual, no hace nada (llamar en cada tecla es barato).
  void configure({
    required String? connectionId,
    required String database,
    required String schema,
  }) {
    if (connectionId == _connectionId &&
        database == _database &&
        schema == _schema) {
      return;
    }
    _connectionId = connectionId;
    _database = database;
    _schema = schema;
    _generation++;
    tables = const [];
    _tablesTruncated = false;
    _columnsByTable.clear();
    _pendingColumns.clear();
    _debounce?.cancel();
    if (connectionId != null) unawaited(_loadTables(''));
  }

  Future<void> _loadTables(String filter) async {
    final connectionId = _connectionId;
    if (connectionId == null) return;
    final generation = _generation;
    try {
      final result = jsonList(
        await gateway.call('metadata', {
          'connectionId': connectionId,
          'database': _database,
          'schema': _schema,
          'kind': 'tables',
          'table': '',
          'filter': filter,
          'limit': _tablesLimit,
          'offset': 0,
        }),
      );
      if (generation != _generation) return;
      tables = result.map(SqlTableInfo.fromJson).toList();
      _tablesTruncated = result.length >= _tablesLimit;
      notifyListeners();
    } catch (_) {
      // Los errores de metadatos no deben interrumpir el autocompletado:
      // solo quedan las palabras clave como sugerencia.
    }
  }

  /// Se llama al teclear en posición de relación. Si la carga inicial no se
  /// truncó, la lista ya cargada es suficiente y no hace falta red. Si se
  /// truncó, repite la consulta nativa con el prefijo escrito, con
  /// antirrebote de ~200 ms para no disparar una petición por tecla.
  void searchTables(String prefix) {
    if (!_tablesTruncated || _connectionId == null) return;
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 200),
      () => _loadTables(prefix),
    );
  }

  /// Pide las columnas de `table` si todavía no están cacheadas ni en
  /// vuelo. Silencioso ante error: la tabla sencillamente queda sin columnas
  /// sugeridas.
  Future<void> ensureColumns(String table) async {
    final connectionId = _connectionId;
    if (connectionId == null || table.isEmpty) return;
    final key = table.toLowerCase();
    if (_columnsByTable.containsKey(key) || _pendingColumns.contains(key)) {
      return;
    }
    _pendingColumns.add(key);
    final generation = _generation;
    try {
      final result = jsonList(
        await gateway.call('metadata', {
          'connectionId': connectionId,
          'database': _database,
          'schema': _schema,
          'kind': 'columns',
          'table': table,
          'filter': '',
          'limit': 500,
          'offset': 0,
        }),
      );
      if (generation != _generation) return;
      _columnsByTable[key] = result.map(SqlColumnInfo.fromJson).toList();
      notifyListeners();
    } catch (_) {
      // Igual que con las tablas: sin columnas, no se interrumpe la escritura.
    } finally {
      _pendingColumns.remove(key);
    }
  }

  /// Columnas cacheadas de `table` (vacío si aún no se cargaron).
  Map<String, List<SqlColumnInfo>> get columnsByTable =>
      Map.unmodifiable(_columnsByTable);

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}
