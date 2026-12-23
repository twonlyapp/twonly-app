import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/floating_header.comp.dart';
import 'package:twonly/src/visual/components/notification_badge.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

class NewsIconButtonComp extends StatelessWidget {
  const NewsIconButtonComp({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: userService.onUserUpdated,
      builder: (context, snapshot) {
        if (!userService.currentUser.showNewsShortcut) {
          return const SizedBox.shrink();
        }
        return ValueListenableBuilder<int>(
          valueListenable: newsService.unreadCountNotifier,
          builder: (context, count, child) {
            if (count == 0) {
              return const SizedBox.shrink();
            }
            return NotificationBadgeComp(
              count: count.toString(),
              backgroundColor: context.color.primary,
              textColor: context.color.onPrimary,
              child: GlassIconButton(
                onTap: () => context.push(Routes.settingsHelpNews),
                tooltip: context.lang.settingsHelpNews,
                icon: const MyIcon(MyIcons.announcement),
              ),
            );
          },
        );
      },
    );
  }
}
