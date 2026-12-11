import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/services/audio_playback.service.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/notifications/native.notifications.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/visual/elements/better_text.element.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/common.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/entries/friendly_message_time.comp.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_send_state_icon.dart';
import 'package:video_player/video_player.dart';

class ChatAudioEntry extends StatefulWidget {
  const ChatAudioEntry({
    required this.message,
    required this.mediaService,
    required this.borderRadius,
    required this.info,
    super.key,
  });

  final StoredMessage message;
  final MediaFileService mediaService;
  final BorderRadius borderRadius;
  final BubbleInfo info;

  @override
  State<ChatAudioEntry> createState() => _ChatAudioEntryState();
}

class _ChatAudioEntryState extends State<ChatAudioEntry> {
  bool? _hasAudioFile;
  bool _hasTempFile = false;

  StoredMessage get message => widget.message;
  MediaFileService get mediaService => widget.mediaService;
  BorderRadius get borderRadius => widget.borderRadius;
  BubbleInfo get info => widget.info;

  @override
  void initState() {
    super.initState();
    _checkAudioFiles();
  }

  @override
  void didUpdateWidget(ChatAudioEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.mediaService.mediaFile != oldWidget.mediaService.mediaFile) {
      _checkAudioFiles();
    }
  }

  Future<void> _checkAudioFiles() async {
    // Async checks keep audio discovery off the UI thread.
    // ignore: avoid_slow_async_io
    final hasTempFile = await mediaService.tempPath.exists();
    // ignore: avoid_slow_async_io
    final hasOriginalFile = await mediaService.originalPath.exists();
    final hasAudioFile = hasTempFile || hasOriginalFile;
    if (!mounted) return;
    setState(() {
      _hasTempFile = hasTempFile;
      _hasAudioFile = hasAudioFile;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_hasAudioFile != true) {
      return Container(); // media file was purged
    }

    final sendFailed =
        ChatMessageActionScope.maybeOf(
          context,
        )?.failedMessageIds.contains(message.messageId) ??
        false;
    final showTime =
        info.displayTime || message.modifiedAt != null || sendFailed;
    final messageTime = showTime ? FriendlyMessageTime(message: message) : null;
    final isDownloaded =
        mediaService.mediaFile.downloadState == DownloadState.ready ||
        mediaService.mediaFile.downloadState == null;
    // The player places the time below the waveform itself.
    final showsPlayer = info.text == '' && isDownloaded && _hasTempFile;

    return IntrinsicWidth(
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
          // The player brings its own width, only the reactions below the
          // bubble may need more room.
          minWidth: info.minWidth,
        ),
        // Voice messages need a bit more room than the tightly padded media
        // bubbles.
        padding: info.padding.copyWith(top: 8, bottom: 8),
        decoration: BoxDecoration(
          color: info.color,
          borderRadius: borderRadius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (info.text != '')
              Expanded(
                child: BetterText(
                  text: info.text,
                  textColor: info.textColor,
                ),
              )
            else
              Expanded(
                child: isDownloaded
                    ? (_hasTempFile
                          ? InChatAudioPlayer(
                              path: mediaService.tempPath.path,
                              mediaId: mediaService.mediaFile.mediaId,
                              message: message,
                              foregroundColor: info.textColor,
                              trailing: messageTime,
                            )
                          : Container())
                    : MessageSendStateIcon(
                        [message],
                        [mediaService.mediaFile],
                      ),
              ),
            if (!showsPlayer && messageTime != null) messageTime,
          ],
        ),
      ),
    );
  }
}

class InChatAudioPlayer extends StatefulWidget {
  const InChatAudioPlayer({
    required this.path,
    required this.mediaId,
    required this.message,
    required this.foregroundColor,
    this.trailing,
    super.key,
  });

  final String path;
  final String mediaId;
  final StoredMessage message;
  final Color foregroundColor;

  /// Shown below the waveform, next to the remaining playback time.
  final Widget? trailing;

  @override
  State<InChatAudioPlayer> createState() => _InChatAudioPlayerState();
}

class _InChatAudioPlayerState extends State<InChatAudioPlayer> {
  static const double _maxWaveWidth = 170;
  static const double _waveHeight = 36;
  static const double _cursorWidth = 2.5;
  static const double _cursorHeight = 20;
  static const double _playSlotWidth = 34;
  static const List<double> _rates = [1, 1.5, 2, 0.5];

  AudioPlayback? _playback;

  /// Width available for the waveform next to the play button and the time.
  double _waveWidth = _maxWaveWidth;

  /// Where a drag over the waveform points, while the user is dragging.
  double? _dragProgress;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Leaves room for the play button and the bubble padding.
    _waveWidth = (MediaQuery.sizeOf(context).width * 0.8 - 80).clamp(
      80.0,
      _maxWaveWidth,
    );
    if (_playback != null) return;

    // The player outlives this widget: the message list recreates its items
    // when it scrolls (e.g. after sending a message) and the playback must not
    // be interrupted by that.
    final playback = AudioPlaybackService.instance.attach(
      widget.path,
      mediaId: widget.mediaId,
    );
    _playback = playback;
    unawaited(_showWaveformWhenLoaded(playback));
  }

  Future<void> _showWaveformWhenLoaded(AudioPlayback playback) async {
    if (playback.waveform != null) return;
    await playback.waveformLoaded;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    final playback = _playback;
    if (playback != null) AudioPlaybackService.instance.detach(playback);
    super.dispose();
  }

  Future<void> _cycleRate() async {
    final playback = _playback;
    if (playback == null) return;
    final next = _rates[(_rates.indexOf(playback.rate) + 1) % _rates.length];
    await playback.setRate(next);
    if (mounted) setState(() {});
  }

  Future<void> _togglePlayback() async {
    final playback = _playback;
    if (playback == null) return;
    if (playback.isPlaying) {
      await playback.controller.pause();
      return;
    }
    // Only the player has to be ready, not the waveform.
    await playback.prepared;
    if (!mounted) return;
    await AudioPlaybackService.instance.play(playback);
    if (widget.message.senderId != null && widget.message.openedAt == null) {
      unawaited(_notifyMessageOpened());
    }
  }

  double _progressAt(double dx) => (dx / _waveWidth).clamp(0.0, 1.0);

  Future<void> _seekTo(double progress) async {
    final playback = _playback;
    if (playback == null) return;
    await playback.prepared;
    final duration = playback.controller.value.duration;
    await playback.controller.seekTo(duration * progress);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    setState(() => _dragProgress = _progressAt(details.localPosition.dx));
  }

  void _onDragEnd() {
    final progress = _dragProgress;
    if (progress == null) return;
    unawaited(
      _seekTo(progress).whenComplete(() {
        if (mounted) setState(() => _dragProgress = null);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playback = _playback;
    if (playback == null) return const SizedBox.shrink();
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: playback.controller,
      builder: (context, value, _) => _buildPlayer(playback, value),
    );
  }

  Widget _buildPlayer(AudioPlayback playback, VideoPlayerValue value) {
    final duration = value.duration.inMilliseconds;
    // A finished message waits at its end; it starts over from the beginning.
    final position = value.isCompleted ? 0 : value.position.inMilliseconds;
    final progress =
        _dragProgress ??
        (duration <= 0 ? 0.0 : (position / duration).clamp(0.0, 1.0));
    // The cursor is only shown once the message was started.
    final showCursor = value.isPlaying || position > 0 || _dragProgress != null;
    final remaining = (duration * (1 - progress)).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: _playSlotWidth,
              child: GestureDetector(
                onTap: () => unawaited(_togglePlayback()),
                child: ColoredBox(
                  color: Colors.transparent,
                  child: FaIcon(
                    value.isPlaying
                        ? FontAwesomeIcons.solidCirclePause
                        : FontAwesomeIcons.solidCirclePlay,
                    size: 28,
                    color: widget.foregroundColor,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              onTapUp: (details) =>
                  unawaited(_seekTo(_progressAt(details.localPosition.dx))),
              onHorizontalDragStart: (details) => setState(
                () => _dragProgress = _progressAt(details.localPosition.dx),
              ),
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: (_) => _onDragEnd(),
              onHorizontalDragCancel: () =>
                  setState(() => _dragProgress = null),
              child: SizedBox(
                width: _waveWidth,
                height: _waveHeight,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _WaveformPainter(
                            waveform: playback.waveform,
                            // The whole waveform stays in place, only the
                            // already played part changes its color.
                            progress: showCursor ? progress : 0,
                            color: widget.foregroundColor.withValues(
                              alpha: 0.45,
                            ),
                            playedColor: widget.foregroundColor,
                          ),
                        ),
                      ),
                    ),
                    if (showCursor)
                      Positioned(
                        top: (_waveHeight - _cursorHeight) / 2,
                        height: _cursorHeight,
                        left: (progress * (_waveWidth - _cursorWidth)).clamp(
                          0.0,
                          _waveWidth - _cursorWidth,
                        ),
                        child: IgnorePointer(
                          child: Container(
                            width: _cursorWidth,
                            decoration: BoxDecoration(
                              color: widget.foregroundColor,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        SizedBox(
          height: 20,
          child: Row(
            children: [
              SizedBox(
                width: _playSlotWidth,
                child: Text(
                  formatMsToMinSec(duration <= 0 ? 0 : remaining),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: widget.foregroundColor,
                    fontSize: 10,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: _waveWidth,
                child: Row(
                  children: [
                    if (value.isPlaying)
                      MyButton(
                        variant: MyButtonVariant.secondaryTiny,
                        onPressed: () => unawaited(_cycleRate()),
                        child: Text(_formatRate(playback.rate)),
                      ),
                    const Spacer(),
                    ?widget.trailing,
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatRate(double rate) =>
      rate == rate.roundToDouble() ? '${rate.toInt()}x' : '${rate}x';

  Future<void> _notifyMessageOpened() async {
    final senderId = widget.message.senderId;
    if (senderId == null) return;
    final messageIds = [widget.message.messageId];
    await NativeNotificationService.cancelNotifications(messageIds);
    try {
      await RustApi.notifyMessagesOpened(
        contactId: senderId,
        messageIds: messageIds,
      );
    } finally {
      await NativeNotificationService.cancelNotifications(messageIds);
    }
  }
}

/// Draws the waveform as rounded bars. Until Rust delivered it, every bar is
/// a dot, so the bubble keeps its size.
class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.waveform,
    required this.progress,
    required this.color,
    required this.playedColor,
  });

  static const double _barWidth = 2.5;

  /// Distance from the start of one bar to the start of the next.
  static const double _barPitch = 4;

  final Uint8List? waveform;
  final double progress;
  final Color color;
  final Color playedColor;

  @override
  void paint(Canvas canvas, Size size) {
    final bars = math.max(
      1,
      ((size.width - _barWidth) / _barPitch).floor() + 1,
    );
    Paint paint(Color color) => Paint()
      ..color = color
      ..strokeWidth = _barWidth
      ..strokeCap = StrokeCap.round;
    final played = paint(playedColor);
    final unplayed = paint(color);
    final center = size.height / 2;
    // The round caps add half a bar width at either end.
    final maxHeight = size.height - _barWidth;
    final playedUntil = progress * size.width;
    for (var bar = 0; bar < bars; bar++) {
      final height = _level(bar, bars) * maxHeight;
      final x = bar * _barPitch + _barWidth / 2;
      canvas.drawLine(
        Offset(x, center - height / 2),
        Offset(x, center + height / 2),
        x <= playedUntil ? played : unplayed,
      );
    }
  }

  /// The loudest stored point the bar covers, from 0 to 1.
  double _level(int bar, int bars) {
    final data = waveform;
    if (data == null || data.isEmpty) return 0;
    final start = math.min(bar * data.length ~/ bars, data.length - 1);
    final end = math.max(start + 1, (bar + 1) * data.length ~/ bars);
    var peak = 0;
    for (var i = start; i < math.min(end, data.length); i++) {
      peak = math.max(peak, data[i]);
    }
    return peak / 255;
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.waveform != waveform ||
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.playedColor != playedColor;
}

String formatMsToMinSec(int milliseconds) {
  final d = Duration(milliseconds: milliseconds);
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}
