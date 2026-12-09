import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_sharing_intent/flutter_sharing_intent.dart';
import 'package:flutter_sharing_intent/model/sharing_file.dart';
import 'package:go_router/go_router.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/providers/routing.provider.dart';
import 'package:twonly/src/utils/log.dart';

/// Something another app handed to twonly through the system share sheet.
@immutable
sealed class IncomingShare {
  const IncomingShare();
}

/// A web link, shown on the camera as a link preview.
final class IncomingLink extends IncomingShare {
  const IncomingLink(this.uri);
  final Uri uri;

  @override
  bool operator ==(Object other) => other is IncomingLink && other.uri == uri;

  @override
  int get hashCode => uri.hashCode;

  @override
  String toString() => 'IncomingLink(${uri.scheme}://${uri.host})';
}

/// An image or video file, opened in the editor.
final class IncomingMedia extends IncomingShare {
  const IncomingMedia(this.path, this.type);
  final String path;
  final MediaType type;

  @override
  bool operator ==(Object other) =>
      other is IncomingMedia && other.path == path && other.type == type;

  @override
  int get hashCode => Object.hash(path, type);

  @override
  String toString() => 'IncomingMedia(${type.name})';
}

/// Receives shares for the whole lifetime of the app and hands them to the
/// home view.
///
/// The share stream is subscribed once, independent of which screen is
/// shown, so a share is never lost while the home view is rebuilt, locked or
/// covered. A share waits in [pending] until the home view takes it. Only a
/// home view whose route is on top may take it, so a home view that the
/// router is about to dispose can never swallow it.
class ShareIntentService {
  ShareIntentService._();

  static IncomingShare? _pending;
  static IncomingShare? _lastReceived;
  static DateTime? _lastReceivedAt;
  // Lives as long as the app, so it is never cancelled.
  // ignore: cancel_subscriptions
  static StreamSubscription<List<SharedFile>>? _subscription;
  static final _ShareSignal _signal = _ShareSignal();

  /// Notifies whenever a new share is waiting.
  static Listenable get changes => _signal;

  /// The share that no home view has taken yet.
  static IncomingShare? get pending => _pending;

  /// Starts listening to shares. Further calls do nothing.
  static void start() {
    if (_subscription != null) return;
    _subscription = FlutterSharingIntent.instance.getMediaStream().listen(
      _onSharedFiles,
      // ignore: inference_failure_on_untyped_parameter
      onError: (error) => Log.error('Share intent stream error: $error'),
    );
    unawaited(
      FlutterSharingIntent.instance
          .getInitialSharing()
          .then(_onSharedFiles)
          .catchError((Object error) {
            Log.error('Could not read the initial share: $error');
          }),
    );
  }

  static void _onSharedFiles(List<SharedFile> files) {
    final share = pickIncomingShare(files);
    if (share == null) return;
    deliver(share);
  }

  /// Queues [share] and brings the home view to the front to show it. A
  /// newer share replaces one that is still waiting.
  static void deliver(IncomingShare share) {
    final now = clock.now();
    // Platforms may report a launch share both as the initial share and on
    // the stream; opening it twice would stack two editors.
    if (share == _lastReceived &&
        _lastReceivedAt != null &&
        now.difference(_lastReceivedAt!) < const Duration(seconds: 2)) {
      return;
    }
    _lastReceived = share;
    _lastReceivedAt = now;
    Log.info('Received share: $share');
    _pending = share;
    _showHome();
    _signal.ping();
  }

  /// Hands the waiting share to the caller, who must then show it.
  static IncomingShare? take() {
    final share = _pending;
    _pending = null;
    return share;
  }

  /// Closes everything above the home view, so its camera or the editor it
  /// opens is what the user sees.
  static void _showHome() {
    // Before an account exists, the onboarding and registration screens must
    // stay; the share waits until a home view exists.
    if (!userService.isUserCreated) return;
    // Null while a recovery or error screen replaces the router.
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null) return;
    try {
      bringHomeToFront(navigator, routerProvider);
    } catch (error, stackTrace) {
      Log.error(
        'Could not bring the home view to the front for a share',
        error: error,
        stackTrace: stackTrace,
      );
      routerProvider.go(Routes.home);
    }
  }
}

/// Closes every route above the first one, and replaces the first one with
/// the home route unless it already shows the home view.
@visibleForTesting
void bringHomeToFront(NavigatorState navigator, GoRouter router) {
  // Dialogs, sheets and screens pushed with `navPush` are not part of the
  // router's location, so `go` alone would leave them on top.
  navigator.popUntil((route) => route.isFirst);
  // Both home routes contain the home view. Staying on the current one keeps
  // its state, so a screen lock is not asked for again.
  final location = router.routerDelegate.currentConfiguration.uri.path;
  if (location != Routes.home && location != Routes.chats) {
    router.go(Routes.home);
  }
}

class _ShareSignal extends ChangeNotifier {
  void ping() => notifyListeners();
}

final RegExp _webLinkPattern = RegExp(
  r'''https?://[^\s<>"'`]+''',
  caseSensitive: false,
);

/// Picks what twonly opens from the items of one share.
///
/// Media wins over links. A link may arrive as a URL item or inside shared
/// text, and in any position: apps often send a title as text next to the
/// URL, or the URL only inside a sentence.
@visibleForTesting
IncomingShare? pickIncomingShare(List<SharedFile> files) {
  IncomingLink? link;
  for (final file in files) {
    final value = file.value?.trim();
    if (value == null || value.isEmpty) {
      Log.warn(
        'Ignoring shared item with an empty value: ${file.type}, ${file.mimeType}',
      );
      continue;
    }
    final mimeType = file.mimeType?.toLowerCase() ?? '';
    switch (file.type) {
      case SharedMediaType.IMAGE:
        return IncomingMedia(
          _filePath(value),
          _isGif(value, mimeType) ? MediaType.gif : MediaType.image,
        );
      case SharedMediaType.VIDEO:
        return IncomingMedia(_filePath(value), MediaType.video);
      case SharedMediaType.FILE:
        // The iOS extension reports pictures from the Files app as files.
        if (mimeType.startsWith('image/')) {
          return IncomingMedia(
            _filePath(value),
            _isGif(value, mimeType) ? MediaType.gif : MediaType.image,
          );
        }
        if (mimeType.startsWith('video/')) {
          return IncomingMedia(_filePath(value), MediaType.video);
        }
      case SharedMediaType.URL:
      case SharedMediaType.TEXT:
      case SharedMediaType.WEB_SEARCH:
        link ??= _webLink(value);
      case SharedMediaType.OTHER:
        break;
    }
  }
  if (link == null && files.isNotEmpty) {
    Log.warn(
      'Nothing to open in shared items: ${files.map((f) => f.type).toList()}',
    );
  }
  return link;
}

bool _isGif(String value, String mimeType) =>
    mimeType == 'image/gif' || value.toLowerCase().endsWith('.gif');

String _filePath(String value) {
  if (value.startsWith('file://')) {
    try {
      return Uri.parse(value).toFilePath();
    } catch (_) {
      return value.substring('file://'.length);
    }
  }
  return value;
}

IncomingLink? _webLink(String value) {
  final direct = Uri.tryParse(value);
  if (direct != null && _isWebLink(direct)) return IncomingLink(direct);
  final match = _webLinkPattern.firstMatch(value);
  if (match == null) return null;
  final uri = Uri.tryParse(_trimTrailingPunctuation(match.group(0)!));
  return uri != null && _isWebLink(uri) ? IncomingLink(uri) : null;
}

bool _isWebLink(Uri uri) =>
    (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;

/// Drops sentence punctuation that follows a link in text, but keeps a
/// closing parenthesis that belongs to the link, as in Wikipedia links.
String _trimTrailingPunctuation(String link) {
  var result = link;
  while (result.isNotEmpty) {
    final last = result[result.length - 1];
    if ('.,;:!?\'"]}>'.contains(last)) {
      result = result.substring(0, result.length - 1);
    } else if (last == ')' &&
        '('.allMatches(result).length < ')'.allMatches(result).length) {
      result = result.substring(0, result.length - 1);
    } else {
      break;
    }
  }
  return result;
}

/// The shared file at [path], or null if it is gone. iOS may hand over the
/// path still percent-encoded, as in `IMG%201.jpg`.
File? existingSharedFile(String path) {
  final file = File(path);
  if (file.existsSync()) return file;
  if (path.contains('%')) {
    try {
      final decoded = File(Uri.decodeFull(path));
      if (decoded.existsSync()) return decoded;
    } catch (_) {}
  }
  return null;
}
