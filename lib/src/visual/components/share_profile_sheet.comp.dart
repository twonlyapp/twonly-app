import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/bridge/wrapper/signal.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/qr.utils.dart';
import 'package:twonly/src/utils/username_search.utils.dart';
import 'package:twonly/src/visual/components/share_profile_posters.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_chip.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';

/// Lets the user invite others with their link or one of several pictures.
Future<void> showShareProfileSheet(BuildContext context) {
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
    builder: (_) => const ShareProfileSheet(),
  );
}

class ShareProfileSheet extends StatefulWidget {
  const ShareProfileSheet({super.key});

  @override
  State<ShareProfileSheet> createState() => _ShareProfileSheetState();
}

class _ShareProfileSheetState extends State<ShareProfileSheet> {
  static const _viewportFraction = 0.84;
  static const _maxWidth = 460.0;

  final _pages = PageController(viewportFraction: _viewportFraction);

  /// One for each option, whether it is shown or not.
  final List<ScreenshotController> _posters = List.generate(
    4,
    (_) => ScreenshotController(),
  );
  int _twonlyScore = 0;
  int _page = 0;
  bool _busy = false;
  bool _showUsername = true;

  /// The link the QR codes carry. Whoever turned off being found by their
  /// username can only be added with the key in it.
  String _qrLink = QrCodeUtils.usernameLink(userService.currentUser.username);
  late final StreamSubscription<int> _twonlyScoreSub;

  @override
  void initState() {
    super.initState();
    _twonlyScoreSub = watchRustDatabase(
      (control) => rust_groups.watchGroupsTotalMedia(control: control),
    ).listen((score) => setState(() => _twonlyScore = score));
    if (!isUsernameDiscoverable) unawaited(_addKeyToQrLink());
  }

  Future<void> _addKeyToQrLink() async {
    final link = await _linkWithKey();
    if (mounted) setState(() => _qrLink = link);
  }

  @override
  void dispose() {
    _twonlyScoreSub.cancel();
    _pages.dispose();
    super.dispose();
  }

  List<_ShareOption> _options(BuildContext context) {
    final lang = context.lang;
    final user = userService.currentUser;
    final link = QrCodeUtils.usernameLink(user.username);
    return [
      _ShareOption(
        title: lang.shareProfileLink,
        description: lang.shareProfileSheetDesc,
        poster: LinkPoster(link: link, displayName: user.displayName),
      ),
      _ShareOption(
        title: lang.profileYourQrCode,
        description: lang.shareProfileQrCodeDesc,
        fileName: 'twonly_qr_code.png',
        shareText: _qrLink,
        poster: QrCodePoster(
          link: _qrLink,
          displayName: user.displayName,
          username: user.username,
        ),
      ),
      // It only shows the username, which nobody would find.
      if (isUsernameDiscoverable)
        _ShareOption(
          title: lang.shareProfilePicture,
          description: lang.shareProfilePictureDesc,
          fileName: 'twonly_profile_picture.png',
          poster: ContactMePoster(username: user.username),
        ),
      if (_twonlyScore > 0)
        _ShareOption(
          title: lang.yourTwonlyScore,
          // The link has the username in it.
          shareText: _showUsername ? _qrLink : null,
          fileName: 'twonly_score.png',
          poster: ScorePoster(
            link: _qrLink,
            username: _showUsername ? user.username : null,
            score: NumberFormat.decimalPattern(
              Localizations.localeOf(context).toString(),
            ).format(_twonlyScore),
          ),
        ),
    ];
  }

  /// The link itself can carry the public key, so that a friend who trusts
  /// the channel it came through can verify the user with it.
  Future<String> _linkWithKey() async {
    final username = userService.currentUser.username;
    try {
      final key = await RustSignal.getUserPublicKey();
      return QrCodeUtils.usernameLink(username, publicKey: key);
    } catch (error) {
      Log.warn('Sharing the profile link without the public key: $error');
      return QrCodeUtils.usernameLink(username);
    }
  }

  Future<Uint8List> _render(int page) async {
    final capture = await _posters[page].capture(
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
      Log.warn('Could not share the profile', error, stackTrace);
      if (mounted) showSnackbar(context, context.lang.shareProfileFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyLink() => _run(() async {
    await Clipboard.setData(ClipboardData(text: await _linkWithKey()));
    if (!mounted) return;
    showSnackbar(
      context,
      context.lang.shareProfileLinkCopied,
      level: SnackbarLevel.success,
    );
  });

  Future<void> _share(
    BuildContext buttonContext,
    int page,
    _ShareOption option,
  ) => _run(() async {
    final origin = _shareOrigin(buttonContext);
    final fileName = option.fileName;
    await SharePlus.instance.share(
      fileName == null
          ? ShareParams(
              text: await _linkWithKey(),
              sharePositionOrigin: origin,
            )
          : ShareParams(
              text: option.shareText,
              files: [
                XFile.fromData(await _render(page), mimeType: 'image/png'),
              ],
              fileNameOverrides: [fileName],
              sharePositionOrigin: origin,
            ),
    );
  });

  Future<void> _save(int page, String fileName) => _run(() async {
    final bytes = await _render(page);
    Future<void> save() => PhotoManager.editor.saveImage(
      bytes,
      filename: fileName,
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
    final options = _options(context);
    final page = _page.clamp(0, options.length - 1);
    final option = options[page];

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.lang.shareYourProfile,
                  textAlign: TextAlign.center,
                  style: textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 20),
                AspectRatio(
                  // Every page is a square.
                  aspectRatio: 1 / _viewportFraction,
                  child: PageView.builder(
                    controller: _pages,
                    itemCount: options.length,
                    onPageChanged: (page) => setState(() => _page = page),
                    itemBuilder: (context, index) => _PosterPage(
                      controller: _posters[index],
                      poster: options[index].poster,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _PageDots(count: options.length, page: page),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  // As high as the longest text, so that nothing moves.
                  child: IndexedStack(
                    index: page,
                    alignment: Alignment.topCenter,
                    children: [
                      for (final option in options)
                        _OptionText(
                          option: option,
                          choice: MyChip(
                            selected: _showUsername,
                            onTap: () => setState(
                              () => _showUsername = !_showUsername,
                            ),
                            label: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                MyIcon(
                                  _showUsername
                                      ? MyIcons.checkBox
                                      : MyIcons.checkBoxOutlineBlank,
                                ),
                                const SizedBox(width: 8),
                                Text(context.lang.shareProfileShowUsername),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(
                    children: [
                      if (option.fileName == null) ...[
                        Expanded(
                          child: MyButton(
                            variant: MyButtonVariant.secondaryMiddle,
                            isLoading: _busy,
                            onPressed: _copyLink,
                            child: _ButtonLabel(
                              icon: MyIcons.copy,
                              label: context.lang.copy,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ] else if (Platform.isAndroid) ...[
                        // The iOS share sheet saves pictures itself.
                        Expanded(
                          child: MyButton(
                            variant: MyButtonVariant.secondaryMiddle,
                            isLoading: _busy,
                            onPressed: () => _save(page, option.fileName!),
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
                            onPressed: () => _share(context, page, option),
                            child: _ButtonLabel(
                              icon: MyIcons.iosShareRounded,
                              label: context.lang.galleryActionShare,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShareOption {
  const _ShareOption({
    required this.title,
    required this.poster,
    this.description,
    this.fileName,
    this.shareText,
  });

  final String title;

  /// Null for the twonly Score, which has a choice to make instead.
  final String? description;
  final Widget poster;

  /// The name of the shared picture, null to share the link instead of it.
  final String? fileName;

  /// Sent along with the picture.
  final String? shareText;
}

/// Where the share popover points to on an iPad.
Rect? _shareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

class _PosterPage extends StatefulWidget {
  const _PosterPage({required this.controller, required this.poster});

  final ScreenshotController controller;
  final Widget poster;

  @override
  State<_PosterPage> createState() => _PosterPageState();
}

/// Kept alive, or the avatar would load again whenever a page comes back.
class _PosterPageState extends State<_PosterPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: FittedBox(
              child: Screenshot(
                controller: widget.controller,
                child: widget.poster,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageDots extends StatelessWidget {
  const _PageDots({required this.count, required this.page});

  final int count;
  final int page;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var index = 0; index < count; index++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: index == page ? 20 : 7,
            height: 7,
            decoration: BoxDecoration(
              color: index == page
                  ? context.color.primary
                  : context.color.outlineVariant,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }
}

class _OptionText extends StatelessWidget {
  const _OptionText({required this.option, required this.choice});

  final _ShareOption option;

  /// Shown when the option has no description.
  final Widget choice;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          option.title,
          textAlign: TextAlign.center,
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        if (option.description case final description?)
          Text(
            description,
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(
              color: context.color.onSurfaceVariant,
            ),
          )
        else
          FittedBox(fit: BoxFit.scaleDown, child: choice),
      ],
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
