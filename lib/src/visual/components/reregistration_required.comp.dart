import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/providers/connection.provider.dart';
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/storage.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// Shown once the server no longer lets this installation log in: the account
/// is gone, or it never stored a login token and the old login that could
/// have added one was removed (see `api::runtime::reregistration` in Rust).
///
/// Until the app is restarted it does not contact the server again, but
/// everything on the device stays readable. Like an outdated app, this is not
/// stored: every start asks the server again, so a broken server deploy only
/// costs a restart once it is fixed. A popup explains it once per app start,
/// and a bar stays at the bottom of every screen with a button to register a
/// new account. The bar pushes [child] up instead of covering it, so the user can
/// keep using the app to save their photos and videos first.
class ReregistrationRequiredBar extends StatefulWidget {
  const ReregistrationRequiredBar({required this.child, super.key});

  final Widget? child;

  @override
  State<ReregistrationRequiredBar> createState() =>
      _ReregistrationRequiredBarState();
}

class _ReregistrationRequiredBarState extends State<ReregistrationRequiredBar> {
  /// Once per process: the bar is the reminder, the popup only the news.
  static bool _explained = false;

  StreamSubscription<ApiEvent>? _apiSubscription;
  bool _required = false;
  bool _resetting = false;

  @override
  void initState() {
    super.initState();
    // The handshake may have been refused before this widget was built.
    _update(
      apiService.permanentRejection == ApiEventKind.reregistrationRequired,
    );
    _apiSubscription = apiService.events.listen((event) {
      if (event.kind == ApiEventKind.reregistrationRequired) _update(true);
    });
  }

  @override
  void dispose() {
    unawaited(_apiSubscription?.cancel());
    super.dispose();
  }

  void _update(bool required) {
    if (!mounted || required == _required) return;
    setState(() => _required = required);
    if (required) {
      // Rust has closed the connection for good: show the app as offline.
      unawaited(
        context.read<CustomChangeProvider>().updateConnectionState(false),
      );
    }
    if (required && !_explained) {
      _explained = true;
      // The navigator is below this widget and may not be built yet.
      WidgetsBinding.instance.addPostFrameCallback((_) => _explain());
    }
  }

  Future<void> _explain() async {
    final navigatorContext = rootNavigatorKey.currentContext;
    if (navigatorContext == null || !navigatorContext.mounted) return;
    final reregister = await showDialog<bool>(
      context: navigatorContext,
      builder: (context) => AlertDialog(
        title: Text(context.lang.reregistrationRequiredTitle),
        content: Text(context.lang.reregistrationRequiredBody),
        actions: [
          MyButton(
            variant: MyButtonVariant.text,
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.lang.close),
          ),
          MyButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.lang.reregistrationRequiredButton),
          ),
        ],
      ),
    );
    if (reregister ?? false) await _reregister();
  }

  Future<void> _reregister() async {
    final navigatorContext = rootNavigatorKey.currentContext;
    if (_resetting || navigatorContext == null || !navigatorContext.mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: navigatorContext,
      builder: (context) => AlertDialog(
        title: Text(context.lang.reregistrationRequiredConfirmTitle),
        content: Text(context.lang.reregistrationRequiredConfirmBody),
        actions: [
          MyButton(
            variant: MyButtonVariant.text,
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.lang.cancel),
          ),
          MyButton(
            variant: MyButtonVariant.error,
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.lang.reregistrationRequiredButton),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _resetting = true);
    try {
      // Deletes the local account and restarts into the registration.
      await prepareNewAccountRegistration(
        notificationTitle: 'twonly',
        notificationBody: context.lang.registeringNewAccount,
      );
    } catch (error, stackTrace) {
      Log.error(
        'Could not reset the local account for a new registration',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() => _resetting = false);
      final messengerContext = rootNavigatorKey.currentContext;
      if (messengerContext != null && messengerContext.mounted) {
        ScaffoldMessenger.maybeOf(messengerContext)?.showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keeps its shape whether the bar shows or not, so the navigator above
    // is never rebuilt from scratch.
    return ColoredBox(
      color: _required ? context.color.errorContainer : Colors.transparent,
      child: Column(
        children: [
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeBottom: _required,
              child: widget.child ?? const SizedBox.shrink(),
            ),
          ),
          if (_required)
            _Bar(
              resetting: _resetting,
              onReregister: _reregister,
            ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.resetting, required this.onReregister});

  final bool resetting;
  final VoidCallback onReregister;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: context.color.errorContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(
            children: [
              MyIcon(
                MyIcons.errorOutline,
                size: 22,
                color: context.color.onErrorContainer,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.lang.reregistrationRequiredBar,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.color.onErrorContainer,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: resetting ? null : onReregister,
                style: FilledButton.styleFrom(
                  backgroundColor: context.color.error,
                  foregroundColor: context.color.onError,
                ),
                child: resetting
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(context.lang.reregistrationRequiredButton),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
