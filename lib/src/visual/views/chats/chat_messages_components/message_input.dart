import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/groups/table.dart' as db_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/core/database/app/stickers/table.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/permission_requests.dart';
import 'package:twonly/src/services/stickers/sticker.service.dart';
import 'package:twonly/src/services/voice_recorder.service.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/emoji_picker/emoji_picker.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show
        FingerGlowPainter,
        FrostedBackground,
        HomeNavigationBar,
        selectedIconColor,
        selectedIndicatorColor;
import 'package:twonly/src/visual/components/mention_decoration.dart';
import 'package:twonly/src/visual/components/mention_editing_controller.dart';
import 'package:twonly/src/visual/components/mention_suggestions.dart';
import 'package:twonly/src/visual/components/sticker_picker.dart';
import 'package:twonly/src/visual/views/camera/camera_send_to.view.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/bottom_sheets/share_additional.bottom_sheet.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/chat_audio_entry.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_input_components/ask_for_friend_promotions.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_input_components/user_discovery_manual_approval.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/response_container.dart'
    show ResponsePreview;
import 'package:twonly/src/visual/views/chats/chat_messages_components/typing_indicator.dart';
import 'package:twonly/src/visual/views/contact/contact_components/restore_flame.comp.dart';

typedef SendChatMessage =
    void Function({
      required String text,
      String? quoteMessageId,
      LocalSticker? sticker,
    });

enum ChatInputPanel { none, emoji, additional }

class MessageInput extends StatefulWidget {
  const MessageInput({
    required this.group,
    required this.quotesMessage,
    required this.textFieldFocus,
    required this.onMessageSend,
    required this.onPanelChanged,
    required this.panel,
    required this.composing,
    required this.body,
    required this.floatingInset,
    required this.onQuoteDismissed,
    super.key,
  });

  final Group group;
  final FocusNode textFieldFocus;
  final StoredMessage? quotesMessage;
  final SendChatMessage onMessageSend;
  final ValueChanged<ChatInputPanel> onPanelChanged;
  final ChatInputPanel panel;

  /// Published so the chat-open heartbeat can stay quiet while the typing
  /// announcement is already covering this conversation.
  final ValueNotifier<bool> composing;

  /// What the composer floats over, usually the message list. It is laid
  /// out behind the composer, so it scrolls on beneath the frosted controls.
  final Widget body;

  /// Set to how much of [body]'s bottom the floating part covers, so the
  /// list can pad its end by as much and still show its newest message.
  final ValueNotifier<double> floatingInset;

  /// Drops [quotesMessage], from the close button on its preview in the
  /// input field.
  final VoidCallback onQuoteDismissed;

  @override
  State<MessageInput> createState() => _MessageInputState();
}

/// How long after the last keystroke the composer still counts as being typed
/// in. Longer than [typingIndicatorInterval] so the indicator survives the gap
/// between two announcements.
const _composingIdleTimeout = Duration(seconds: 6);

/// How far up the finger has to travel before it sits on the lock pill that
/// floats above the microphone. The pill is drawn 120px above the button and
/// is 60px tall, so its lower edge is roughly this far from the grab point.
const _lockHintOffset = 70.0;

/// How far up the finger has to travel for the recording to actually latch.
const _lockOffset = 100.0;

enum RecordingState { none, recording, finished }

class _MessageInputState extends State<MessageInput>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final MentionEditingController _textFieldController;
  final VoiceRecorder _voiceRecorder = VoiceRecorder();
  final bool isApple = Platform.isIOS;
  bool _stickerShowing = false;
  bool _switchingToSystemKeyboard = false;
  double _emojiPickerHeight = 300;

  /// The picker lays out a grid of hundreds of emojis even while offstage,
  /// which cost a long frame on every chat open. It is built the first time
  /// it is shown and then kept, so its tab and scroll position still survive.
  bool _emojiPickerBuilt = false;
  bool _audioRecordingLock = false;
  bool _overLockIcon = false;
  int _currentDuration = 0;
  double _cancelSlideOffset = 0;

  /// How far the finger has travelled towards the lock, from 0 to 1.
  double _lockProgress = 0;
  Offset _recordingOffset = Offset.zero;
  RecordingState _recordingState = RecordingState.none;
  Timer? _nextTypingIndicator;
  DateTime? _lastTextChangeTime;
  int? _contactId;
  Timer? _recordingTimer;
  Timer? _keyboardTransitionTimer;
  DateTime? _recordingStartTime;

  /// Pulses the microphone icon while a recording is running so the composer
  /// reads as live even when the waveform is off screen.
  late final AnimationController _recordingBlink;

  /// Drives the share panel in and out.
  late final AnimationController _panelController;
  late final Animation<double> _panelAnimation;

  /// Height the share panel grows from: nothing, or the keyboard or emoji
  /// picker it replaces, so that swap does not move the composer.
  double _panelFromHeight = 0;

  void _sendMessage() {
    final text = _textFieldController.messageText;
    if (text == '') return;
    final quoteMessageId = widget.quotesMessage?.messageId;

    _textFieldController.clear();
    widget.onMessageSend(text: text, quoteMessageId: quoteMessageId);
    setState(() {});
  }

  void _sendSticker(LocalSticker sticker) {
    final quoteMessageId = widget.quotesMessage?.messageId;
    widget.onMessageSend(
      text: StickerService.fallbackText,
      sticker: sticker,
      quoteMessageId: quoteMessageId,
    );
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    _textFieldController = MentionEditingController(
      text: widget.group.draftMessage ?? '',
    );
    _textFieldController.addListener(_handleTextChange);
    widget.textFieldFocus.addListener(_handleTextFocusChange);
    if (userService.currentUser.typingIndicators) {
      _nextTypingIndicator = Timer.periodic(typingIndicatorInterval, (_) {
        final composing = _isComposing;
        widget.composing.value = composing;
        if (composing) {
          unawaitedRustCall(
            RustApi.sendTyping(
              groupId: widget.group.groupId,
              isTyping: true,
            ),
            'sendTyping',
          );
        }
      });
    }
    _initializeControllers();
    _loadContactId();
  }

  @override
  void didUpdateWidget(MessageInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.panel == ChatInputPanel.emoji) _emojiPickerBuilt = true;
    if (oldWidget.panel != widget.panel) {
      if (widget.panel == ChatInputPanel.additional) {
        _panelController.forward(from: 0);
      } else if (oldWidget.panel == ChatInputPanel.additional) {
        if (widget.panel == ChatInputPanel.none &&
            !widget.textFieldFocus.hasFocus) {
          // Closed for good: sinks back down.
          _panelFromHeight = 0;
          _panelController.reverse();
        } else {
          // The keyboard or emoji picker takes its place at the same height.
          _panelController.value = 0;
        }
      }
    }
    if (widget.panel == ChatInputPanel.none) {
      _keyboardTransitionTimer?.cancel();
      _switchingToSystemKeyboard = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _textFieldController.removeListener(_handleTextChange);
    widget.textFieldFocus.removeListener(_handleTextFocusChange);
    _recordingTimer?.cancel();
    _keyboardTransitionTimer?.cancel();
    _recordingBlink.dispose();
    _panelController.dispose();
    if (_recordingState == RecordingState.recording) {
      unawaited(_discardRecording());
    }
    _nextTypingIndicator?.cancel();
    widget.composing.value = false;

    // Persist draft message on close
    final draftText = _textFieldController.messageText;
    unawaited(
      rust_groups.updateGroup(
        id: widget.group.groupId,
        patch: GroupPatch(
          draftMessage: NullableText(
            value: draftText.isEmpty ? null : draftText,
          ),
        ),
        transaction: currentDatabaseSession(),
      ),
    );
    _textFieldController.dispose();

    super.dispose();
  }

  void _initializeControllers() {
    _recordingBlink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
      lowerBound: 0.25,
    );
    _panelController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _panelAnimation = CurvedAnimation(
      parent: _panelController,
      curve: const _SpringCurve(),
      reverseCurve: Curves.easeInCubic,
    );
  }

  /// Whether the composer counts as being typed in right now.
  ///
  /// The idle window outlives one announcement interval, so a pause to think
  /// mid-sentence does not drop the indicator on the other side.
  bool get _isComposing =>
      widget.textFieldFocus.hasFocus &&
      _lastTextChangeTime != null &&
      clock.now().difference(_lastTextChangeTime!) <= _composingIdleTimeout;

  void _handleTextChange() {
    final now = clock.now();
    // The periodic announcement is what keeps the indicator alive, but at its
    // cadence the first keystroke would take seconds to reach the other side.
    // That one is announced directly and the timer carries it from there.
    final wasIdle =
        _lastTextChangeTime == null ||
        now.difference(_lastTextChangeTime!) > typingIndicatorInterval;
    _lastTextChangeTime = now;
    if (wasIdle &&
        userService.currentUser.typingIndicators &&
        widget.textFieldFocus.hasFocus) {
      widget.composing.value = true;
      unawaitedRustCall(
        RustApi.sendTyping(groupId: widget.group.groupId, isTyping: true),
        'sendTyping',
      );
    }
  }

  /// Withdraws the typing announcement as soon as the composer is put away,
  /// so the other side does not keep showing it until it expires.
  void _stopTyping() {
    if (!widget.composing.value) return;
    widget.composing.value = false;
    // Without this the next periodic tick would announce typing again.
    _lastTextChangeTime = null;
    // While the chat is being closed its close message covers this.
    if (!(ModalRoute.of(context)?.isActive ?? false)) return;
    unawaitedRustCall(
      RustApi.sendTyping(groupId: widget.group.groupId, isTyping: false),
      'sendTyping',
    );
  }

  void _handleTextFocusChange() {
    if (mounted) setState(() {});
    if (!widget.textFieldFocus.hasFocus) {
      _stopTyping();
    }
    if (widget.textFieldFocus.hasFocus &&
        widget.panel != ChatInputPanel.none &&
        !_switchingToSystemKeyboard) {
      _showSystemKeyboard();
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    // Dismissing the keyboard (for example with the Android back button) can
    // leave the text field focused, so the focus listener alone misses it.
    if (!_switchingToSystemKeyboard && _currentKeyboardHeight() == 0) {
      _stopTyping();
    }
    if (!_switchingToSystemKeyboard) return;
    final keyboardHeight = _currentKeyboardHeight();
    if (keyboardHeight < _emojiPickerHeight * 0.8) return;

    _keyboardTransitionTimer?.cancel();
    _keyboardTransitionTimer = Timer(
      const Duration(milliseconds: 80),
      _finishSystemKeyboardTransition,
    );
  }

  void _toggleKeyboard() {
    if (widget.panel == ChatInputPanel.emoji) {
      _showSystemKeyboard();
    } else {
      _showEmojiPicker();
    }
  }

  void _showEmojiPicker() => _showPicker(ChatInputPanel.emoji);

  void _showPicker(ChatInputPanel panel) {
    _keyboardTransitionTimer?.cancel();
    final keyboardHeight = _currentKeyboardHeight();
    setState(() {
      _switchingToSystemKeyboard = false;
      if (keyboardHeight > 0) {
        _emojiPickerHeight = keyboardHeight;
      }
      _stickerShowing = false;
      if (panel == ChatInputPanel.additional) {
        _panelFromHeight =
            keyboardHeight > 0 || widget.panel != ChatInputPanel.none
            ? _additionalPanelHeight(context)
            : 0;
      }
    });
    widget.onPanelChanged(panel);
    widget.textFieldFocus.unfocus();
  }

  double _currentKeyboardHeight() {
    final view = View.of(context);
    final keyboardHeight = view.viewInsets.bottom / view.devicePixelRatio;
    final safeAreaBottom = view.viewPadding.bottom / view.devicePixelRatio;
    return (keyboardHeight - safeAreaBottom).clamp(0, double.infinity);
  }

  void _showSystemKeyboard() {
    if (_switchingToSystemKeyboard) return;
    setState(() => _switchingToSystemKeyboard = true);
    widget.textFieldFocus.requestFocus();

    // Some platforms only report the final keyboard inset. The fallback still
    // performs a single picker/keyboard swap instead of following every inset
    // animation frame.
    _keyboardTransitionTimer?.cancel();
    _keyboardTransitionTimer = Timer(
      const Duration(milliseconds: 700),
      _finishSystemKeyboardTransition,
    );
  }

  void _finishSystemKeyboardTransition() {
    if (!mounted || !_switchingToSystemKeyboard) return;
    _keyboardTransitionTimer?.cancel();
    setState(() {
      _switchingToSystemKeyboard = false;
    });
    widget.onPanelChanged(ChatInputPanel.none);
  }

  Future<void> _startAudioRecording() async {
    if (!await Permission.microphone.isGranted) {
      final statuses = await requestPermissions([
        Permission.microphone,
      ]);
      if (!mounted) return;
      if (statuses[Permission.microphone]!.isPermanentlyDenied) {
        await openAppSettings();
        return;
      }
      if (!await Permission.microphone.isGranted) {
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _recordingState = RecordingState.recording;
      _currentDuration = 0;
      _overLockIcon = false;
      _lockProgress = 0;
      _cancelSlideOffset = 0;
    });
    _recordingBlink.repeat(reverse: true);
    _recordingStartTime = clock.now();
    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(milliseconds: 100), (
      timer,
    ) {
      if (!mounted) return;
      setState(() {
        if (_recordingStartTime != null) {
          _currentDuration = clock
              .now()
              .difference(_recordingStartTime!)
              .inMilliseconds;
        }
      });
    });
    await HapticFeedback.heavyImpact();
    final audioTmpPath = '${AppEnvironment.cacheDir}/recording.m4a';
    unawaited(
      _voiceRecorder.start(audioTmpPath).catchError((Object e) {
        Log.error('Could not start the voice recording: $e');
        if (mounted) unawaited(_cancelAudioRecording());
      }),
    );
  }

  Future<void> _stopAudioRecording() async {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingBlink.stop();
    await HapticFeedback.heavyImpact();
    setState(() {
      _audioRecordingLock = false;
      _overLockIcon = false;
      _cancelSlideOffset = 0;
      _lockProgress = 0;
      _recordingState = RecordingState.none;
    });

    final audioTmpPath = await _voiceRecorder.stop();

    if (audioTmpPath == null) return;

    final mediaId = await RustApi.initializeMediaUpload(
      mediaType: MediaType.audio.name,
      isDraftMedia: false,
    );
    final mediaFileService = await MediaFileService.fromMediaId(mediaId);

    if (mediaFileService == null) return;

    File(audioTmpPath)
      ..copySync(mediaFileService.originalPath.path)
      ..deleteSync();

    await RustApi.sendMediaToGroups(
      mediaId: mediaFileService.mediaFile.mediaId,
      groupIds: [widget.group.groupId],
      widgetOnly: false,
    );
  }

  Future<void> _cancelAudioRecording() async {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingBlink.stop();
    setState(() {
      _audioRecordingLock = false;
      _overLockIcon = false;
      _cancelSlideOffset = 0;
      _lockProgress = 0;
      _recordingState = RecordingState.none;
    });
    await _discardRecording();
  }

  Future<void> _discardRecording() async {
    final path = await _voiceRecorder.stop();
    if (path == null) return;
    if (File(path).existsSync()) {
      File(path).deleteSync();
    }
  }

  Future<void> _toggleAdditionalPicker() async {
    if (widget.panel == ChatInputPanel.additional) {
      widget.onPanelChanged(ChatInputPanel.none);
      return;
    }
    _showPicker(ChatInputPanel.additional);
  }

  Future<void> _loadContactId() async {
    if (widget.group.isDirectChat) {
      final members = joinedGroupContacts(
        await watchRustDatabase(
          (control) => rust_groups.watchGroupContacts(
            input: db_groups.GroupMembersQuery(
              groupId: widget.group.groupId,
              orderForChats: true,
            ),
            control: control,
          ),
        ).first,
      ).map((row) => row.$1).toList(growable: false);
      if (members.isNotEmpty && mounted) {
        setState(() {
          _contactId = members.first.userId;
        });
      }
    }
  }

  /// The plus button, the input pill and the send button share this height,
  /// and every slot in the pill is exactly this tall, so the row lines up to
  /// the pixel and the pill only grows upwards for multi-line text.
  static const _controlSize = 44.0;

  /// Diameter of the red circle the microphone grows into while recording.
  static const _recordCircleSize = 36.0;
  static const _iconSize = 20.0;

  /// One line of text plus its padding is exactly [_controlSize]. The strut
  /// is forced so emoji, whose glyphs are taller, cannot stretch the line.
  static const _lineHeight = 24.0;
  static const _fontSize = 17.0;
  static const _animDuration = Duration(milliseconds: 260);

  Widget _buildComposer(BuildContext context) {
    final hasText = _textFieldController.text.isNotEmpty;
    final recording = _recordingState == RecordingState.recording;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Folds away while recording, so the timer gets the full width, and
            // once the text runs onto more lines, so it has more room. It stays
            // while the share panel is open, as it is what closes the panel.
            _Fold(
              visible:
                  !recording &&
                  (widget.panel == ChatInputPanel.additional ||
                      !_wrapsBesidePlus(context, constraints.maxWidth)),
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: _buildPlusButton(context),
              ),
            ),
            Expanded(
              child: _buildInputPill(
                context,
                hasText: hasText,
                recording: recording,
              ),
            ),
            // Always there, so the pill keeps its width while typing: the
            // microphone turns into the send button in place.
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: _buildActionButton(context, hasText: hasText),
            ),
          ],
        ),
      ),
    );
  }

  /// Width the composer row gives to everything but the text while there is
  /// text: the plus button, the pill's padding and emoji toggle, and the send
  /// button. The camera is folded away by then.
  static const double _rowChromeWidth =
      (_controlSize + 8) + 16 + 40 + 4 + (8 + _controlSize);

  /// Whether the text takes more than one line in the field while the plus
  /// button is beside it.
  ///
  /// Measured at that narrower width even once the button has folded away:
  /// the wider field could fit the line again, which would bring the button
  /// back and squeeze the text onto two lines, over and over.
  bool _wrapsBesidePlus(BuildContext context, double rowWidth) {
    final text = _textFieldController.text;
    if (text.isEmpty) return false;
    if (text.contains('\n')) return true;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: Theme.of(context).textTheme.bodyLarge?.merge(
          const TextStyle(fontSize: _fontSize),
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    try {
      // The field keeps a few pixels free for the cursor at the line end.
      painter.layout(maxWidth: math.max(0, rowWidth - _rowChromeWidth - 4));
      return painter.computeLineMetrics().length > 1;
    } finally {
      painter.dispose();
    }
  }

  Widget _buildPlusButton(BuildContext context) {
    final open = widget.panel == ChatInputPanel.additional;
    return GestureDetector(
      onTap: _toggleAdditionalPicker,
      child: _SpringPress(
        radius: _controlSize / 2,
        swell: 0.08,
        builder: _popIcon,
        child: _glassCircle(
          context,
          selected: open,
          // Spins into a close cross while the share panel is open.
          icon: AnimatedRotation(
            turns: open ? 0.375 : 0,
            duration: const Duration(milliseconds: 420),
            curve: const _SpringCurve(),
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(
                end: open
                    ? selectedIconColor(context)
                    : context.color.onSurface,
              ),
              duration: _animDuration,
              builder: (context, color, _) => FaIcon(
                FontAwesomeIcons.plus,
                size: _iconSize,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// A round button of the menu bar's frosted glass, tinted like its
  /// selection pill while [selected].
  Widget _glassCircle(
    BuildContext context, {
    required Widget icon,
    bool selected = false,
  }) {
    return SizedBox(
      width: _controlSize,
      height: _controlSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          const Positioned.fill(
            child: FrostedBackground(radius: _controlSize / 2),
          ),
          Positioned.fill(
            child: AnimatedContainer(
              duration: _animDuration,
              decoration: BoxDecoration(
                color: selected
                    ? selectedIndicatorColor(context)
                    : selectedIndicatorColor(context).withAlpha(0),
                shape: BoxShape.circle,
              ),
            ),
          ),
          icon,
        ],
      ),
    );
  }

  /// Lifts and swells an icon toward the finger, like the menu bar's icons.
  static Widget _popIcon(BuildContext context, double press, Widget child) {
    return Transform.translate(
      offset: Offset(0, -3 * press),
      child: Transform.scale(scale: 1 + 0.22 * press, child: child),
    );
  }

  Widget _buildInlineIcon({
    required Widget icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: _controlSize,
        child: Center(
          child: _SpringPress(
            swell: 0,
            glow: false,
            builder: _popIcon,
            child: icon,
          ),
        ),
      ),
    );
  }

  Widget _buildInputPill(
    BuildContext context, {
    required bool hasText,
    required bool recording,
  }) {
    final emojiOpen = widget.panel == ChatInputPanel.emoji;
    return _SpringPress(
      radius: _controlSize / 2,
      swell: 0.02,
      // Holding the microphone is a recording, not a press on the pill.
      enabled: !recording,
      child: Stack(
        children: [
          const Positioned.fill(
            child: FrostedBackground(radius: _controlSize / 2),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildQuote(context),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _controlSize),
                child: _buildPillContent(
                  context,
                  hasText: hasText,
                  recording: recording,
                  emojiOpen: emojiOpen,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The message being answered, inside the input field above the text, so
  /// the two read as one. Unfolds when a reply starts and folds away when it
  /// is sent or dropped.
  Widget _buildQuote(BuildContext context) {
    final quote = widget.quotesMessage;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 420),
      reverseDuration: _animDuration,
      switchInCurve: const _SpringCurve(),
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: quote == null
          ? const SizedBox(key: ValueKey('no-quote'), width: double.infinity)
          : Padding(
              key: ValueKey(quote.messageId),
              // Far enough in that the preview's corners stay clear of the
              // pill's rounded ones.
              padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 2, 0),
              child: Row(
                children: [
                  Expanded(
                    // A faint inset, so the quote reads as its own bubble
                    // inside the field.
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: context.color.onSurface.withAlpha(12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      // The bubble sets it apart, so it needs no side bar;
                      // without one the preview pads only 4, so the text
                      // gets the rest here.
                      padding: const EdgeInsetsDirectional.only(start: 6),
                      child: ResponsePreview(
                        message: quote,
                        showBorder: true,
                        showLeftBorder: false,
                        group: widget.group,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: widget.onQuoteDismissed,
                    visualDensity: VisualDensity.compact,
                    icon: FaIcon(
                      FontAwesomeIcons.xmark,
                      size: 14,
                      color: context.color.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildPillContent(
    BuildContext context, {
    required bool hasText,
    required bool recording,
    required bool emojiOpen,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // The text field stays mounted while recording, so the draft
              // and focus survive; it only fades out behind the timer.
              AnimatedOpacity(
                opacity: recording ? 0 : 1,
                duration: _animDuration,
                child: IgnorePointer(
                  ignoring: recording,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const SizedBox(width: 16),
                      Expanded(child: _buildTextField(context, recording)),
                      _buildInlineIcon(
                        onTap: _toggleKeyboard,
                        icon: AnimatedSwitcher(
                          duration: _animDuration,
                          transitionBuilder: (child, animation) =>
                              RotationTransition(
                                turns: Tween<double>(
                                  begin: 0.75,
                                  end: 1,
                                ).animate(animation),
                                child: ScaleTransition(
                                  scale: animation,
                                  child: child,
                                ),
                              ),
                          child: FaIcon(
                            emojiOpen
                                ? FontAwesomeIcons.keyboard
                                : FontAwesomeIcons.faceSmile,
                            key: ValueKey(emojiOpen),
                            size: _iconSize,
                            color: emojiOpen
                                ? selectedIconColor(context)
                                : context.color.onSurfaceVariant,
                          ),
                        ),
                      ),
                      _Fold(
                        visible: !hasText,
                        child: _buildInlineIcon(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) {
                                  return CameraSendToView(widget.group);
                                },
                              ),
                            );
                          },
                          icon: FaIcon(
                            FontAwesomeIcons.camera,
                            size: _iconSize,
                            color: context.color.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: _animDuration,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0.1, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: recording
                      ? _buildRecordingRow(context)
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildTextField(BuildContext context, bool recording) {
    return MentionInputBackground(
      controller: _textFieldController,
      child: TextField(
        controller: _textFieldController,
        focusNode: widget.textFieldFocus,
        textCapitalization: TextCapitalization.sentences,
        keyboardType: TextInputType.multiline,
        showCursor: !recording,
        cursorColor: context.color.onSurface,
        maxLines: 5,
        minLines: 1,
        onChanged: (value) {
          setState(() {});
        },
        onSubmitted: (_) {
          _sendMessage();
        },
        style: const TextStyle(
          fontSize: _fontSize,
          height: _lineHeight / _fontSize,
        ),
        strutStyle: const StrutStyle(
          fontSize: _fontSize,
          height: _lineHeight / _fontSize,
          forceStrutHeight: true,
        ),
        decoration: InputDecoration(
          hintText: context.lang.chatListDetailInput,
          // The hint is laid out on its own, without the strut, and would
          // otherwise make the empty field taller than the buttons.
          hintStyle: const TextStyle(height: _lineHeight / _fontSize),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            vertical: (_controlSize - _lineHeight) / 2,
          ),
          border: InputBorder.none,
        ),
      ),
    );
  }

  Widget _buildRecordingRow(BuildContext context) {
    final red = context.appColor(AppColor.recording);
    return Padding(
      key: const ValueKey('recording-row'),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          FadeTransition(
            opacity: _recordingBlink,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: red, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            formatMsToMinSec(_currentDuration),
            style: TextStyle(
              color: context.color.onSurface,
              fontSize: 15,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: _animDuration,
              child: _audioRecordingLock
                  ? Align(
                      key: const ValueKey('cancel'),
                      alignment: Alignment.centerRight,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _cancelAudioRecording,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            context.lang.voiceMessageCancel,
                            style: TextStyle(
                              color: red,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    )
                  : Center(
                      key: const ValueKey('slide'),
                      // Follows the finger and fades towards the cancel point.
                      child: Transform.translate(
                        offset: Offset(-_cancelSlideOffset, 0),
                        child: Opacity(
                          opacity: (1 - _cancelSlideOffset / 90).clamp(0, 1),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FaIcon(
                                FontAwesomeIcons.angleLeft,
                                size: 12,
                                color: context.color.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  context.lang.voiceMessageSlideToCancel,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: context.color.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLockPill(BuildContext context) {
    final latched = _lockProgress >= _lockHintOffset / _lockOffset;
    return Transform.translate(
      offset: Offset(0, -12 * _lockProgress),
      child: Stack(
        children: [
          const Positioned.fill(
            child: FrostedBackground(radius: 20),
          ),
          _buildLockPillContent(context, latched: latched),
        ],
      ),
    );
  }

  Widget _buildLockPillContent(BuildContext context, {required bool latched}) {
    return Container(
      width: 40,
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: FaIcon(
              latched ? FontAwesomeIcons.lock : FontAwesomeIcons.lockOpen,
              key: ValueKey(latched),
              size: 14,
              color: latched
                  ? selectedIconColor(context)
                  : context.color.onSurface,
            ),
          ),
          // The chevron climbs towards the lock as the finger does.
          SizedBox(height: 4 + 10 * (1 - _lockProgress)),
          FaIcon(
            FontAwesomeIcons.angleUp,
            size: 12,
            color: context.color.onSurfaceVariant,
          ),
        ],
      ),
    );
  }

  /// The button beside the pill: the microphone while there is nothing to
  /// send, the send button once there is. Both stay mounted, so a recording
  /// that latches keeps its gesture on the microphone until the finger lifts.
  Widget _buildActionButton(BuildContext context, {required bool hasText}) {
    final sending = hasText || _audioRecordingLock;
    return SizedBox(
      width: _controlSize,
      height: _controlSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _Swap(
            visible: !sending,
            child: _buildMicButton(context, enabled: !hasText),
          ),
          _Swap(
            visible: sending,
            child: _buildSendButton(context, visible: hasText),
          ),
        ],
      ),
    );
  }

  /// The microphone: records while held, latches when dragged up onto the
  /// lock and cancels when dragged to the left.
  Widget _buildMicButton(BuildContext context, {required bool enabled}) {
    final recording = _recordingState == RecordingState.recording;
    final holding = recording && !_audioRecordingLock;
    // Transparent red while idle rather than plain transparent, so the fill
    // fades in from the right hue instead of through grey.
    final fill = holding
        ? context.appColor(AppColor.recording)
        : const Color(0x00FF5252);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: enabled
          ? (details) {
              if (_recordingState != RecordingState.none) return;
              _recordingOffset = details.localPosition;
              _startAudioRecording();
            }
          : null,
      onLongPressMoveUpdate: enabled ? _handleRecordingDrag : null,
      onLongPressCancel: enabled
          ? () {
              if (_recordingState == RecordingState.recording &&
                  !_audioRecordingLock) {
                _cancelAudioRecording();
              }
            }
          : null,
      onLongPressEnd: enabled
          ? (_) {
              if (_recordingState != RecordingState.recording) return;
              if (!_audioRecordingLock) _stopAudioRecording();
            }
          : null,
      child: SizedBox(
        width: _controlSize,
        height: _controlSize,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            const Positioned.fill(
              child: FrostedBackground(radius: _controlSize / 2),
            ),
            Positioned(
              bottom: _controlSize + 22,
              child: IgnorePointer(
                child: AnimatedSlide(
                  offset: holding ? Offset.zero : const Offset(0, 0.4),
                  duration: _animDuration,
                  curve: Curves.easeOutBack,
                  child: AnimatedOpacity(
                    opacity: holding ? 1 : 0,
                    duration: _animDuration,
                    child: _buildLockPill(context),
                  ),
                ),
              ),
            ),
            AnimatedScale(
              scale: holding ? 1.6 : 1,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutBack,
              child: AnimatedContainer(
                duration: _animDuration,
                curve: Curves.easeOutCubic,
                width: _recordCircleSize,
                height: _recordCircleSize,
                decoration: BoxDecoration(
                  color: fill,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: _SpringPress(
                    swell: 0,
                    glow: false,
                    enabled: !recording,
                    builder: _popIcon,
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(
                        end: holding ? Colors.white : context.color.onSurface,
                      ),
                      duration: _animDuration,
                      builder: (context, color, _) => FaIcon(
                        FontAwesomeIcons.microphone,
                        size: _iconSize,
                        color: color,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sends the typed text, or a recording that was latched with the lock.
  Widget _buildSendButton(BuildContext context, {required bool visible}) {
    final shown = visible || _audioRecordingLock;
    return GestureDetector(
      onTap: () {
        if (_audioRecordingLock) {
          _stopAudioRecording();
        } else if (_textFieldController.text.isNotEmpty) {
          _sendMessage();
        }
      },
      child: _SpringPress(
        radius: _controlSize / 2,
        swell: 0.08,
        builder: _popIcon,
        child: _glassCircle(
          context,
          selected: true,
          // Swings into place as the button slides in.
          icon: AnimatedRotation(
            turns: shown ? 0 : -0.2,
            duration: const Duration(milliseconds: 420),
            curve: const _SpringCurve(),
            child: FaIcon(
              FontAwesomeIcons.solidPaperPlane,
              size: 18,
              color: selectedIconColor(context),
            ),
          ),
        ),
      ),
    );
  }

  /// The share panel takes the emoji picker's height, so switching between
  /// the two, or from the keyboard, does not move the composer.
  double _additionalPanelHeight(BuildContext context) => _emojiPickerHeight
      .clamp(0, MediaQuery.sizeOf(context).height * 0.6)
      .toDouble();

  Widget _buildAdditionalPanel(BuildContext context) {
    return AnimatedBuilder(
      animation: _panelAnimation,
      child: ShareAdditionalView(
        group: widget.group,
        onDismiss: () => widget.onPanelChanged(ChatInputPanel.none),
      ),
      builder: (context, child) {
        final open = widget.panel == ChatInputPanel.additional;
        if (!open && _panelController.isDismissed) {
          return const SizedBox.shrink();
        }
        final target = _additionalPanelHeight(context);
        final t = _panelAnimation.value;
        // Rises from below, or from the keyboard's height when it replaces
        // the keyboard, pushing the composer up with it.
        return ClipRect(
          child: SizedBox(
            // Never past its full height, which would open a gap below it.
            height: lerpDouble(_panelFromHeight, target, t)!.clamp(0, target),
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: target,
              maxHeight: target,
              child: FadeTransition(
                opacity: _panelAnimation,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 0.06),
                    end: Offset.zero,
                  ).animate(_panelAnimation),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _handleRecordingDrag(LongPressMoveUpdateDetails details) {
    if (_audioRecordingLock) return;
    final upwards = _recordingOffset.dy - details.localPosition.dy;
    // Nudge once when the finger reaches the lock, so it is clear the gesture
    // will latch before the user commits to it.
    if (upwards >= _lockHintOffset && !_overLockIcon) {
      _overLockIcon = true;
      HapticFeedback.selectionClick();
    } else if (upwards < _lockHintOffset && _overLockIcon) {
      _overLockIcon = false;
    }
    if (upwards >= _lockOffset) {
      HapticFeedback.heavyImpact();
      setState(() {
        _audioRecordingLock = true;
        _lockProgress = 0;
        _cancelSlideOffset = 0;
      });
      return;
    }
    final leftwards = _recordingOffset.dx - details.localPosition.dx;
    if (leftwards >= 90 && _recordingState == RecordingState.recording) {
      _recordingState = RecordingState.none;
      HapticFeedback.heavyImpact();
      _cancelAudioRecording();
      return;
    }
    setState(() {
      _lockProgress = (upwards / _lockOffset).clamp(0, 1);
      _cancelSlideOffset = leftwards.clamp(0, 90);
    });
  }

  void _reportFloatingHeight(double height) {
    if (!mounted) return;
    widget.floatingInset.value = height;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: widget.body),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _HeightReporter(
                  onHeight: _reportFloatingHeight,
                  // One shared backdrop for every frosted control, as in the
                  // menu bar.
                  child: BackdropGroup(child: _buildFloating(context)),
                ),
              ),
            ],
          ),
        ),
        _buildAdditionalPanel(context),
        if (_emojiPickerBuilt || widget.panel == ChatInputPanel.emoji)
          _buildEmojiPicker(context),
      ],
    );
  }

  /// Everything that floats over the messages: hints, the answered message,
  /// mention suggestions and the composer itself.
  Widget _buildFloating(BuildContext context) {
    return Padding(
      // The body reaches under the system navigation while no panel is
      // open; the composer keeps clear of it here. With a panel open, or the
      // keyboard up, this is zero.
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          UserDiscoveryManualApprovalComp(group: widget.group),
          AskForFriendPromotionsComp(group: widget.group),
          if (_contactId != null)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: context.color.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: RestoreFlameComp(
                contactId: _contactId!,
                flameOnRightSide: true,
              ),
            ),
          if (_recordingState != RecordingState.recording)
            MentionSuggestions(
              group: widget.group,
              controller: _textFieldController,
              focusNode: widget.textFieldFocus,
            ),
          _buildComposer(context),
        ],
      ),
    );
  }

  Widget _buildEmojiPicker(BuildContext context) {
    return Offstage(
      offstage: widget.panel != ChatInputPanel.emoji,
      child: EmojiPicker(
        alternateView: _stickerShowing
            ? StickerPicker(
                onEmojiPressed: () {
                  setState(() => _stickerShowing = false);
                },
                onStickerSelected: _sendSticker,
              )
            : null,
        textEditingController: _textFieldController,
        onEmojiSelected: (category, emoji) {
          setState(() {});
        },
        onBackspacePressed: () {
          setState(() {});
        },
        config: Config(
          height: _emojiPickerHeight.clamp(
            0,
            MediaQuery.sizeOf(context).height * 0.6,
          ),
          resizeConfig: ResizeConfig(
            expandOnScroll: true,
            // Leaves the app bar, the input and a few messages visible.
            maxHeight: MediaQuery.sizeOf(context).height * 0.6,
          ),
          locale: Localizations.localeOf(context),
          emojiTextStyle: TextStyle(
            fontSize: 24 * (Platform.isIOS ? 1.2 : 1),
          ),
          emojiViewConfig: EmojiViewConfig(
            backgroundColor: context.color.surfaceContainer,
            recentsLimit: 40,
          ),
          searchViewConfig: SearchViewConfig(
            backgroundColor: context.color.surfaceContainer,
            buttonIconColor: context.color.onSurface,
          ),
          categoryViewConfig: CategoryViewConfig(
            backgroundColor: context.color.surfaceContainer,
            indicatorColor: context.color.primary,
            iconColorSelected: context.color.primary,
            iconColor: context.color.secondary,
          ),
          bottomActionBarConfig: BottomActionBarConfig(
            backgroundColor: context.color.surfaceContainer,
            buttonColor: context.color.surfaceContainer,
            buttonIconColor: context.color.secondary,
            stickerButtonLabel: context.lang.sticker,
            onStickerButtonPressed: () {
              setState(() => _stickerShowing = true);
            },
          ),
        ),
      ),
    );
  }
}

/// Reacts to a finger like the menu bar: swells a little on the same
/// spring, lights up under the finger and hands the press to [builder], so
/// icons can pop. Uses raw pointer events, so it never competes with the
/// gesture detectors around it.
class _SpringPress extends StatefulWidget {
  const _SpringPress({
    required this.child,
    this.builder,
    this.radius = 0,
    this.swell = 0.06,
    this.glow = true,
    this.enabled = true,
  });

  final Widget child;

  /// Wraps [child] with the current press, from 0 at rest to about 1.
  final Widget Function(BuildContext context, double press, Widget child)?
  builder;

  /// Corner radius of the glow's clip.
  final double radius;

  /// How much bigger it gets while pressed.
  final double swell;
  final bool glow;
  final bool enabled;

  @override
  State<_SpringPress> createState() => _SpringPressState();
}

class _SpringPressState extends State<_SpringPress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController.unbounded(
    vsync: this,
  );
  int _pointers = 0;
  double? _fingerX;

  @override
  void didUpdateWidget(_SpringPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _pointers = 0;
      _springTo(0);
    }
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _springTo(double target) {
    _press.animateWith(
      SpringSimulation(
        HomeNavigationBar.pressSpring,
        _press.value,
        target,
        _press.velocity,
      ),
    );
  }

  void _onDown(PointerDownEvent event) {
    if (!widget.enabled) return;
    _pointers++;
    setState(() => _fingerX = event.localPosition.dx);
    _springTo(1);
  }

  void _onMove(PointerMoveEvent event) {
    if (_pointers == 0) return;
    setState(() => _fingerX = event.localPosition.dx);
  }

  void _onUp(PointerEvent event) {
    if (_pointers == 0) return;
    _pointers--;
    if (_pointers == 0) _springTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final glowColor = context.color.primary;
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: AnimatedBuilder(
        animation: _press,
        child: widget.child,
        builder: (context, child) {
          final press = _press.value;
          final pressed = press.clamp(0.0, 1.0);
          final content =
              widget.builder?.call(context, press, child!) ?? child!;
          final fingerX = _fingerX;
          final glowing = widget.glow && fingerX != null && pressed >= 0.01;
          // Always the same tree: switching shape as the finger lands would
          // rebuild the child mid-tap, and a text field inside would lose
          // the tap that should focus it.
          return Transform.scale(
            scale: 1 + widget.swell * press,
            child: Stack(
              children: [
                content,
                Positioned.fill(
                  child: IgnorePointer(
                    child: glowing
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(widget.radius),
                            child: CustomPaint(
                              painter: FingerGlowPainter(
                                x: fingerX,
                                color: glowColor.withAlpha(
                                  (pressed * 46).round(),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Eases like a softly damped spring, the motion of the menu bar: quick to
/// start, a touch past the end, then settling.
class _SpringCurve extends Curve {
  const _SpringCurve();

  static final _simulation = SpringSimulation(
    const SpringDescription(mass: 1, stiffness: 300, damping: 26),
    0,
    1,
    0,
  );

  /// Long enough for the spring to have come to rest.
  static const _seconds = 0.42;

  @override
  double transformInternal(double t) => _simulation.x(t * _seconds);
}

/// Calls [onHeight] after a frame in which its child changed height.
class _HeightReporter extends SingleChildRenderObjectWidget {
  const _HeightReporter({required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  _RenderHeightReporter createRenderObject(BuildContext context) =>
      _RenderHeightReporter(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeightReporter renderObject,
  ) {
    renderObject.onHeight = onHeight;
  }
}

class _RenderHeightReporter extends RenderProxyBox {
  _RenderHeightReporter(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _reported) return;
    _reported = height;
    // Listeners may rebuild, which is not allowed in the middle of layout.
    SchedulerBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}

/// Swaps its child in and out in place, with the same spring as [_Fold] but
/// without giving up its space. It stays mounted, like [_Fold]'s child.
class _Swap extends StatelessWidget {
  const _Swap({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: const Duration(milliseconds: 420),
      curve: const _SpringCurve(),
      child: child,
      builder: (context, t, child) => IgnorePointer(
        ignoring: !visible,
        child: Opacity(
          opacity: t.clamp(0, 1),
          child: Transform.scale(scale: 0.4 + 0.6 * t, child: child),
        ),
      ),
    );
  }
}

/// Folds its child in and out sideways: it takes its width back as it
/// shrinks and fades, so its neighbours glide into the freed space. The child
/// stays mounted, so a gesture that started on it keeps running while folded.
class _Fold extends StatelessWidget {
  const _Fold({
    required this.visible,
    required this.child,
    this.alignment = AlignmentDirectional.centerEnd,
  });

  final bool visible;
  final Widget child;
  final AlignmentDirectional alignment;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: const Duration(milliseconds: 420),
      curve: const _SpringCurve(),
      child: child,
      builder: (context, t, child) => IgnorePointer(
        ignoring: !visible,
        child: Align(
          alignment: alignment,
          // The spring swings a little past both ends. Only the scale may
          // follow it: a width below zero is invalid, and one above full
          // would push the row past the screen.
          widthFactor: t.clamp(0.0, 1.0),
          child: Opacity(
            opacity: t.clamp(0, 1),
            child: Transform.scale(scale: 0.4 + 0.6 * t, child: child),
          ),
        ),
      ),
    );
  }
}
