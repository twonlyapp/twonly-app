import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/release_notes.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

const releaseNotes060Version = '0.6.0';

ReleaseNotesData releaseNotes060(BuildContext context) {
  final lang = context.lang;
  return ReleaseNotesData(
    version: releaseNotes060Version,
    title: lang.releaseNotesTitle,
    introduction: lang.releaseNotesIntroduction,
    additionalChangesTitle: lang.releaseNotesAlsoImproved,
    closeLabel: lang.close,
    features: [
      ReleaseNoteFeature(
        icon: const MyIcon(MyIcons.stickyNote),
        title: lang.releaseNotesStickers,
        description: lang.releaseNotesStickersDescription,
      ),
      ReleaseNoteFeature(
        icon: const MyIcon(MyIcons.gridViewRounded),
        title: lang.releaseNotesWidgets,
        description: lang.releaseNotesWidgetsDescription,
      ),
      ReleaseNoteFeature(
        icon: const MyIcon(MyIcons.playCircleOutline),
        title: lang.releaseNotesStories,
        description: lang.releaseNotesStoriesDescription,
      ),
      ReleaseNoteFeature(
        icon: const MyIcon(MyIcons.gamepad),
        title: lang.releaseNotesMiniGames,
        description: lang.releaseNotesMiniGamesDescription,
      ),
      ReleaseNoteFeature(
        icon: const MyIcon(MyIcons.mapPin),
        title: lang.releaseNotesMemoriesMap,
        description: lang.releaseNotesMemoriesMapDescription,
      ),
    ],
    additionalChanges: [
      lang.releaseNotesReliableMessages,
      lang.releaseNotesImprovedUi,
      lang.releaseNotesCustomAvatars,
      lang.releaseNotesArabic,
    ],
  );
}
