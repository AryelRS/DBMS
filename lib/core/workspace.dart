import 'package:flutter/foundation.dart';
import 'database_gateway.dart';

/// Preferencias y SQL se guardan en el almacén cifrado del dispositivo.
class Workspace extends ChangeNotifier {
  Workspace(this.gateway);
  final DatabaseGateway gateway;
  List<Json> connections = [];
  List<Json> history = [];
  List<Json> snippets = [];
  Set<String> favorites = {};
  String? selectedId;

  /// SQL enviado desde el explorador a la consola. La consola lo consume con
  /// [takeQueryDraft]; nunca contiene credenciales.
  Json? queryDraft;
  bool loading = true;
  String? error;
  Json? get selected {
    for (final connection in connections) {
      if (connection['id'] == selectedId) return connection;
    }
    return null;
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      connections = jsonList(await gateway.call('listConnections'));
      final data = jsonMap(await gateway.call('loadWorkspace'));
      favorites = Set<String>.from(data['favorites'] ?? []);
      history = jsonList(data['history'] ?? []);
      snippets = jsonList(data['snippets'] ?? []);
      if (selected == null) {
        selectedId = connections.isEmpty
            ? null
            : connections.first['id'] as String;
      }
    } catch (failure) {
      error = failure.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void select(String? id) {
    selectedId = id;
    notifyListeners();
  }

  /// Abre [sql] en la consola para `connectionId`, `database` y `schema`.
  void openInConsole({
    required String connectionId,
    required String sql,
    String database = '',
    String schema = '',
  }) {
    selectedId = connectionId;
    queryDraft = {
      'connectionId': connectionId,
      'database': database,
      'schema': schema,
      'sql': sql,
      'nonce': DateTime.now().microsecondsSinceEpoch,
    };
    notifyListeners();
  }

  Json? takeQueryDraft() {
    final draft = queryDraft;
    queryDraft = null;
    return draft;
  }

  Future<void> persist() => gateway
      .call('saveWorkspace', {
        'workspace': {
          'favorites': favorites.toList(),
          'history': history,
          'snippets': snippets,
        },
      })
      .then((_) => notifyListeners());

  Future<void> favorite(String id) async {
    if (!favorites.remove(id)) favorites.add(id);
    await persist();
  }

  Future<void> record(Json entry) async {
    history.insert(0, {
      ...entry,
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'executedAt': DateTime.now().toIso8601String(),
    });
    history = history.take(200).toList();
    await persist();
  }
}
