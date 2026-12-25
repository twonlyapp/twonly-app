import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/helpers/viewer_image.dart';
import 'package:twonly/src/visual/views/memories/components/memory_transition_painter.dart';

/// A plain PNG of the given size.
Future<List<int>> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF3366CC),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('twonly-viewer-image-');
  });
  tearDown(() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    directory.deleteSync(recursive: true);
  });

  testWidgets('a damaged image can be repaired and precached again', (
    tester,
  ) async {
    final failures = <Object?>[];
    final subscription = Logger.root.onRecord.listen((record) {
      if (record.error != null) failures.add(record.error);
    });
    addTearDown(subscription.cancel);
    final file = File('${directory.path}/image.png')
      ..writeAsBytesSync([0, 1, 2, 3]);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));

    expect(
      await tester.runAsync(() => precacheViewerImage(file, source: 'test')),
      isFalse,
    );
    expect(tester.takeException(), isNull);
    expect(isViewerImageCached(file), isFalse);
    await tester.pump();

    file.writeAsBytesSync(
      File('assets/images/default_avatar.png').readAsBytesSync(),
    );
    expect(
      await tester.runAsync(() => precacheViewerImage(file, source: 'test')),
      isTrue,
      reason: failures.join('\n'),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(isViewerImageCached(file), isTrue);
  });

  testWidgets('a large image is decoded to fit the screen', (tester) async {
    tester.view
      ..physicalSize = const Size(300, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final file = File('${directory.path}/large.png');
    await tester.runAsync(
      () async => file.writeAsBytesSync(await _png(1200, 900)),
    );

    expect(
      await tester.runAsync(() => precacheViewerImage(file, source: 'test')),
      isTrue,
    );
    await tester.pump();

    final decoded = await tester.runAsync(() async {
      final stream = viewerImageProvider(
        file,
      ).resolve(ImageConfiguration.empty);
      final info = await () {
        late ImageStreamListener listener;
        final completer = Completer<ImageInfo>();
        listener = ImageStreamListener((info, _) {
          stream.removeListener(listener);
          completer.complete(info);
        });
        stream.addListener(listener);
        return completer.future;
      }();
      final size = Size(
        info.image.width.toDouble(),
        info.image.height.toDouble(),
      );
      info.dispose();
      return size;
    });
    // Fits the 300 px wide screen with the image's own aspect ratio.
    expect(decoded, const Size(300, 225));
  });

  testWidgets('the opening flight switches from thumbnail to sharp image', (
    tester,
  ) async {
    final file = File('${directory.path}/memory.png');
    final thumbnail = await tester.runAsync(() async {
      file.writeAsBytesSync(await _png(1200, 1600));
      final codec = await ui.instantiateImageCodec(
        Uint8List.fromList(await _png(30, 40)),
      );
      final frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image);
    });
    final animation = AnimationController(vsync: const TestVSync());
    addTearDown(animation.dispose);

    ui.Image shown() => tester
        .widget<TransitionImage>(find.byType(TransitionImage))
        .imageInfo
        .image;
    // The file is read and decoded for real, outside the test clock.
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MemoryHeroShuttle(
          thumbnail: thumbnail!,
          file: file,
          animation: animation,
          thumbnailFit: BoxFit.cover,
          viewerFit: BoxFit.contain,
        ),
      );
      expect(shown().width, 30);
      await precacheViewerImage(file, source: 'test');
    });
    await tester.pump();
    expect(shown().width, greaterThan(30));

    await tester.pumpWidget(const SizedBox());
    thumbnail!.dispose();
  });
}
