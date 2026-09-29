import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;
import 'app_theme.dart';

/// Puente visual pequeño: los componentes de shadcn también se pueden montar
/// individualmente en rutas o pruebas de formularios Material existentes.
class DbmsButton extends StatelessWidget {
  const DbmsButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.primary = false,
    this.selected = false,
    this.tooltip,
  });
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final bool primary;
  final bool selected;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    Widget button = shad.Button(
      onPressed: onPressed,
      style: primary
          ? const shad.ButtonStyle.primary()
          : selected
          ? const shad.ButtonStyle.secondary()
          : const shad.ButtonStyle.ghost(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28, minWidth: 20),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[icon!, const SizedBox(width: 8)],
            Flexible(child: child),
          ],
        ),
      ),
    );
    if (context.dependOnInheritedWidgetOfExactType<shad.Theme>() == null) {
      button = shad.Theme(
        data: DbmsTheme.shadcn(Theme.of(context).brightness),
        child: button,
      );
    }
    if (tooltip != null) button = Tooltip(message: tooltip!, child: button);
    return button;
  }
}

class DbmsIconButton extends StatelessWidget {
  const DbmsIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 48,
    height: 48,
    child: DbmsButton(
      onPressed: onPressed,
      tooltip: label,
      child: Icon(icon, size: 20, semanticLabel: label),
    ),
  );
}

/// Vidrio solo en overlays acotados; nunca en listas, editor o resultados.
class SmokedGlass extends StatelessWidget {
  const SmokedGlass({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(DbmsRadius.large);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            color: Color(0x24000000),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: dark
                  ? DbmsColors.surfaceGlass
                  : Theme.of(
                      context,
                    ).colorScheme.surface.withValues(alpha: .94),
              borderRadius: radius,
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
      ),
    );
  }
}
