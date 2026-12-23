import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/chat_design.model.dart';
import 'package:twonly/src/services/chat_design.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/themes/colors.dart';

/// Text on a surface of any color the user may pick.
Color readableOn(Color background) =>
    ThemeData.estimateBrightnessForColor(background) == Brightness.dark
    ? const Color(0xFFFFFFFF)
    : const Color(0xFF191C1A);

/// Builds with the design of [group], and again when the user's plan starts
/// or stops including it.
class GroupChatDesign extends StatefulWidget {
  const GroupChatDesign({
    required this.group,
    required this.builder,
    super.key,
  });

  final Group group;
  final Widget Function(BuildContext context, ChatDesign design) builder;

  @override
  State<GroupChatDesign> createState() => _GroupChatDesignState();
}

class _GroupChatDesignState extends State<GroupChatDesign> {
  bool _allowed = ChatDesignService.isAllowed;
  late ChatDesign _design = _read();
  StreamSubscription<void>? _subscription;

  ChatDesign _read() =>
      _allowed ? ChatDesign.parse(widget.group.chatDesign) : const ChatDesign();

  @override
  void initState() {
    super.initState();
    if (!locator.isRegistered<UserService>()) return;
    _subscription = userService.onUserUpdated.listen((_) {
      final allowed = ChatDesignService.isAllowed;
      if (!mounted || allowed == _allowed) return;
      setState(() {
        _allowed = allowed;
        _design = _read();
      });
    });
  }

  @override
  void didUpdateWidget(GroupChatDesign oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.chatDesign != widget.group.chatDesign) {
      _design = _read();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _design);
}

/// Gives everything below it the colors of [design]: bubbles take theirs
/// from the theme and need not know about designs.
class ChatDesignTheme extends StatefulWidget {
  const ChatDesignTheme({required this.design, required this.child, super.key});

  final ChatDesign design;
  final Widget child;

  /// The design around [context], the default one outside of a chat.
  static ChatDesign of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DesignScope>()?.design ??
      const ChatDesign();

  @override
  State<ChatDesignTheme> createState() => _ChatDesignThemeState();
}

class _ChatDesignThemeState extends State<ChatDesignTheme> {
  ThemeData? _base;
  late ThemeData _theme;

  /// Kept between builds: a new theme rebuilds every message.
  ThemeData _themeFor(ThemeData base) {
    if (identical(base, _base)) return _theme;
    _base = base;
    return _theme = _apply(base, widget.design);
  }

  static ThemeData _apply(ThemeData base, ChatDesign design) {
    if (design.isDefault) return base;
    final sent = design.sentBubble;
    final received = design.receivedBubble;
    // The header fades into the background's top color.
    final top = design.image == null
        ? design.preset?.resolve(base.brightness).first
        : null;
    return base.copyWith(
      scaffoldBackgroundColor: top,
      extensions: [
        for (final extension in base.extensions.values)
          if (extension is AppColors)
            extension.withOverrides({
              if (sent != null) ...{
                AppColor.chatBubbleSent: sent,
                AppColor.onChatBubbleSent: readableOn(sent),
                AppColor.chatMessageMetaSent: readableOn(sent).withAlpha(200),
              },
              if (received != null) ...{
                AppColor.chatBubbleReceived: received,
                AppColor.onChatBubbleReceived: readableOn(received),
                AppColor.chatMessageMeta: readableOn(received).withAlpha(200),
              },
            })
          else
            extension,
      ],
    );
  }

  @override
  void didUpdateWidget(ChatDesignTheme oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.design != widget.design) _base = null;
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: _themeFor(Theme.of(context)),
    child: _DesignScope(design: widget.design, child: widget.child),
  );
}

class _DesignScope extends InheritedWidget {
  const _DesignScope({required this.design, required super.child});

  final ChatDesign design;

  @override
  bool updateShouldNotify(_DesignScope oldWidget) => design != oldWidget.design;
}

/// Text that sits right on the chat's background. Over an image, which can
/// have any color, it gets a chip like the one of a date.
class OnChatBackground extends StatelessWidget {
  const OnChatBackground({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (ChatDesignTheme.of(context).image == null) return child;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: context.color.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: child,
    );
  }
}

/// The background of a chat with [design], filling the space it gets.
class ChatBackground extends StatelessWidget {
  const ChatBackground({required this.design, this.imageFile, super.key});

  final ChatDesign design;

  /// Where the image is while it is only a preview and not saved yet.
  final File? imageFile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final image = design.image;
    if (image != null) {
      final file = imageFile ?? ChatDesignService.imageFile(image);
      return Stack(
        fit: StackFit.expand,
        children: [
          // Stays when the image cannot be shown, as after restoring a
          // backup, which does not include it.
          ColoredBox(color: theme.scaffoldBackgroundColor),
          if (design.blurImage)
            _BlurredImage(key: ValueKey(file.path), file: file)
          else
            Image(
              image: _bounded(file, 2048),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          // As bright as it is, it would glare in the dark theme.
          if (theme.brightness == Brightness.dark)
            const ColoredBox(color: Color(0x59000000)),
        ],
      );
    }
    final colors =
        design.preset?.resolve(theme.brightness) ??
        [theme.scaffoldBackgroundColor];
    return DecoratedBox(decoration: chatBackgroundDecoration(colors));
  }
}

BoxDecoration chatBackgroundDecoration(
  List<Color> colors, {
  BoxShape shape = BoxShape.rectangle,
}) => BoxDecoration(
  shape: shape,
  color: colors.length == 1 ? colors.single : null,
  gradient: colors.length == 1
      ? null
      : LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ),
);

/// Decodes no more than what a screen can show of a photo.
ImageProvider _bounded(File file, int size) => ResizeImage(
  FileImage(file),
  width: size,
  height: size,
  policy: ResizeImagePolicy.fit,
);

/// Blurs the image once into a small bitmap. A live filter would blur the
/// whole screen anew on every frame the messages scroll over it.
class _BlurredImage extends StatefulWidget {
  const _BlurredImage({required this.file, super.key});

  final File file;

  @override
  State<_BlurredImage> createState() => _BlurredImageState();
}

class _BlurredImageState extends State<_BlurredImage> {
  static const _size = 360;
  static const _sigma = 9.0;

  ImageStream? _stream;
  late final ImageStreamListener _listener = ImageStreamListener(
    (info, _) => unawaited(_blur(info)),
    onError: (error, stackTrace) =>
        Log.warn('Could not load the chat background: $error'),
  );
  ui.Image? _blurred;

  @override
  void initState() {
    super.initState();
    _stream = _bounded(widget.file, _size).resolve(ImageConfiguration.empty)
      ..addListener(_listener);
  }

  Future<void> _blur(ImageInfo info) async {
    final source = info.image;
    final bounds =
        Offset.zero & Size(source.width.toDouble(), source.height.toDouble());
    final recorder = ui.PictureRecorder();
    Canvas(recorder, bounds)
      ..clipRect(bounds)
      ..drawImage(
        source,
        Offset.zero,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: _sigma,
            sigmaY: _sigma,
            // Keeps the edges from fading out.
            tileMode: TileMode.mirror,
          ),
      );
    final picture = recorder.endRecording();
    try {
      final blurred = await picture.toImage(source.width, source.height);
      if (!mounted) return blurred.dispose();
      setState(() {
        _blurred?.dispose();
        _blurred = blurred;
      });
    } finally {
      picture.dispose();
      info.dispose();
    }
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _blurred?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawImage(
    image: _blurred,
    fit: BoxFit.cover,
  );
}
