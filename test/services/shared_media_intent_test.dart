import 'dart:async';
import 'dart:io';

import 'package:flutter_sharing_intent/model/sharing_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/services/intent/share_intent.service.dart';

void main() {
  late Level previousLogLevel;
  late StreamSubscription<LogRecord> subscription;
  late List<LogRecord> records;

  setUp(() {
    previousLogLevel = Logger.root.level;
    Logger.root.level = Level.ALL;
    records = [];
    subscription = Logger.root.onRecord.listen(records.add);
  });

  tearDown(() async {
    Logger.root.level = previousLogLevel;
    await subscription.cancel();
  });

  for (final (description, value) in [
    ('null', null),
    ('empty', ''),
    ('whitespace', ' \t\n'),
  ]) {
    test('skips $description shared values without reporting errors', () {
      final share = pickIncomingShare([
        for (final type in [
          SharedMediaType.URL,
          SharedMediaType.IMAGE,
          SharedMediaType.VIDEO,
        ])
          SharedFile(value: value, type: type),
        SharedFile(value: '/shared/photo.jpg', type: SharedMediaType.IMAGE),
        SharedFile(value: '/shared/video.mp4', type: SharedMediaType.VIDEO),
      ]);

      expect(share, const IncomingMedia('/shared/photo.jpg', MediaType.image));
      expect(
        records.where((record) => record.level >= Level.SEVERE),
        isEmpty,
      );
      expect(
        records.where((record) => record.level == Level.WARNING),
        hasLength(3),
      );
    });
  }

  test('recognizes gifs and videos', () {
    expect(
      pickIncomingShare([
        SharedFile(value: '/shared/Funny.GIF', type: SharedMediaType.IMAGE),
      ]),
      const IncomingMedia('/shared/Funny.GIF', MediaType.gif),
    );
    expect(
      pickIncomingShare([
        SharedFile(value: '/shared/clip.mov', type: SharedMediaType.VIDEO),
      ]),
      const IncomingMedia('/shared/clip.mov', MediaType.video),
    );
  });

  test('opens pictures that iOS reports as files', () {
    expect(
      pickIncomingShare([
        SharedFile(
          value: '/shared/scan.heic',
          type: SharedMediaType.FILE,
          mimeType: 'image/heic',
        ),
      ]),
      const IncomingMedia('/shared/scan.heic', MediaType.image),
    );
    expect(
      pickIncomingShare([
        SharedFile(
          value: '/shared/doc.pdf',
          type: SharedMediaType.FILE,
          mimeType: 'application/pdf',
        ),
      ]),
      isNull,
    );
  });

  test('turns file URLs into paths', () {
    expect(
      pickIncomingShare([
        SharedFile(
          value: 'file:///shared/My%20Photo.jpg',
          type: SharedMediaType.IMAGE,
        ),
      ]),
      const IncomingMedia('/shared/My Photo.jpg', MediaType.image),
    );
  });

  test('prefers media over a link in the same share', () {
    expect(
      pickIncomingShare([
        SharedFile(value: 'https://example.com', type: SharedMediaType.URL),
        SharedFile(value: '/shared/photo.jpg', type: SharedMediaType.IMAGE),
      ]),
      const IncomingMedia('/shared/photo.jpg', MediaType.image),
    );
  });

  test('finds the link after a title shared as text', () {
    expect(
      pickIncomingShare([
        SharedFile(value: 'An article title', type: SharedMediaType.TEXT),
        SharedFile(
          value: 'https://example.com/article',
          type: SharedMediaType.URL,
        ),
      ]),
      IncomingLink(Uri.parse('https://example.com/article')),
    );
  });

  test('finds links inside shared text', () {
    IncomingShare? fromText(String text) => pickIncomingShare([
      SharedFile(value: text, type: SharedMediaType.TEXT),
    ]);

    expect(
      fromText('Look at this: https://example.com/a?b=c.'),
      IncomingLink(Uri.parse('https://example.com/a?b=c')),
    );
    expect(
      fromText('(see https://en.wikipedia.org/wiki/Foo_(bar))'),
      IncomingLink(Uri.parse('https://en.wikipedia.org/wiki/Foo_(bar)')),
    );
    expect(
      fromText('HTTPS://Example.com/x'),
      IncomingLink(Uri.parse('HTTPS://Example.com/x')),
    );
    expect(fromText('no link in here'), isNull);
  });

  test('ignores links that are not web links', () {
    expect(
      pickIncomingShare([
        SharedFile(value: 'file:///tmp/a.txt', type: SharedMediaType.URL),
        SharedFile(value: 'mailto:a@example.com', type: SharedMediaType.URL),
      ]),
      isNull,
    );
  });

  test('finds shared files whose path is still percent-encoded', () {
    final directory = Directory.systemTemp.createTempSync('shared');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/My Photo.jpg')..writeAsStringSync('');

    expect(existingSharedFile(file.path)?.path, file.path);
    expect(
      existingSharedFile('${directory.path}/My%20Photo.jpg')?.path,
      file.path,
    );
    expect(existingSharedFile('${directory.path}/missing.jpg'), isNull);
  });
}
