import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/avatar/avatar_editor.dart';
import 'package:twonly/src/visual/avatar/avatar_options.dart';

void main() {
  testWidgets('reuses the generated preview and refreshes after edits', (
    tester,
  ) async {
    final controller = AvatarEditorController();
    addTearDown(controller.dispose);

    Future<void> pumpPreview() => tester.pumpWidget(
      MaterialApp(home: AvatarPreview(controller: controller)),
    );

    await pumpPreview();
    await tester.pumpAndSettle();
    final initialSvg = controller.preview;

    // A parent rebuild must not regenerate the unchanged avatar SVG.
    await pumpPreview();
    await tester.pumpAndSettle();
    expect(controller.preview, same(initialSvg));

    controller.select(AvatarPart.skin, SkinColors.Black);
    await tester.pumpAndSettle();
    expect(controller.preview, isNot(initialSvg));
    expect(
      tester.widget<SvgPicture>(find.byType(SvgPicture)).bytesLoader,
      SvgStringLoader(controller.preview),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
