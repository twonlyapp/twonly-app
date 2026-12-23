import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// Bottom sheet that shows a found user and asks whether a contact request
/// should be sent. Resolves to `true` when the user confirms.
class AddContactSheet extends StatelessWidget {
  const AddContactSheet({
    required this.username,
    this.joinedAt,
    super.key,
  });

  final String username;
  final DateTime? joinedAt;

  static Future<bool?> show(
    BuildContext context,
    String username, {
    DateTime? joinedAt,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => AddContactSheet(
        username: username,
        joinedAt: joinedAt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: colors.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: colors.primary.withValues(alpha: 0.45),
                        width: 2,
                      ),
                    ),
                    child: const ClipOval(child: AvatarIcon(fontSize: 42)),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    username,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (joinedAt != null) ...[
                    const SizedBox(height: 10),
                    _JoinedChip(joinedAt: joinedAt!),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    context.lang.addContactSheetBody(username),
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: MyButton(
                      variant: MyButtonVariant.primaryMiddle,
                      onPressed: () => Navigator.pop(context, true),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const MyIcon(MyIcons.personAddAlt1Outlined, size: 15),
                          const SizedBox(width: 10),
                          Text(context.lang.addContactSendRequest),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: MyButton(
                      variant: MyButtonVariant.secondaryMiddle,
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(context.lang.cancel),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _JoinedChip extends StatelessWidget {
  const _JoinedChip({required this.joinedAt});

  final DateTime joinedAt;

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MyIcon(
            MyIcons.cakeOutlined,
            size: 14,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            formatJoinedAt(context, joinedAt),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
