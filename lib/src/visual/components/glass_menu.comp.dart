import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FrostedBackground, selectedIndicatorColor;

class GlassMenuEntry {
  const GlassMenuEntry({
    required this.icon,
    required this.label,
    this.destructive = false,
  });

  /// An [IconData] or a [FaIconData].
  final Object icon;
  final String label;

  /// Drawn in the error colour and set apart, for deleting and the like.
  final bool destructive;
}

/// A menu of the menu bar's frosted glass, as used by the context menus and
/// the chat's header. Its entries give a little under the finger like a
/// button, on an inset pill like the menu bar's selection.
class GlassMenu extends StatelessWidget {
  const GlassMenu({
    required this.entries,
    required this.onSelected,
    this.appear,
    super.key,
  });

  final List<GlassMenuEntry> entries;
  final ValueChanged<int> onSelected;

  /// The menu's opening, if any: the entries then slide in one after the
  /// other along it.
  final Animation<double>? appear;

  static const double itemHeight = 48;
  static const double padding = 6;
  static const double _dividerHeight = 9;

  /// The menu's height with [entries], for placing it before it is built.
  static double heightOf(List<GlassMenuEntry> entries) {
    var height = 2 * padding + entries.length * itemHeight;
    for (var i = 0; i < entries.length; i++) {
      if (_dividerBefore(entries, i)) height += _dividerHeight;
    }
    return height;
  }

  /// The destructive entries stand apart from the rest.
  static bool _dividerBefore(List<GlassMenuEntry> entries, int index) =>
      index > 0 &&
      entries[index].destructive &&
      !entries[index - 1].destructive;

  @override
  Widget build(BuildContext context) {
    final appear = this.appear;
    // Gives the entries the app's text style wherever the menu is shown,
    // such as in an overlay.
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          const Positioned.fill(child: FrostedBackground(radius: 22)),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: padding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, entry) in entries.indexed) ...[
                  if (_dividerBefore(entries, index))
                    Divider(
                      height: _dividerHeight,
                      indent: 16,
                      endIndent: 16,
                      color: context.color.onSurface.withAlpha(20),
                    ),
                  _GlassMenuRow(
                    entry: entry,
                    // One after the other, top to bottom.
                    appear: appear == null
                        ? null
                        : CurvedAnimation(
                            parent: appear,
                            curve: Interval(
                              (0.05 * index).clamp(0.0, 0.3),
                              1,
                              curve: Curves.easeOutCubic,
                            ),
                          ),
                    onTap: () => onSelected(index),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassMenuRow extends StatefulWidget {
  const _GlassMenuRow({
    required this.entry,
    required this.appear,
    required this.onTap,
  });

  final GlassMenuEntry entry;
  final Animation<double>? appear;
  final VoidCallback onTap;

  @override
  State<_GlassMenuRow> createState() => _GlassMenuRowState();
}

class _GlassMenuRowState extends State<_GlassMenuRow> {
  bool _pressed = false;

  void _setPressed(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  Widget _icon(Color color) {
    final icon = widget.entry.icon;
    return icon is IconData
        ? Icon(icon, size: 18, color: color)
        : FaIcon(icon as FaIconData, size: 16, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final color = entry.destructive
        ? context.color.error
        : context.color.onSurface;
    // An inset pill like the menu bar's selection, in the entry's own
    // colour for destructive ones.
    final highlight = entry.destructive
        ? context.color.error.withAlpha(36)
        : selectedIndicatorColor(context);
    Widget row = Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapCancel: () => _setPressed(false),
        // Gives a little under the finger like a button, highlight and text
        // together, and springs back on release.
        child: AnimatedScale(
          scale: _pressed ? 0.95 : 1,
          duration: Duration(milliseconds: _pressed ? 100 : 260),
          curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
          child: AnimatedContainer(
            height: GlassMenu.itemHeight,
            duration: Duration(milliseconds: _pressed ? 60 : 200),
            curve: Curves.easeOut,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: _pressed ? highlight : highlight.withAlpha(0),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                SizedBox(width: 22, child: Center(child: _icon(color))),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, color: color),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final appear = widget.appear;
    if (appear != null) {
      row = FadeTransition(
        opacity: appear,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, -0.25),
            end: Offset.zero,
          ).animate(appear),
          child: row,
        ),
      );
    }
    return row;
  }
}
