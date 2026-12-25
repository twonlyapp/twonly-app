import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/elements/better_list_title.element.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';
import 'package:twonly/src/visual/elements/reactive_tap_feedback.element.dart';

class AvatarPreferenceTile extends StatelessWidget {
  const AvatarPreferenceTile({required this.contact, super.key});
  final Contact contact;

  @override
  Widget build(BuildContext context) {
    if (contact.avatarSvgCompressed == null ||
        contact.avatarSvgCompressed!.isEmpty) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<bool>(
      stream: watchRustDatabase(
        (control) => rust_contacts.watchContactPhoto(
          id: contact.userId,
          control: control,
        ),
      ),
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        final preferPhoto = contact.preferPhotoAvatar ?? true;
        return BetterListTile(
          icon: MyIcons.accountCircleFilled,
          text: context.lang.contactAvatarTitle,
          onTap: () async {
            final selected = await showModalBottomSheet<bool>(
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
              builder: (_) => _AvatarPreferenceSheet(
                contactId: contact.userId,
                preferPhoto: preferPhoto,
              ),
            );
            if (selected == null || selected == preferPhoto) return;
            await rust_contacts.updateContact(
              id: contact.userId,
              patch: ContactPatch(
                preferPhotoAvatar: NullableInt(
                  value: databaseNullableFlag(selected),
                ),
              ),
              transaction: currentDatabaseSession(),
            );
          },
        );
      },
    );
  }
}

/// Shows both avatars of a contact side by side. Pops with `true` for the
/// personal (photo) avatar, `false` for the public one, or null on cancel.
class _AvatarPreferenceSheet extends StatefulWidget {
  const _AvatarPreferenceSheet({
    required this.contactId,
    required this.preferPhoto,
  });

  final int contactId;
  final bool preferPhoto;

  @override
  State<_AvatarPreferenceSheet> createState() => _AvatarPreferenceSheetState();
}

class _AvatarPreferenceSheetState extends State<_AvatarPreferenceSheet> {
  late bool _photo = widget.preferPhoto;

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              lang.contactAvatarTitle,
              textAlign: TextAlign.center,
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final photo in [true, false]) ...[
                  if (!photo) const SizedBox(width: 16),
                  Expanded(
                    child: _AvatarOption(
                      contactId: widget.contactId,
                      photo: photo,
                      label: photo
                          ? lang.customAvatarPhotoTab
                          : lang.customAvatarSvgTab,
                      selected: _photo == photo,
                      onTap: () => setState(() => _photo = photo),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 24),
            OverflowBar(
              alignment: MainAxisAlignment.center,
              spacing: 12,
              overflowSpacing: 8,
              overflowAlignment: OverflowBarAlignment.center,
              children: [
                MyButton(
                  variant: MyButtonVariant.secondaryMiddle,
                  onPressed: () => Navigator.pop(context),
                  child: Text(lang.cancel),
                ),
                MyButton(
                  variant: MyButtonVariant.primaryMiddle,
                  onPressed: () => Navigator.pop(context, _photo),
                  child: Text(lang.save),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AvatarOption extends StatefulWidget {
  const _AvatarOption({
    required this.contactId,
    required this.photo,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final int contactId;
  final bool photo;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_AvatarOption> createState() => _AvatarOptionState();
}

class _AvatarOptionState extends State<_AvatarOption> {
  late final Future<String?> _path = _load();

  Future<String?> _load() async {
    try {
      return await RustApi.contactAvatarVariantPath(
        contactId: widget.contactId,
        photo: widget.photo,
      );
    } catch (error, stackTrace) {
      Log.warn('Could not load the avatar preview.', error, stackTrace);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.color;
    final selected = widget.selected;

    return ReactiveTapFeedback(
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.12)
              : colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? colors.primary
                : colors.outlineVariant.withValues(alpha: 0.6),
            width: 2,
          ),
        ),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox.square(
                dimension: 96,
                child: FutureBuilder<String?>(
                  future: _path,
                  builder: (context, snapshot) {
                    final path = snapshot.data;
                    if (path == null) {
                      return ColoredBox(
                        color: colors.surfaceContainerHigh,
                      );
                    }
                    return Image.file(
                      File(path),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              widget.label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                color: selected ? colors.onSurface : colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
