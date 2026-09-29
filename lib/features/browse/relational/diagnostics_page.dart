import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/database_gateway.dart';
import '../../../core/workspace.dart';
import '../../../core/widgets.dart';

bool isActiveDatabaseSession(Json session) {
  final state = '${session['state'] ?? ''}'.toLowerCase();
  final command = '${session['command'] ?? ''}'.toLowerCase();
  return (session['transactionDurationMs'] as num? ?? 0) > 0 ||
      ('${session['query'] ?? ''}'.trim().isNotEmpty &&
          !state.startsWith('idle') &&
          state != 'sleeping' &&
          state != 'dormant' &&
          command != 'sleep');
}

class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
  });
  final Workspace workspace;
  final Json connection;
  final String database;
  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage>
    with WidgetsBindingObserver {
  List<Json> sessions = [], locks = [];
  String? sessionsError, locksError;
  bool busy = false, actionBusy = false, autoRefresh = false, foreground = true;
  String tab = 'active';
  DateTime? refreshed;
  Timer? timer;
  Json get arguments => {
    'connectionId': widget.connection['id'],
    'database': widget.database,
  };
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
    timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (autoRefresh &&
          foreground &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        refresh();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> refresh() async {
    if (busy || actionBusy) return;
    setState(() => busy = true);
    Future<void> load(String action) async {
      try {
        final result = jsonList(
          await widget.workspace.gateway.call('diagnostics', {
            ...arguments,
            'action': action,
          }),
        );
        if (!mounted) return;
        setState(() {
          if (action == 'sessions') {
            sessions = result;
            sessionsError = null;
          } else {
            locks = result;
            locksError = null;
          }
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          // No ofrecer acciones basadas en una lectura antigua fallida.
          if (action == 'sessions') {
            sessions = [];
            sessionsError = error.toString();
          } else {
            locks = [];
            locksError = error.toString();
          }
        });
      }
    }

    await Future.wait([load('sessions'), load('locks')]);
    if (mounted) {
      setState(() {
        busy = false;
        refreshed = DateTime.now();
      });
    }
  }

  Future<void> interrupt(Json session, String action) async {
    if (busy || actionBusy || widget.connection['readOnly'] == true) return;
    setState(() => actionBusy = true);
    final accepted = await confirmAction(
      context,
      title: action == 'cancel'
          ? 'Cancelar consulta de la sesión'
          : 'Terminar sesión',
      message:
          'Sesión ${session['sessionId']} · ${session['user']} · ${session['database']}. '
          'La operación puede interrumpir trabajo ajeno y revertir transacciones.\n\n${session['query'] ?? ''}',
      connectionName: widget.connection['isProduction'] == true
          ? '${widget.connection['name']}'
          : null,
    );
    if (!mounted) return;
    if (!accepted) {
      setState(() => actionBusy = false);
      return;
    }
    try {
      final result = jsonMap(
        await widget.workspace.gateway.call('diagnostics', {
          ...arguments,
          'action': action,
          'sessionId': '${session['sessionId']}',
          'confirmedAction': true,
          'productionConfirmation': widget.connection['isProduction'] == true
              ? widget.connection['name']
              : '',
        }),
      );
      if (!mounted) return;
      showMessage(context, '${result['message'] ?? 'Operación solicitada.'}');
      setState(() => actionBusy = false);
      await refresh();
    } catch (failure) {
      if (mounted) {
        showMessage(context, failure.toString());
        setState(() => actionBusy = false);
      }
    }
  }

  String duration(dynamic value) {
    final ms = value is num ? value.toInt() : 0;
    if (ms <= 0) return '—';
    if (ms < 1000) return '$ms ms';
    if (ms < 60000) return '${ms ~/ 1000} s';
    return '${ms ~/ 60000} min ${(ms ~/ 1000) % 60} s';
  }

  Widget sessionCard(Json session) {
    final enabled =
        !busy && !actionBusy && widget.connection['readOnly'] != true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${session['user']} · Sesión ${session['sessionId']}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('${session['database']} · ${session['client']}'),
            Text('Estado: ${session['state']} · ${session['command']}'),
            Text(
              'Consulta: ${duration(session['durationMs'])} · Transacción: ${duration(session['transactionDurationMs'])}',
            ),
            if ('${session['transactionStartedAt'] ?? ''}'.isNotEmpty)
              Text('Inicio de transacción: ${session['transactionStartedAt']}'),
            if ('${session['waitType'] ?? ''}'.isNotEmpty)
              Text('Espera: ${session['waitType']} · ${session['waitEvent']}'),
            const SizedBox(height: 8),
            SelectableText(
              '${session['query'] ?? ''}',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.connection['dbType'] != 'sqlserver')
                  OutlinedButton(
                    onPressed:
                        enabled && '${session['query'] ?? ''}'.trim().isNotEmpty
                        ? () => interrupt(session, 'cancel')
                        : null,
                    child: const Text('Cancelar consulta'),
                  ),
                OutlinedButton(
                  onPressed: enabled
                      ? () => interrupt(session, 'terminate')
                      : null,
                  child: const Text('Terminar sesión'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget lockCard(Json lock) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sesión ${lock['waitingSessionId']} espera a ${lock['blockingSessionId']}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text('${lock['database']} · ${lock['objectName']}'),
          Text('${lock['waitType']} · ${duration(lock['durationMs'])}'),
          const Text('Consulta en espera:'),
          SelectableText('${lock['waitingQuery'] ?? ''}'),
          const Text('Consulta bloqueadora:'),
          SelectableText('${lock['blockingQuery'] ?? ''}'),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final active = sessions.where(isActiveDatabaseSession).toList();
    final transactions = sessions
        .where((session) => (session['transactionDurationMs'] as num? ?? 0) > 0)
        .toList();
    final visible = tab == 'active'
        ? active
        : tab == 'transactions'
        ? transactions
        : sessions;
    final error = tab == 'locks' ? locksError : sessionsError;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sesiones y bloqueos'),
        actions: [
          IconButton(
            tooltip: 'Actualizar diagnósticos',
            onPressed: busy || actionBusy ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('${widget.connection['name']} · ${widget.database}'),
          const SizedBox(height: 8),
          Text(
            '${sessions.length} sesiones · ${active.length} activas · ${transactions.length} transacciones · ${locks.length} bloqueos',
          ),
          const Text(
            'Los permisos del servidor pueden limitar los datos visibles. Se muestran hasta 200 registros por categoría.',
          ),
          if (widget.connection['dbType'] == 'mysql')
            const Text(
              'En MySQL y MariaDB, sin el privilegio PROCESS solo se ven las sesiones de tu usuario.',
            ),
          if (widget.connection['readOnly'] == true)
            const Text(
              'Conexión de solo lectura: acciones de sesión deshabilitadas.',
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Actualizar cada 15 segundos'),
            value: autoRefresh,
            onChanged: (value) => setState(() => autoRefresh = value),
          ),
          if (refreshed != null)
            Text(
              'Último intento: ${TimeOfDay.fromDateTime(refreshed!).format(context)}',
            ),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in {
                'active': 'Activas',
                'sessions': 'Todas',
                'transactions': 'Transacciones',
                'locks': 'Bloqueos',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: tab == entry.key,
                  onSelected: (_) => setState(() => tab = entry.key),
                ),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SelectableText(error),
              ),
            ),
          if (tab == 'locks')
            ...locks.map(lockCard)
          else
            ...visible.map(sessionCard),
          if (!busy &&
              error == null &&
              (tab == 'locks' ? locks.isEmpty : visible.isEmpty))
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Sin registros para esta categoría.'),
            ),
        ],
      ),
    );
  }
}
