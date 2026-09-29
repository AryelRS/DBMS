import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;
import 'core/adaptive.dart';
import 'core/shadcn_localizations_es.dart';
import 'core/app_theme.dart';
import 'core/database_gateway.dart';
import 'core/workspace.dart';
import 'core/workspace_navigation.dart';
import 'features/connections/connections_page.dart';
import 'features/query/query_page.dart';
import 'features/browse/browse_page.dart';
import 'features/settings/settings_page.dart';
import 'features/workspace/workspace_shell.dart';
import 'features/workspace/command_palette.dart';
import 'notifications/notifications_service.dart';

class DbmsApp extends StatefulWidget {
  const DbmsApp({super.key, this.gateway, this.notifications});
  final DatabaseGateway? gateway;
  final NotificationsService? notifications;
  @override
  State<DbmsApp> createState() => _DbmsAppState();
}

class _DbmsAppState extends State<DbmsApp> {
  late final workspace = Workspace(widget.gateway ?? NativeDatabaseGateway());
  final contentKey = const ValueKey('workspace-content');
  final workbenchKey = GlobalKey<NavigatorState>();
  final routeObserver = _WorkspaceRoutes();
  final routeGuards = <Route<dynamic>, Future<bool> Function()>{};
  final queryKey = GlobalKey<QueryPageState>();
  int destination = 0;
  ThemeMode themeMode = ThemeMode.dark;

  @override
  void initState() {
    super.initState();
    workspace.addListener(_showQueryDraft);
    workspace.load();
  }

  void _showQueryDraft() {
    if (workspace.queryDraft != null) navigate(2);
  }

  Future<bool> navigate(int value) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final navigator = workbenchKey.currentState;
    while (navigator != null && navigator.canPop()) {
      final previous = routeObserver.current;
      final guard = routeGuards[previous];
      if (guard != null) {
        if (!await guard() || !mounted) return false;
        navigator.pop();
      } else {
        await navigator.maybePop();
      }
      // Una página con cambios pendientes puede cancelar la salida.
      if (!mounted || identical(previous, routeObserver.current)) return false;
    }
    if (!mounted) return false;
    setState(() => destination = value);
    return true;
  }

  @override
  void dispose() {
    workspace.removeListener(_showQueryDraft);
    workspace.dispose();
    super.dispose();
  }

  Future<void> commandPalette(BuildContext context) async {
    final command = await showCommandPalette(context);
    if (!mounted || command == null) return;
    switch (command) {
      case WorkspaceCommand.connections:
        if (context.mounted) {
          await showConnectionSelector(
            context,
            workspace,
            beforeChange: () => navigate(destination),
          );
        }
      case WorkspaceCommand.explorer:
        navigate(1);
      case WorkspaceCommand.settings:
        navigate(3);
      case WorkspaceCommand.query:
        if (!await navigate(2)) return;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => queryKey.currentState?.focusEditor(),
        );
      case WorkspaceCommand.execute:
        if (!await navigate(2)) return;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => queryKey.currentState?.execute(),
        );
      case WorkspaceCommand.history:
        if (!await navigate(2)) return;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => queryKey.currentState?.library(true),
        );
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DBMS',
    // Punto único para el diálogo de huella SSH sin repetirlo por pantalla
    // (S6): NativeDatabaseGateway lo usa para mostrarlo desde fuera del árbol.
    navigatorKey: NativeDatabaseGateway.navigatorKey,
    debugShowCheckedModeBanner: false,
    theme: DbmsTheme.material(Brightness.light),
    darkTheme: DbmsTheme.material(Brightness.dark),
    themeMode: themeMode,
    locale: const Locale('es'),
    supportedLocales: const [Locale('es')],
    localizationsDelegates: [
      ...GlobalMaterialLocalizations.delegates,
      DbmsLocalizations.delegate,
    ],
    builder: (context, child) => shad.ShadcnLayer(
      theme: DbmsTheme.shadcn(Theme.of(context).brightness),
      menuHandler: const shad.PopoverOverlayHandler(),
      popoverHandler: const shad.PopoverOverlayHandler(),
      child: shad.DrawerOverlay(child: child!),
    ),
    home: ListenableBuilder(
      listenable: workspace,
      builder: (context, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
              commandPalette(context),
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
              commandPalette(context),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = workspaceSizeFor(constraints.maxWidth);
            // La clave conserva SQL, controles y respuestas al reubicar el
            // mismo contenido entre los tres shells.
            final content = IndexedStack(
              index: destination,
              children: [
                ConnectionsPage(
                  workspace: workspace,
                  onOpen: () => navigate(1),
                ),
                BrowsePage(workspace: workspace),
                QueryPage(
                  key: queryKey,
                  workspace: workspace,
                  workspaceSize: size,
                ),
                SettingsPage(
                  workspace: workspace,
                  notifications: widget.notifications ?? NotificationsService(),
                  themeMode: themeMode,
                  onTheme: (value) => setState(() => themeMode = value),
                ),
              ],
            );
            return WorkspaceShell(
              workspace: workspace,
              navigatorKey: workbenchKey,
              beforeConnectionChange: () => navigate(destination),
              size: size,
              selected: destination,
              onNavigate: navigate,
              onCommands: () => commandPalette(context),
              child: NavigatorPopHandler<Object?>(
                onPopWithResult: (_) => workbenchKey.currentState?.maybePop(),
                child: WorkspaceNavigation(
                  guards: routeGuards,
                  child: Navigator(
                    key: workbenchKey,
                    observers: [routeObserver],
                    pages: [
                      MaterialPage<void>(key: contentKey, child: content),
                    ],
                    onDidRemovePage: (_) {},
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// Permite respetar PopScope y sus confirmaciones antes de cambiar de destino.
class _WorkspaceRoutes extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  Route<dynamic>? get current => routes.isEmpty ? null : routes.last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      routes.add(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      routes.remove(route);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      routes.remove(route);
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = routes.indexOf(oldRoute!);
    if (index >= 0 && newRoute != null) routes[index] = newRoute;
  }
}
