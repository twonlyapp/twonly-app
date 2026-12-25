import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// Title of a section on the add friends page, with an optional count.
class RequestSectionHeader extends StatelessWidget {
  const RequestSectionHeader(this.title, {this.count, super.key});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
      child: Row(
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: colors.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A rounded card for one person on the add friends page: avatar, name,
/// a short line about them, an optional dismiss button and actions below.
class RequestCard extends StatelessWidget {
  const RequestCard({
    required this.avatar,
    required this.title,
    this.subtitle,
    this.onDismiss,
    this.dismissTooltip,
    this.actions = const [],
    super.key,
  });

  final Widget avatar;
  final Widget title;
  final Widget? subtitle;
  final VoidCallback? onDismiss;
  final String? dismissTooltip;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DefaultTextStyle.merge(
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      child: title,
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      subtitle!,
                    ],
                  ],
                ),
              ),
              if (onDismiss != null)
                IconButton(
                  tooltip: dismissTooltip,
                  visualDensity: VisualDensity.compact,
                  color: colors.onSurfaceVariant,
                  icon: const MyIcon(MyIcons.closeRounded, size: 20),
                  onPressed: onDismiss,
                )
              else
                const SizedBox(width: 6),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    actions[i],
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A compact button for the actions of a [RequestCard].
class RequestCardButton extends StatelessWidget {
  const RequestCardButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.primary = false,
    this.foregroundColor,
    super.key,
  });

  final String label;
  final Widget icon;
  final VoidCallback onPressed;
  final bool primary;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final style = FilledButton.styleFrom(
      backgroundColor: primary
          ? colors.primary
          : colors.surfaceContainerHighest,
      foregroundColor:
          foregroundColor ?? (primary ? colors.onPrimary : colors.onSurface),
      minimumSize: const Size(0, 38),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    return FilledButton.icon(
      style: style,
      onPressed: onPressed,
      icon: IconTheme.merge(
        data: const IconThemeData(size: 16),
        child: icon,
      ),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}
