import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

/// What the memories view has selected, and what can be done with it. The
/// memories view publishes it while a selection is open, and the home view
/// shows it as a [MemoriesSelectionBar] in place of its navigation bar.
///
/// The callbacks are expected to be method tear-offs, which compare equal,
/// so publishing an unchanged selection does not notify anyone.
@immutable
class MemoriesSelection {
  const MemoriesSelection({
    required this.count,
    required this.areAllSelected,
    required this.areAllFavorite,
    required this.onDone,
    required this.onSelectAll,
    required this.onFavorite,
    required this.onExport,
    required this.onDelete,
    this.onDeleteLocally,
  });

  final int count;
  final bool areAllSelected;
  final bool areAllFavorite;
  final VoidCallback onDone;
  final VoidCallback onSelectAll;
  final VoidCallback onFavorite;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  /// Offered only with the cloud backup on.
  final VoidCallback? onDeleteLocally;

  @override
  bool operator ==(Object other) =>
      other is MemoriesSelection &&
      other.count == count &&
      other.areAllSelected == areAllSelected &&
      other.areAllFavorite == areAllFavorite &&
      other.onDone == onDone &&
      other.onSelectAll == onSelectAll &&
      other.onFavorite == onFavorite &&
      other.onExport == onExport &&
      other.onDelete == onDelete &&
      other.onDeleteLocally == onDeleteLocally;

  @override
  int get hashCode => Object.hash(
    count,
    areAllSelected,
    areAllFavorite,
    onDone,
    onSelectAll,
    onFavorite,
    onExport,
    onDelete,
    onDeleteLocally,
  );
}

class MemoriesSelectionBar extends StatelessWidget {
  const MemoriesSelectionBar({required this.selection, super.key});

  final MemoriesSelection selection;

  @override
  Widget build(BuildContext context) {
    final onDeleteLocally = selection.onDeleteLocally;
    return HomeSelectionBar(
      onBack: selection.onDone,
      backLabel: context.lang.back,
      actions: [
        HomeSelectionAction(
          icon: selection.areAllSelected ? MyIcons.deselect : MyIcons.selectAll,
          label: selection.areAllSelected
              ? context.lang.memoriesMenuDeselectAll
              : context.lang.memoriesMenuSelectAll,
          onPressed: selection.onSelectAll,
        ),
        HomeSelectionAction(
          icon: selection.areAllFavorite
              ? MyIcons.favorite
              : MyIcons.favoriteBorder,
          label: context.lang.memoriesMenuFavorite,
          onPressed: selection.onFavorite,
        ),
        HomeSelectionAction(
          icon: MyIcons.fileDownloadOutlined,
          label: context.lang.memoriesMenuExport,
          onPressed: selection.onExport,
        ),
        if (onDeleteLocally != null)
          HomeSelectionAction(
            icon: MyIcons.phonelinkEraseOutlined,
            label: context.lang.memoriesMenuDeleteLocal,
            onPressed: onDeleteLocally,
          ),
        HomeSelectionAction(
          icon: MyIcons.deleteOutline,
          label: context.lang.delete,
          onPressed: selection.onDelete,
          destructive: true,
        ),
      ],
    );
  }
}
