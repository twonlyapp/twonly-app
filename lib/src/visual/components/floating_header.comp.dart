import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FrostedBackground, selectedIndicatorColor;
import 'package:twonly/src/visual/components/spring_press.comp.dart';

/// A header that floats over the content of a page in the glass of the menu
/// bar, which scrolls on beneath it. Lays out [child], usually a row of
/// glass controls [controlSize] tall, below the status bar, over a fade that
/// keeps both readable. Also sets the status bar's icons, as there is no
/// app bar to do it.
class FloatingHeader extends StatelessWidget {
  const FloatingHeader({required this.child, this.scroll, super.key});

  final Widget child;

  /// The content scrolling beneath. Once it has moved, the whole header
  /// turns to frosted glass, so text in it stays readable over the content.
  final ScrollController? scroll;

  static const double controlSize = 48;
  static const double gap = 8;

  /// How far down the header reaches, status bar included. Content scrolls
  /// on beneath it, so a list keeps this much free at its top.
  static double extentOf(BuildContext context) =>
      MediaQuery.paddingOf(context).top + gap + controlSize + gap;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final extent = extentOf(context);
    final theme = Theme.of(context);
    final background = theme.scaffoldBackgroundColor;
    // Only the status bar: the navigation bar stays as the app set it.
    final dark = theme.brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      ),
      child: SizedBox(
        height: extent,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        background.withAlpha(240),
                        background.withAlpha(200),
                        background.withAlpha(0),
                      ],
                      stops: [0, top / extent, 1],
                    ),
                  ),
                ),
              ),
            ),
            if (scroll case final scroll?)
              Positioned.fill(child: _ScrolledGlass(scroll: scroll)),
            Padding(
              padding: EdgeInsets.fromLTRB(gap, top + gap, gap, gap),
              child: BackdropGroup(child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// The header's frosted glass, fading in over the first pixels of scroll.
class _ScrolledGlass extends StatelessWidget {
  const _ScrolledGlass({required this.scroll});

  final ScrollController scroll;

  /// Scroll over which it fades in fully.
  static const double _fadeDistance = 24;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final light = Theme.of(context).brightness == Brightness.light;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: scroll,
        builder: (context, child) {
          final offset = scroll.hasClients && scroll.positions.length == 1
              ? scroll.offset
              : 0.0;
          final t = (offset / _fadeDistance).clamp(0.0, 1.0);
          if (t == 0) return const SizedBox.shrink();
          return Opacity(opacity: t, child: child);
        },
        child: ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: DecoratedBox(
              decoration: BoxDecoration(
                // Like the menu bar: more opaque in the light theme.
                color: colors.surfaceContainerHigh.withAlpha(light ? 225 : 185),
                border: Border(
                  bottom: BorderSide(color: colors.onSurface.withAlpha(18)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A round button of the menu bar's glass, tinted like its selection pill
/// while [selected]. While [filled] it turns solid in the primary colour,
/// with its icon in the colour on it, to call for attention.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.selected = false,
    this.filled = false,
    super.key,
  });

  final Widget icon;
  final VoidCallback onTap;
  final String tooltip;
  final bool selected;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    const size = FloatingHeader.controlSize;
    final colors = Theme.of(context).colorScheme;
    final tint = filled
        ? colors.primary
        : selected
        ? selectedIndicatorColor(context)
        : selectedIndicatorColor(context).withAlpha(0);
    return Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: GlassPress(
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Positioned.fill(
                  child: FrostedBackground(radius: size / 2),
                ),
                Positioned.fill(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    decoration: BoxDecoration(
                      color: tint,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                IconTheme.merge(
                  data: IconThemeData(
                    size: 22,
                    color: filled ? colors.onPrimary : colors.onSurface,
                  ),
                  child: icon,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
