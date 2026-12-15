import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/glass_circle.comp.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show FrostedBackground;
import 'package:twonly/src/visual/components/spring_press.comp.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';

/// Takes the composer's place at the bottom of the chat while searching it,
/// within reach of the thumb: a close button and a glass field with the
/// number of matches and arrows to step through them. Each match it lands on
/// is handed to [onShowMessage] to scroll to.
class ChatSearchBar extends StatefulWidget {
  const ChatSearchBar({
    required this.groupId,
    required this.onShowMessage,
    required this.onClose,
    super.key,
  });

  final String groupId;
  final Future<void> Function(String messageId) onShowMessage;
  final VoidCallback onClose;

  @override
  State<ChatSearchBar> createState() => _ChatSearchBarState();
}

class _ChatSearchBarState extends State<ChatSearchBar> {
  static const _debounce = Duration(milliseconds: 300);

  /// The composer's height, so swapping the two does not make the row jump.
  static const double _controlSize = 44;

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _pending;

  /// Counts the searches started, so an answer that arrives after a newer
  /// search began is dropped.
  int _generation = 0;

  /// The matching messages, newest first.
  List<String> _results = const [];

  /// The match shown, an index into [_results].
  int _current = 0;

  /// The query the results are for. Null until the first search returns.
  String? _searchedFor;

  @override
  void initState() {
    super.initState();
    // Not autofocus: the search opens from the header menu, and once that
    // closes the chat would hand focus back to the message input's last
    // focus, which autofocus does not override.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _pending?.cancel();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _pending?.cancel();
    _pending = Timer(_debounce, _search);
    // Clearing the field takes back the "no results" right away.
    if (_controller.text.trim().isEmpty) setState(() {});
  }

  Future<void> _search() async {
    _pending?.cancel();
    final query = _controller.text.trim();
    final generation = ++_generation;
    if (query.isEmpty) {
      setState(() {
        _results = const [];
        _searchedFor = null;
      });
      return;
    }
    List<String> results;
    try {
      results = await rust_messages.searchMessages(
        groupId: widget.groupId,
        query: query,
        nowMs: clock.now().millisecondsSinceEpoch,
        transaction: currentDatabaseSession(),
      );
    } catch (e, stackTrace) {
      Log.error('Searching the chat failed', error: e, stackTrace: stackTrace);
      results = const [];
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _results = results;
      _current = 0;
      _searchedFor = query;
    });
    if (results.isNotEmpty) unawaited(widget.onShowMessage(results.first));
  }

  /// Moves [step] matches on: 1 is an older message, -1 a newer one.
  void _step(int step) {
    final next = _current + step;
    if (next < 0 || next >= _results.length) return;
    setState(() => _current = next);
    unawaited(widget.onShowMessage(_results[next]));
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    // The composer's padding, so the field sits where the input pill was.
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
      child: BackdropGroup(
        child: Row(
          children: [
            Semantics(
              button: true,
              label: lang.chatSearchClose,
              child: GestureDetector(
                onTap: widget.onClose,
                child: GlassPress(
                  child: GlassCircle(
                    icon: FaIcon(
                      FontAwesomeIcons.xmark,
                      size: 18,
                      color: context.color.onSurface,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: _buildField(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildField(BuildContext context) {
    final colors = context.color;
    final hasQuery = _controller.text.trim().isNotEmpty;
    final searched = hasQuery && _searchedFor != null;
    return SizedBox(
      height: _controlSize,
      child: Stack(
        children: [
          const Positioned.fill(
            child: FrostedBackground(radius: _controlSize / 2),
          ),
          // Fills the pill, so its contents sit in the middle of its height.
          Positioned.fill(
            child: Row(
              children: [
                const SizedBox(width: 16),
                FaIcon(
                  FontAwesomeIcons.magnifyingGlass,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    textInputAction: TextInputAction.search,
                    cursorColor: colors.onSurface,
                    onChanged: _onChanged,
                    onSubmitted: (_) {
                      if (_pending?.isActive ?? false) unawaited(_search());
                    },
                    onTapOutside: unfocusOnTapOutside,
                    style: const TextStyle(fontSize: 16),
                    decoration: InputDecoration(
                      hintText: context.lang.chatSearchHint,
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                if (searched) ...[
                  const SizedBox(width: 8),
                  Text(
                    _results.isEmpty
                        ? context.lang.chatSearchNoResults
                        : context.lang.chatSearchResultCount(
                            _current + 1,
                            _results.length,
                          ),
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
                if (searched && _results.isNotEmpty) ...[
                  const SizedBox(width: 2),
                  // The list grows upward, so up leads to older messages.
                  _buildArrow(
                    context,
                    icon: FontAwesomeIcons.chevronUp,
                    tooltip: context.lang.chatSearchPrevious,
                    enabled: _current < _results.length - 1,
                    onTap: () => _step(1),
                  ),
                  _buildArrow(
                    context,
                    icon: FontAwesomeIcons.chevronDown,
                    tooltip: context.lang.chatSearchNext,
                    enabled: _current > 0,
                    onTap: () => _step(-1),
                  ),
                  const SizedBox(width: 4),
                ] else
                  const SizedBox(width: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArrow(
    BuildContext context, {
    required FaIconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final colors = context.color;
    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 36,
          height: _controlSize,
          child: Center(
            child: SpringPress(
              swell: 0,
              glow: false,
              enabled: enabled,
              builder: popIcon,
              child: FaIcon(
                icon,
                size: 16,
                color: enabled
                    ? colors.onSurface
                    : colors.onSurface.withAlpha(70),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
