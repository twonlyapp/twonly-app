import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:twonly/core/bridge/database/contacts.dart' as rust_contacts;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';

/// Explains a contact's twonly Score, with the score itself and its rank
/// among the user's contacts and the user up front.
Future<void> showTwonlyScoreSheet(BuildContext context, Contact contact) {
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
    builder: (_) => _TwonlyScoreSheet(contact: contact),
  );
}

class _TwonlyScoreSheet extends StatefulWidget {
  const _TwonlyScoreSheet({required this.contact});

  final Contact contact;

  @override
  State<_TwonlyScoreSheet> createState() => _TwonlyScoreSheetState();
}

class _TwonlyScoreSheetState extends State<_TwonlyScoreSheet> {
  late final int _score = widget.contact.twonlyScore ?? 0;
  late final Future<int?> _rank = _loadRank();

  /// Ranks the score among every accepted contact that shares one, plus the
  /// user's own score, which is the same sum of media the contacts receive.
  Future<int?> _loadRank() async {
    try {
      final contacts = await rust_contacts.listContacts(
        input: ContactQuery(
          filter: ContactFilter.accepted,
          ids: Int64List(0),
        ),
        transaction: currentDatabaseSession(),
      );
      final ownScore = await watchRustDatabase(
        (control) => rust_groups.watchGroupsTotalMedia(control: control),
      ).first;

      final scores = [
        ownScore,
        for (final contact in contacts)
          if (contact.userId != widget.contact.userId &&
              (contact.twonlyScore ?? 0) > 0)
            contact.twonlyScore!,
      ];
      return 1 + scores.where((score) => score > _score).length;
    } catch (error, stackTrace) {
      Log.warn('Could not rank the twonly Score.', error, stackTrace);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final colors = context.color;
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 120,
              child: EmojiAnimationComp(emoji: '🏆'),
            ),
            const SizedBox(height: 16),
            IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: _Stat(
                      value: '$_score',
                      label: lang.publicProfileTwonlyScore,
                    ),
                  ),
                  VerticalDivider(
                    width: 32,
                    thickness: 1,
                    indent: 6,
                    endIndent: 6,
                    color: colors.outlineVariant,
                  ),
                  Expanded(
                    child: FutureBuilder<int?>(
                      future: _rank,
                      builder: (context, snapshot) {
                        final rank = snapshot.data;
                        return _Stat(
                          value: rank == null ? '–' : '#$rank',
                          // A blank label keeps the row's height while loading.
                          label: rank == null
                              ? ' '
                              : lang.twonlyScoreRankLabel,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text(
              '${lang.contactTwonlyScoreDescription} '
              '${lang.twonlyScoreRankHint}',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: MyButton(
                variant: MyButtonVariant.secondaryMiddle,
                onPressed: () => Navigator.pop(context),
                child: Text(lang.ok),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(
          value,
          textAlign: TextAlign.center,
          style: textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: context.color.onSurface,
            height: 1,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          textAlign: TextAlign.center,
          style: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: context.color.primary,
          ),
        ),
      ],
    );
  }
}
