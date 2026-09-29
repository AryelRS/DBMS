import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/ui.dart';

enum WorkspaceCommand {
  query,
  execute,
  explorer,
  connections,
  history,
  settings,
}

const _commands = [
  (WorkspaceCommand.query, Icons.terminal_outlined, 'Abrir editor SQL'),
  (WorkspaceCommand.execute, Icons.play_arrow_outlined, 'Ejecutar consulta'),
  (
    WorkspaceCommand.explorer,
    Icons.account_tree_outlined,
    'Explorar bases y tablas',
  ),
  (WorkspaceCommand.connections, Icons.dns_outlined, 'Cambiar conexión'),
  (WorkspaceCommand.history, Icons.history_outlined, 'Historial de consultas'),
  (WorkspaceCommand.settings, Icons.tune_outlined, 'Ajustes'),
];

Future<WorkspaceCommand?> showCommandPalette(BuildContext context) =>
    showDialog<WorkspaceCommand>(
      context: context,
      builder: (_) => const _CommandPalette(),
    );

class _CommandPalette extends StatefulWidget {
  const _CommandPalette();
  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  String search = '';
  int selected = 0;
  final scroll = ScrollController();
  final searchFocus = FocusNode();
  @override
  void dispose() {
    scroll.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _commands
        .where((item) => item.$3.toLowerCase().contains(search.toLowerCase()))
        .toList();
    void move(int delta) {
      if (entries.isEmpty) return;
      setState(() => selected = (selected + delta) % entries.length);
      if (scroll.hasClients) {
        scroll.animateTo(
          (selected * 48.0).clamp(0, scroll.position.maxScrollExtent),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        );
      }
    }

    void activate() {
      if (entries.isNotEmpty) Navigator.pop(context, entries[selected].$1);
    }

    searchFocus.onKeyEvent = (_, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        move(1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        move(-1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter) {
        activate();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        Navigator.pop(context);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      child: SmokedGlass(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: 520,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .7,
            ),
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    move(1),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    move(-1),
                const SingleActivator(LogicalKeyboardKey.enter): () {
                  if (entries.isNotEmpty) {
                    Navigator.pop(context, entries[selected].$1);
                  }
                },
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    Navigator.pop(context),
              },
              child: ListView(
                controller: scroll,
                shrinkWrap: true,
                children: [
                  TextField(
                    autofocus: true,
                    focusNode: searchFocus,
                    onSubmitted: (_) => activate(),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Buscar comandos…',
                      labelText: 'Paleta de comandos',
                    ),
                    onChanged: (value) => setState(() {
                      search = value;
                      selected = 0;
                    }),
                  ),
                  const SizedBox(height: 8),
                  if (entries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No hay comandos que coincidan.'),
                    ),
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: entries.length,
                    itemBuilder: (context, index) => Semantics(
                      selected: selected == index,
                      child: DbmsButton(
                        selected: selected == index,
                        onPressed: () =>
                            Navigator.pop(context, entries[index].$1),
                        icon: Icon(entries[index].$2, size: 18),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(entries[index].$3),
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 16),
                  Text(
                    '↑ ↓ Seleccionar · Intro Abrir · Esc Cerrar',
                    style: Theme.of(context).textTheme.bodySmall,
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
