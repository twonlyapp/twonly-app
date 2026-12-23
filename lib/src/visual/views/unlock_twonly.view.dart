import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/views/onboarding/components/onboarding_brand.comp.dart';

class UnlockTwonlyView extends StatefulWidget {
  const UnlockTwonlyView({required this.callbackOnSuccess, super.key});

  final void Function() callbackOnSuccess;

  @override
  State<UnlockTwonlyView> createState() => _UnlockTwonlyViewState();
}

class _UnlockTwonlyViewState extends State<UnlockTwonlyView> {
  bool _isAuthenticating = false;

  Future<void> _unlockTwonly() async {
    if (_isAuthenticating) return;
    setState(() => _isAuthenticating = true);
    try {
      final isAuth = await authenticateUser(context.lang.unlockTwonly);
      if (isAuth) {
        widget.callbackOnSuccess();
      }
    } finally {
      if (mounted) setState(() => _isAuthenticating = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _unlockTwonly();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          const OnboardingBackgroundGlow(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const _LockBadge(),
                            const SizedBox(height: 36),
                            Text(
                              context.lang.unlockTwonly,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 30,
                                height: 1.15,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.9,
                                color: context.color.onSurface,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 300),
                              child: Text(
                                context.lang.unlockTwonlyDesc,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 1.4,
                                  color: context.color.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  MyButton(
                    onPressed: _unlockTwonly,
                    isLoading: _isAuthenticating,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const MyIcon(MyIcons.lockOpenRounded, size: 22),
                        const SizedBox(width: 10),
                        Text(context.lang.unlockTwonlyTryAgain),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A lock in a brand-tinted circle, ringed by a fainter halo.
class _LockBadge extends StatelessWidget {
  const _LockBadge();

  @override
  Widget build(BuildContext context) {
    final primary = context.color.primary;
    return Container(
      width: 132,
      height: 132,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: primary.withValues(alpha: 0.08),
      ),
      child: Container(
        width: 96,
        height: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: primary.withValues(alpha: 0.18),
        ),
        child: MyIcon(
          MyIcons.lockRounded,
          size: 44,
          color: primary,
        ),
      ),
    );
  }
}
