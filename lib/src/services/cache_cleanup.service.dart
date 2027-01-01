import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:twonly/globals.dart';
import 'package:twonly/src/utils/log.dart';

/// Removes files the app left in its cache directory.
///
/// Only names twonly or its plugins create are touched. Everything else in the
/// cache, and every path outside of it, is left alone: a picked path can be a
/// saved Memory, and Android can hand over the user's own file for a share.
class CacheCleanupService {
  /// Where the sharing plugin copies files on Android, see its
  /// `MyFileDirectory.kt`.
  static const _sharedMedia = 'shared_media';

  /// Long enough that no editor, recording or restore still uses the file.
  static const _maxAge = Duration(hours: 24);

  /// The Android photo picker copies every file into its own directory.
  static final _pickerDirectory = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static final List<RegExp> _leftoverFiles = [
    // Photos and recordings of the camera.
    RegExp(r'^CAP\d+\.jpg$'),
    RegExp(r'^REC\d+\.mp4$'),
    RegExp(r'^recording(-\d+)?\.m4a$'),
    // The downloaded backup, and the database copy of the developer settings.
    RegExp(r'^archive\.bin$'),
    RegExp(r'^twonly_copy\.sqlite(-\w+)?$'),
    RegExp(r'^sticker-[0-9a-f-]{36}\.png$'),
    RegExp(r'^sticker-source-\d+\.png$'),
    // The video editor of older versions.
    RegExp(
      '^(video_output|transcoded|reversed|transition|layer_src|'
      r'prerender_audio|audio_output|stopmotion)_\d{13,}',
    ),
  ];

  /// Directories whose entries are all temporary copies.
  static const _copyDirectories = [
    _sharedMedia,
    'gallery_import',
    'share_plus',
  ];

  /// Deletes the copy a picker or a share made at [path], once its content is
  /// in use elsewhere. Does nothing for a path that is not such a copy.
  static Future<void> discardCopy(String path) async {
    try {
      final file = File(path);
      if (!file.existsSync()) return;
      // Resolved, so neither `..` nor a link can lead out of the cache.
      final cache = await Directory(
        AppEnvironment.cacheDir,
      ).resolveSymbolicLinks();
      final resolved = await file.resolveSymbolicLinks();
      if (!p.isWithin(cache, resolved)) return;
      final parts = p.split(p.relative(resolved, from: cache));
      if (parts.length != 2) return;
      final picked = _pickerDirectory.hasMatch(parts.first);
      if (!picked && parts.first != _sharedMedia) return;
      await File(resolved).delete();
      if (picked) await Directory(p.dirname(resolved)).delete();
    } on FileSystemException catch (error) {
      Log.warn('Could not delete a temporary copy: $error');
    }
  }

  /// Deletes what was left behind, for example because the app was closed
  /// while it recorded or imported something.
  static Future<void> removeLeftovers({
    @visibleForTesting DateTime? now,
  }) async {
    final before = (now ?? DateTime.now()).subtract(_maxAge);
    var removed = 0;
    try {
      final cache = Directory(AppEnvironment.cacheDir);
      if (!cache.existsSync()) return;
      await for (final entry in cache.list(followLinks: false)) {
        final name = p.basename(entry.path);
        if (entry is File) {
          if (!_leftoverFiles.any((pattern) => pattern.hasMatch(name))) {
            continue;
          }
          if (await _deleteIfOld(entry, before)) removed++;
        } else if (entry is Directory) {
          if (_pickerDirectory.hasMatch(name)) {
            if (await _deleteIfOld(entry, before)) removed++;
          } else if (_copyDirectories.contains(name)) {
            await for (final copy in entry.list(followLinks: false)) {
              if (await _deleteIfOld(copy, before)) removed++;
            }
          }
        }
      }
    } on FileSystemException catch (error) {
      Log.warn('Could not clean up the cache: $error');
    }
    if (removed > 0) Log.info('Removed $removed leftovers from the cache.');
  }

  /// A directory is as old as the newest thing in it.
  static Future<bool> _deleteIfOld(
    FileSystemEntity entity,
    DateTime before,
  ) async {
    try {
      if (!(await entity.stat()).modified.isBefore(before)) return false;
      if (entity is Directory) {
        await for (final child in entity.list(
          recursive: true,
          followLinks: false,
        )) {
          if (!(await child.stat()).modified.isBefore(before)) return false;
        }
      }
      await entity.delete(recursive: entity is Directory);
      return true;
    } on FileSystemException catch (error) {
      Log.warn('Could not delete a cache leftover: $error');
      return false;
    }
  }
}
