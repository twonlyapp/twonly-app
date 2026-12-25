import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/utils/misc.dart';

/// App bar action that selects every listed contact, or clears them all once
/// every one is selected.
class SelectAllContactsButton extends StatelessWidget {
  const SelectAllContactsButton({
    required this.allSelected,
    required this.onPressed,
    super.key,
  });

  final bool allSelected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      key: const ValueKey('select-all-contacts'),
      onPressed: onPressed,
      child: Text(
        allSelected
            ? context.lang.deselectAllContacts
            : context.lang.selectAllContacts,
      ),
    );
  }
}
