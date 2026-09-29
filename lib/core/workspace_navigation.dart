import 'package:flutter/widgets.dart';

/// Los shells pueden cambiar de destino sin eludir los formularios con cambios.
/// La página registra su comprobación; el shell no conoce sus datos ni widgets.
class WorkspaceNavigation extends InheritedWidget {
  const WorkspaceNavigation({
    super.key,
    required this.guards,
    required super.child,
  });
  final Map<Route<dynamic>, Future<bool> Function()> guards;
  static WorkspaceNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceNavigation>();
  @override
  bool updateShouldNotify(WorkspaceNavigation oldWidget) =>
      !identical(guards, oldWidget.guards);
}
