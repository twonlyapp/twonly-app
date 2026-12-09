import 'package:clock/clock.dart';
import 'package:twonly/core/bridge/database/messages.dart' as rust_messages;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/src/model/database_snapshots.dart';
import 'package:twonly/src/utils/database/session.dart';

/// The story rows the user sent for [items], in the order of [items]. Items
/// whose row is gone are left out.
Future<List<StoredMessage>> ownStoryMessages(List<OwnStoryItem> items) async {
  if (items.isEmpty) return const [];
  final rows = await rust_messages.listMessages(
    input: MessageQuery(
      filter: MessageFilter.mediaIds,
      ids: items.map((item) => item.mediaFile.mediaId).toList(),
      nowMs: clock.now().millisecondsSinceEpoch,
    ),
    transaction: currentDatabaseSession(),
  );
  final byMediaId = <String, StoredMessage>{};
  for (final row in rows) {
    if (row.isStory && row.senderId == null && row.mediaId != null) {
      byMediaId.putIfAbsent(row.mediaId!, () => row);
    }
  }
  return [for (final item in items) ?byMediaId[item.mediaFile.mediaId]];
}
