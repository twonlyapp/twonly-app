import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:twonly/globals.dart';
import 'package:twonly/src/services/cache_cleanup.service.dart';

const _uuid = '0b0e3c52-6a57-4a0c-9d5f-0e6a3f6c1d11';

void main() {
  late Directory root;

  File write(String path, {Duration age = Duration.zero}) {
    final file = File(p.join(root.path, path))
      ..createSync(recursive: true)
      ..writeAsStringSync('content');
    return file..setLastModifiedSync(DateTime.now().subtract(age));
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('cache_cleanup_test');
    AppEnvironment.initTesting(
      customCacheDir: p.join(root.path, 'cache'),
      customSupportDir: p.join(root.path, 'files'),
    );
    Directory(AppEnvironment.cacheDir).createSync();
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('discards the copies of the picker and of shares', () async {
    final picked = write('cache/$_uuid/holiday.jpg');
    final shared = write('cache/shared_media/holiday.mp4');

    await CacheCleanupService.discardCopy(picked.path);
    await CacheCleanupService.discardCopy(shared.path);

    expect(picked.parent.existsSync(), isFalse);
    expect(shared.existsSync(), isFalse);
  });

  test('never discards a file that is not such a copy', () async {
    final files = [
      write('files/mediafiles/stored/$_uuid.webp'),
      write('files/mediafiles/tmp/$_uuid.webp'),
      write('files/$_uuid/holiday.jpg'),
      write('storage/DCIM/shared_media/holiday.jpg'),
      write('cache/faq.json'),
      write('cache/other/holiday.jpg'),
    ];
    final link = Link(p.join(root.path, 'cache/shared_media/link.webp'))
      ..createSync(files.first.path, recursive: true);

    for (final file in files) {
      await CacheCleanupService.discardCopy(file.path);
    }
    await CacheCleanupService.discardCopy(link.path);
    await CacheCleanupService.discardCopy(
      '${root.path}/cache/shared_media/../../files/mediafiles/stored/'
      '$_uuid.webp',
    );
    await CacheCleanupService.discardCopy('${root.path}/cache/missing.jpg');

    for (final file in files) {
      expect(file.existsSync(), isTrue, reason: file.path);
    }
  });

  test('removes only old leftovers with a known name', () async {
    const old = Duration(days: 2);
    final leftovers = [
      for (final name in [
        'CAP123456789.jpg',
        'REC123456789.mp4',
        'recording.m4a',
        'recording-1767225600000000.m4a',
        'archive.bin',
        'twonly_copy.sqlite',
        'twonly_copy.sqlite-wal',
        'sticker-$_uuid.png',
        'sticker-source-1700000000000000.png',
        'video_output_1700000000000_1.mp4',
        'shared_media/holiday.mp4',
        'share_plus/twonly_copy.sqlite',
        'gallery_import/abc',
      ])
        write('cache/$name', age: old),
    ];
    final kept = [
      write('cache/REC987654321.mp4'),
      write('cache/shared_media/new.jpg'),
      write('cache/$_uuid/new.jpg'),
      for (final name in [
        'faq.json',
        'stickers.json',
        'backup.lock',
        'custom_cached_image_abc',
        'holiday.jpg',
        'other/archive.bin',
      ])
        write('cache/$name', age: old),
      write('files/mediafiles/stored/$_uuid.webp', age: old),
      write('files/archive.bin', age: old),
    ];

    await CacheCleanupService.removeLeftovers();

    for (final file in leftovers) {
      expect(file.existsSync(), isFalse, reason: file.path);
    }
    for (final file in kept) {
      expect(file.existsSync(), isTrue, reason: file.path);
    }

    await CacheCleanupService.removeLeftovers(
      now: DateTime.now().add(const Duration(days: 2)),
    );
    expect(Directory('${root.path}/cache/$_uuid').existsSync(), isFalse);
    expect(File('${root.path}/cache/faq.json').existsSync(), isTrue);
  });

  test('works without a cache directory', () async {
    Directory(AppEnvironment.cacheDir).deleteSync();
    await CacheCleanupService.removeLeftovers();
  });
}
