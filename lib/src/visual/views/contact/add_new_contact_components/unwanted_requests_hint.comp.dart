import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/username_search.utils.dart';
import 'package:twonly/src/visual/components/change_username_sheet.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/contact/add_new_contact_components/request_card.comp.dart';

/// Tells a user who leaves many contact requests open, or declines many, that
/// they can hide from the username search or change their username.
class UnwantedRequestsHintComp extends StatefulWidget {
  const UnwantedRequestsHintComp({
    required this.openRequests,
    required this.declinedRequests,
    super.key,
  });

  /// Requests waiting for an answer from the user.
  final int openRequests;

  /// Requests the user declined in the last 30 days.
  final int declinedRequests;

  /// More than this many, open or declined, show the hint.
  static const threshold = 4;

  @override
  State<UnwantedRequestsHintComp> createState() =>
      _UnwantedRequestsHintCompState();
}

class _UnwantedRequestsHintCompState extends State<UnwantedRequestsHintComp> {
  bool _isUpdating = false;

  Future<void> _turnOff() async {
    if (_isUpdating) return;
    setState(() => _isUpdating = true);
    final changed = await setUsernameDiscoverable(context, discoverable: false);
    if (!mounted) return;
    setState(() => _isUpdating = false);
    if (changed) {
      showSnackbar(
        context,
        context.lang.unwantedRequestsHintDone,
        level: SnackbarLevel.success,
      );
    }
  }

  Future<void> _changeUsername() async {
    // The open requests stay, so the hint would not go away by itself.
    if (await changeUsername(context)) await _dismiss();
  }

  Future<void> _dismiss() async {
    await UserService.update((u) => u.hideUnwantedRequestsHint = true);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    const threshold = UnwantedRequestsHintComp.threshold;
    final isBothered =
        widget.openRequests > threshold || widget.declinedRequests > threshold;
    if (!isBothered ||
        !isUsernameDiscoverable ||
        userService.currentUser.hideUnwantedRequestsHint) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: RequestCard(
        avatar: MyIcon(
          MyIcons.infoOutline,
          size: 28,
          color: context.color.primary,
        ),
        title: Text(context.lang.unwantedRequestsHintTitle),
        subtitle: Text(
          context.lang.unwantedRequestsHintBody,
          style: TextStyle(
            fontSize: 13,
            height: 1.3,
            color: context.color.onSurfaceVariant,
          ),
        ),
        onDismiss: _dismiss,
        actions: [
          // Below each other, the labels are too long to share a row.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RequestCardButton(
                  primary: true,
                  icon: const MyIcon(MyIcons.personOffRounded),
                  label: context.lang.unwantedRequestsHintAction,
                  onPressed: _turnOff,
                ),
                RequestCardButton(
                  icon: const MyIcon(MyIcons.edit),
                  label: context.lang.unwantedRequestsHintChangeUsername,
                  onPressed: _changeUsername,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
