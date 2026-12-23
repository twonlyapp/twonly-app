import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/providers/connection.provider.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/loader/ripple.loader.dart';

class ConnectionStatusComp extends StatelessWidget {
  const ConnectionStatusComp({
    required this.child,
    super.key,
  });
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: userService.onUserUpdated
          .map((_) => userService.currentUser.isDeveloper)
          .distinct(),
      initialData: userService.currentUser.isDeveloper,
      builder: (context, snapshot) {
        if (snapshot.data != true) return child;

        final isConnected = context.watch<CustomChangeProvider>().isConnected;
        return Stack(
          children: [
            if (!isConnected)
              Positioned.fill(
                child: SpinKitRipple(
                  color: context.color.error,
                ),
              ),
            Container(
              clipBehavior: Clip.hardEdge,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isConnected
                      ? context.color.primary.withAlpha(100)
                      : context.color.error,
                ),
              ),
              padding: const EdgeInsets.all(0.5),
              child: Center(
                child: child,
              ),
            ),
          ],
        );
      },
    );
  }
}
