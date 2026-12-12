import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/src/model/own_story_status.dart';
import 'package:twonly/src/visual/components/own_story_status.comp.dart';
import 'package:twonly/src/visual/components/reactions_builder.comp.dart';
import 'package:twonly/src/visual/elements/my_icon_button.element.dart';
import 'package:twonly/src/visual/views/chats/media_viewer_components/story_viewers.bottom_sheet.dart';

/// What the media viewer offers under one of the user's own story items: how
/// far it got (uploading, received by how many, seen by how many), the
/// reactions to it, saving it to the memories and taking it down early.
class OwnStoryBottomBar extends StatelessWidget {
  const OwnStoryBottomBar({
    required this.mediaFile,
    required this.onDeleted,
    this.onSave,
    this.saving = false,
    this.saved = false,
    super.key,
  });

  final MediaFile? mediaFile;

  /// Saves the item to the memories; without it there is no save button.
  final VoidCallback? onSave;

  /// Whether a save started by [onSave] is still running.
  final bool saving;

  /// Whether [onSave] finished for the item on screen.
  final bool saved;

  /// Called once the item is gone, so the viewer can move on.
  final Future<void> Function() onDeleted;

  Future<void> _delete(BuildContext context, MediaFile media) async {
    if (await confirmAndDeleteStoryItem(context, media)) await onDeleted();
  }

  @override
  Widget build(BuildContext context) {
    final media = mediaFile;
    if (media == null) return const SizedBox(height: 55);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        OwnStoryStatusBuilder(
          mediaFile: media,
          builder: (context, status, viewers) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Where the upload is; once the server has the item, only
              // developers still see how many received it.
              if (showOwnStoryStatus(status)) ...[
                MyIconButton(
                  variant: MyIconButtonVariant.secondary,
                  onPressed: () => showStoryViewers(context, media),
                  icon: Semantics(
                    label: ownStoryStatusText(context, status),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          OwnStoryStatusIcon(status, size: 16),
                          if (status.phase == OwnStoryPhase.sent &&
                              status.recipients > 0) ...[
                            const SizedBox(width: 6),
                            Text('${status.received}/${status.recipients}'),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              MyIconButton(
                variant: MyIconButtonVariant.secondary,
                // The item stays on screen behind the list, so showing it
                // again only needs the list to close, which it does itself.
                onPressed: () => showStoryViewers(context, media),
                icon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const FaIcon(FontAwesomeIcons.eye, size: 18),
                    const SizedBox(width: 8),
                    Text('${status.opened}'),
                  ],
                ),
              ),
              // Reactions stay with the story rather than going to the
              // chats, so this is where they show; the list says who.
              ReactionsBuilder(
                messageIds: [
                  for (final viewer in viewers) viewer.message.messageId,
                ],
                builder: (context, reactions) {
                  final received = [
                    for (final reaction in reactions)
                      if (reaction.senderId != null) reaction,
                  ];
                  if (received.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(start: 10),
                    child: MyIconButton(
                      key: const ValueKey('own-story-reactions'),
                      variant: MyIconButtonVariant.secondary,
                      onPressed: () => showStoryViewers(context, media),
                      icon: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${reactionEmojisByCount(received).take(2).join()}'
                          ' ${received.length}',
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        if (onSave != null) ...[
          MyIconButton(
            key: const ValueKey('own-story-save'),
            variant: MyIconButtonVariant.secondary,
            onPressed: saving ? null : onSave,
            icon: saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  )
                : saved
                ? const Icon(Icons.check)
                : const FaIcon(FontAwesomeIcons.floppyDisk, size: 20),
          ),
          const SizedBox(width: 10),
        ],
        MyIconButton(
          variant: MyIconButtonVariant.secondary,
          onPressed: () => _delete(context, media),
          icon: const FaIcon(FontAwesomeIcons.trash, size: 18),
        ),
      ],
    );
  }
}
