import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/database_gateway.dart';
import 'core/workspace.dart';
import 'features/connections/connections_page.dart';
import 'features/query/query_page.dart';
import 'features/browse/browse_page.dart';
import 'features/settings/settings_page.dart';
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
  int destination = 0;
  ThemeMode themeMode = ThemeMode.system;
  @override
  void initState() {
    super.initState();
    workspace.addListener(_showQueryDraft);
    workspace.load();
  }

  /// Un borrador del explorador lleva a la consola SQL.
  void _showQueryDraft() {
    if (workspace.queryDraft != null && destination != 2) {
      setState(() => destination = 2);
    }
  }

  @override
  void dispose() {
    workspace.removeListener(_showQueryDraft);
    workspace.dispose();
    super.dispose();
  }

  ThemeData theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff176c65),
      brightness: brightness,
    ),
    scaffoldBackgroundColor: brightness == Brightness.light
        ? const Color(0xfff5f7fa)
        : null,
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      filled: true,
    ),
    cardTheme: const CardThemeData(elevation: 0, margin: EdgeInsets.zero),
  );
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DBMS',
    debugShowCheckedModeBanner: false,
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    themeMode: themeMode,
    locale: const Locale('es'),
    supportedLocales: const [Locale('es')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: ListenableBuilder(
      listenable: workspace,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          final pages = [
            ConnectionsPage(
              workspace: workspace,
              onOpen: () => setState(() => destination = 1),
            ),
            BrowsePage(workspace: workspace),
            QueryPage(workspace: workspace),
            SettingsPage(
              workspace: workspace,
              notifications: widget.notifications ?? NotificationsService(),
              themeMode: themeMode,
              onTheme: (value) => setState(() => themeMode = value),
            ),
          ];
          const destinations = [
            NavigationDestination(
              icon: Icon(Icons.dns_outlined),
              selectedIcon: Icon(Icons.dns),
              label: 'Conexiones',
            ),
            NavigationDestination(
              icon: Icon(Icons.account_tree_outlined),
              label: 'Explorar',
            ),
            NavigationDestination(
              icon: Icon(Icons.terminal),
              label: 'Consultas',
            ),
            NavigationDestination(icon: Icon(Icons.tune), label: 'Ajustes'),
          ];
          return Scaffold(
            appBar: AppBar(
              title: const Row(
                children: [
                  Icon(Icons.storage_rounded),
                  SizedBox(width: 12),
                  Text('DBMS'),
                ],
              ),
              actions: [
                if (wide)
                  Padding(
                    padding: const EdgeInsets.only(right: 24),
                    child: Center(
                      child: Text(
                        'Tu espacio de bases de datos',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ),
              ],
            ),
            body: Row(
              children: [
                if (wide) ...[
                  // En horizontal con el teclado abierto no caben los cuatro
                  // destinos: el riel se desplaza en lugar de desbordar.
                  LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: IntrinsicHeight(
                          child: NavigationRail(
                            selectedIndex: destination,
                            labelType: NavigationRailLabelType.all,
                            onDestinationSelected: (value) =>
                                setState(() => destination = value),
                            destinations: destinations
                                .map(
                                  (item) => NavigationRailDestination(
                                    icon: item.icon,
                                    selectedIcon: item.selectedIcon,
                                    label: Text(item.label),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: IndexedStack(index: destination, children: pages),
                ),
              ],
            ),
            bottomNavigationBar: wide
                ? null
                : NavigationBar(
                    selectedIndex: destination,
                    destinations: destinations,
                    onDestinationSelected: (value) =>
                        setState(() => destination = value),
                  ),
          );
        },
      ),
    ),
  );
}
