import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/reactions.dart' as rust_reactions;
import 'package:twonly/core/database/app/reactions/table.dart';
import 'package:twonly/src/utils/database/database_watch.dart';

/// Builds with the live reactions on [messageIds], newest first. The user's
/// own reactions are those without a sender.
class ReactionsBuilder extends StatefulWidget {
  const ReactionsBuilder({
    required this.messageIds,
    required this.builder,
    super.key,
  });

  final List<String> messageIds;
  final Widget Function(BuildContext context, List<StoredReaction> reactions)
  builder;

  @override
  State<ReactionsBuilder> createState() => _ReactionsBuilderState();
}

class _ReactionsBuilderState extends State<ReactionsBuilder> {
  StreamSubscription<List<StoredReaction>>? _sub;
  List<StoredReaction> _reactions = const [];

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(ReactionsBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!const SetEquality<String>().equals(
      oldWidget.messageIds.toSet(),
      widget.messageIds.toSet(),
    )) {
      _reactions = const [];
      _watch();
    }
  }

  void _watch() {
    unawaited(_sub?.cancel());
    _sub = null;
    if (widget.messageIds.isEmpty) return;
    _sub =
        watchRustDatabase(
          (control) => rust_reactions.watchReactions(
            messages: widget.messageIds,
            control: control,
          ),
        ).listen((reactions) {
          if (mounted) setState(() => _reactions = reactions);
        });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _reactions);
}

/// The distinct emojis in [reactions], most used first and, among equals,
/// the most recent first.
List<String> reactionEmojisByCount(List<StoredReaction> reactions) {
  final counts = <String, int>{};
  for (final reaction in reactions) {
    counts.update(reaction.emoji, (count) => count + 1, ifAbsent: () => 1);
  }
  // Merge sort is stable: equal counts keep their newest-first order.
  final emojis = counts.keys.toList();
  mergeSort(emojis, compare: (a, b) => counts[b]!.compareTo(counts[a]!));
  return emojis;
}
