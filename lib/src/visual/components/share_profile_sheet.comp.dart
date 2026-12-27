import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';
import 'package:twonly/core/bridge/wrapper/signal.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/qr.utils.dart';
import 'package:twonly/src/visual/components/share_profile_posters.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';

/// Lets the user invite others with their link or one of several pictures.
Future<void> showShareProfileSheet(
  BuildContext context, {
  required int twonlyScore,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.color.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (_) => ShareProfileSheet(twonlyScore: twonlyScore),
  );
}

class ShareProfileSheet extends StatelessWidget {
  const ShareProfileSheet({required this.twonlyScore, super.key});

  final int twonlyScore;

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final textTheme = Theme.of(context).textTheme;
    final user = userService.currentUser;
    final link = QrCodeUtils.usernameLink(user.username);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.95,
      builder: (context, scrollController) => SingleChildScrollView(
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              lang.shareYourProfile,
              textAlign: TextAlign.center,
              style: textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              lang.shareProfileSheetDesc,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: context.color.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            _LinkOption(link: link, username: user.username),
            const SizedBox(height: 16),
            _PosterOption(
              title: lang.profileYourQrCode,
              description: lang.shareProfileQrCodeDesc,
              fileName: 'twonly_qr_code.png',
              shareText: link,
              poster: QrCodePoster(
                link: link,
                displayName: user.displayName,
                username: user.username,
              ),
            ),
            const SizedBox(height: 16),
            _PosterOption(
              title: lang.shareProfilePicture,
              description: lang.shareProfilePictureDesc,
              fileName: 'twonly_profile_picture.png',
              poster: ContactMePoster(link: link, username: user.username),
            ),
            if (twonlyScore > 0) ...[
              const SizedBox(height: 16),
              _PosterOption(
                title: lang.yourTwonlyScore,
                description: lang.shareProfileScoreDesc,
                fileName: 'twonly_score.png',
                shareText: link,
                poster: ScorePoster(
                  link: link,
                  username: user.username,
                  score: NumberFormat.decimalPattern(
                    Localizations.localeOf(context).toString(),
                  ).format(twonlyScore),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Where the share popover points to on an iPad.
Rect? _shareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.color.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _ButtonLabel extends StatelessWidget {
  const _ButtonLabel({required this.icon, required this.label});

  final MyIcons icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MyIcon(icon, size: 18),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }
}

class _LinkOption extends StatelessWidget {
  const _LinkOption({required this.link, required this.username});

  final String link;
  final String username;

  /// The link itself can carry the public key, so that a friend who trusts
  /// the channel it came through can verify the user with it.
  Future<String> _linkWithKey() async {
    try {
      final key = await RustSignal.getUserPublicKey();
      return QrCodeUtils.usernameLink(username, publicKey: key);
    } catch (error) {
      Log.warn('Sharing the profile link without the public key: $error');
      return link;
    }
  }

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: await _linkWithKey()));
    if (!context.mounted) return;
    showSnackbar(
      context,
      context.lang.shareProfileLinkCopied,
      level: SnackbarLevel.success,
    );
  }

  Future<void> _share(BuildContext context) async {
    final origin = _shareOrigin(context);
    await SharePlus.instance.share(
      ShareParams(text: await _linkWithKey(), sharePositionOrigin: origin),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return _OptionCard(
      children: [
        Text(
          context.lang.shareProfileLink,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          link.replaceFirst('https://', ''),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodyMedium?.copyWith(
            color: context.color.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: MyButton(
                variant: MyButtonVariant.secondaryMiddle,
                onPressed: () => _copy(context),
                child: _ButtonLabel(
                  icon: MyIcons.copy,
                  label: context.lang.copy,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Builder(
                builder: (context) => MyButton(
                  variant: MyButtonVariant.primaryMiddle,
                  onPressed: () => _share(context),
                  child: _ButtonLabel(
                    icon: MyIcons.iosShareRounded,
                    label: context.lang.galleryActionShare,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PosterOption extends StatefulWidget {
  const _PosterOption({
    required this.title,
    required this.description,
    required this.fileName,
    required this.poster,
    this.shareText,
  });

  final String title;
  final String description;
  final String fileName;
  final Widget poster;

  /// Sent along with the picture.
  final String? shareText;

  @override
  State<_PosterOption> createState() => _PosterOptionState();
}

class _PosterOptionState extends State<_PosterOption> {
  final _controller = ScreenshotController();
  bool _busy = false;

  Future<Uint8List> _render() async {
    final capture = await _controller.capture(
      pixelRatio: posterPixels / posterSize,
    );
    final bytes = await capture?.getBytes();
    capture?.image?.dispose();
    if (bytes == null) throw StateError('The poster could not be rendered');
    return bytes;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error, stackTrace) {
      Log.warn('Could not export the poster', error, stackTrace);
      if (mounted) showSnackbar(context, context.lang.shareProfileFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share(BuildContext buttonContext) => _run(() async {
    final origin = _shareOrigin(buttonContext);
    final bytes = await _render();
    await SharePlus.instance.share(
      ShareParams(
        text: widget.shareText,
        files: [XFile.fromData(bytes, mimeType: 'image/png')],
        fileNameOverrides: [widget.fileName],
        sharePositionOrigin: origin,
      ),
    );
  });

  Future<void> _save() => _run(() async {
    final bytes = await _render();
    Future<void> save() => PhotoManager.editor.saveImage(
      bytes,
      filename: widget.fileName,
      relativePath: 'Pictures/twonly',
    );
    try {
      await save();
    } catch (error) {
      // Only Android 9 and older need a permission to add a picture.
      Log.info('Asking for access to the gallery to save a picture: $error');
      await PhotoManager.requestPermissionExtend();
      await save();
    }
    if (!mounted) return;
    showSnackbar(
      context,
      context.lang.galleryExportSuccess,
      level: SnackbarLevel.success,
    );
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return _OptionCard(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 1,
            child: FittedBox(
              child: Screenshot(controller: _controller, child: widget.poster),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          widget.title,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          widget.description,
          style: textTheme.bodyMedium?.copyWith(
            color: context.color.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            // The iOS share sheet saves pictures itself.
            if (Platform.isAndroid) ...[
              Expanded(
                child: MyButton(
                  variant: MyButtonVariant.secondaryMiddle,
                  isLoading: _busy,
                  onPressed: _save,
                  child: _ButtonLabel(
                    icon: MyIcons.fileDownloadOutlined,
                    label: context.lang.save,
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Builder(
                builder: (context) => MyButton(
                  variant: MyButtonVariant.primaryMiddle,
                  isLoading: _busy,
                  onPressed: () => _share(context),
                  child: _ButtonLabel(
                    icon: MyIcons.iosShareRounded,
                    label: context.lang.galleryActionShare,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
