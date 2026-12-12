import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography_flutter_plus/cryptography_flutter_plus.dart';
import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';
import 'package:http/http.dart' as http;
import 'package:twonly/core/bridge/database/mediafiles.dart' as rust_mediafiles;
import 'package:twonly/core/bridge/wrapper/key_manager.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart'
    as db_mediafiles;
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/backup.pb.dart';
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/memories/memory_importer.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/mutex.dart';

class MemoriesBackupProgress {
  MemoriesBackupProgress({
    required this.totalPending,
    required this.currentUploaded,
    required this.currentUploadProgress,
    this.currentMediaId,
  });

  final int totalPending;
  final int currentUploaded;
  final double currentUploadProgress;
  final String? currentMediaId;
}

class ProgressMultipartRequest extends http.MultipartRequest {
  ProgressMultipartRequest(super.method, super.url, {this.onProgress});

  final void Function(int bytes, int totalBytes)? onProgress;

  @override
  http.ByteStream finalize() {
    final byteStream = super.finalize();
    if (onProgress == null) return byteStream;

    final total = contentLength;
    var bytes = 0;

    final transformer = StreamTransformer<List<int>, List<int>>.fromHandlers(
      handleData: (data, sink) {
        bytes += data.length;
        onProgress!(bytes, total);
        sink.add(data);
      },
    );

    return http.ByteStream(byteStream.transform(transformer));
  }
}

/// ChaCha20 for the cloud copies, kept off the platform main thread.
///
/// The plugin's Android side runs the cipher inline in `onMethodCall`, which
/// Flutter dispatches on the main thread, for every payload from 2 KB up to
/// 20 MB — every thumbnail and every photo. One multi-megabyte media file holds
/// that thread long enough for Android to offer to close the app, and the
/// gallery starts one of these per tile it builds. This runs anything above
/// 10 KB in a background isolate instead, with no upper bound: past the
/// default one a video would fall back to the calling isolate and freeze the
/// UI instead of the platform thread.
enum _BackupResult { uploaded, failed, overLimit }

Chacha20 _mediaCipher() => BackgroundChacha.poly1305Aead(
  channelPolicy: const CryptographyChannelPolicy(
    minLength: 10 * 1000,
    maxLength: null,
  ),
);

class MemoriesCloudService {
  static final Map<String, Mutex> _fileMutexes = {};

  // Matches Rust's THUMBNAIL_MAX_BYTES and the server's thumbnail allowance.
  // The POST policy reserves another 100 KB for encryption and upload overhead.
  static const _maxThumbnailBytes = 300000;

  // Encrypted response limits, including the server's 100 KB upload allowance.
  // Keep in sync with memory_importer.rs and the largest single-media plan cap.
  static const _maxThumbnailPayloadBytes = 400000;
  static const int _maxFullMediaPayloadBytes = 100000000 + 100000;

  /// Cloud transfers allowed to run at once. Every gallery tile without a local
  /// file asks for one as it scrolls into view and nothing cancels the request
  /// when it scrolls back out, so without a ceiling a fast scroll leaves
  /// hundreds of downloads in flight, each holding its whole payload in memory.
  static const _maxConcurrentTransfers = 3;
  static var _activeTransfers = 0;
  static final Queue<Completer<void>> _waitingTransfers = Queue();

  static Future<T> _transferSlot<T>(Future<T> Function() transfer) async {
    if (_activeTransfers >= _maxConcurrentTransfers) {
      final waiting = Completer<void>();
      _waitingTransfers.add(waiting);
      await waiting.future;
    } else {
      _activeTransfers++;
    }
    try {
      return await transfer();
    } finally {
      if (_waitingTransfers.isEmpty) {
        _activeTransfers--;
      } else {
        _waitingTransfers.removeFirst().complete();
      }
    }
  }

  Timer? _timer;
  bool _isProcessing = false;
  bool get isProcessing => _isProcessing;

  final _progressController =
      StreamController<MemoriesBackupProgress?>.broadcast();
  Stream<MemoriesBackupProgress?> get progressStream =>
      _progressController.stream;

  MemoriesBackupProgress? _currentProgress;
  MemoriesBackupProgress? get currentProgress => _currentProgress;

  /// Whether the last run had an upload refused for the plan's storage limit.
  /// Usage alone misses this: a file that does not fit is refused while the
  /// account is still below its limit.
  final limitReached = ValueNotifier<bool>(false);

  void init() {
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      checkUploads();
    });
    // Run immediately
    Future.delayed(const Duration(seconds: 10), checkUploads);
  }

  void dispose() {
    _timer?.cancel();
    _progressController.close();
    limitReached.dispose();
  }

  void _updateProgress({
    required int totalPending,
    required int currentUploaded,
    required double currentUploadProgress,
    String? currentMediaId,
  }) {
    _currentProgress = MemoriesBackupProgress(
      totalPending: totalPending,
      currentUploaded: currentUploaded,
      currentUploadProgress: currentUploadProgress,
      currentMediaId: currentMediaId,
    );
    _progressController.add(_currentProgress);
  }

  Future<void> checkUploads() async {
    if (_isProcessing || !userService.currentUser.isCloudBackupEnabled) return;
    // Claim the worker before the first await so simultaneous saves cannot
    // start duplicate uploads of the same queue.
    _isProcessing = true;

    try {
      // Timers and local saves can run while the connection is still coming up.
      if (await RustApi.connectionState() != ApiConnectionState.authenticated) {
        return;
      }
      // Memories added by an importer page on a computer.
      unawaited(MemoryImporterService.reconcile());
      final memories = await rust_mediafiles.listMediaFiles(
        input: const db_mediafiles.MediaQuery(
          filter: db_mediafiles.MediaFilter.memoriesToBackup,
        ),
        transaction: currentDatabaseSession(),
      );
      if (memories.isEmpty) {
        limitReached.value = false;
        return;
      }

      final total = memories.length;
      var uploaded = 0;
      var overLimit = false;

      _updateProgress(
        totalPending: total,
        currentUploaded: uploaded,
        currentUploadProgress: 0,
      );

      for (final mediaFile in memories) {
        _updateProgress(
          totalPending: total,
          currentUploaded: uploaded,
          currentUploadProgress: 0,
          currentMediaId: mediaFile.mediaId,
        );

        final result = await _backupMemory(mediaFile, (progress) {
          _updateProgress(
            totalPending: total,
            currentUploaded: uploaded,
            currentUploadProgress: progress,
            currentMediaId: mediaFile.mediaId,
          );
        });

        if (result == _BackupResult.uploaded) {
          uploaded++;
        } else if (result == _BackupResult.overLimit) {
          overLimit = true;
          limitReached.value = true;
        }

        _updateProgress(
          totalPending: total,
          currentUploaded: uploaded,
          currentUploadProgress: 0,
        );
      }
      limitReached.value = overLimit;
    } catch (e) {
      if (isBackgroundCancellation(e)) {
        // The queue is durable and the periodic worker tries again on resume.
        Log.info('Memory uploads deferred until the app resumes');
      } else {
        Log.error('Error in MemoriesCloudService.checkUploads: $e');
      }
    } finally {
      _currentProgress = null;
      _isProcessing = false;
      _progressController.add(null);
    }
  }

  static Future<bool> downloadFromCloud(
    MediaFileService media, {
    required bool isThumbnail,
  }) async {
    final mediaId = media.mediaFile.mediaId;
    final mutex = _fileMutexes.putIfAbsent(mediaId, Mutex.new);

    final downloaded = await _downloadFromCloud(
      media,
      mediaId: mediaId,
      mutex: mutex,
      isThumbnail: isThumbnail,
    );

    // A restored library has no previews and, for memories that were never
    // hashed before the backup, no blurhash either. Rust derives it from the
    // preview that just arrived, so the next backup carries it.
    if (downloaded && isThumbnail && media.mediaFile.blurhash == null) {
      try {
        await media.createThumbnail();
      } catch (error, stackTrace) {
        Log.warn('Could not hash the downloaded thumbnail', error, stackTrace);
      }
    }

    return downloaded;
  }

  static Future<bool> _downloadFromCloud(
    MediaFileService media, {
    required String mediaId,
    required Mutex mutex,
    required bool isThumbnail,
  }) {
    return mutex.protect(() async {
      final targetPath = isThumbnail ? media.thumbnailPath : media.storedPath;

      if (targetPath.existsSync() && targetPath.lengthSync() > 0) {
        return true;
      }

      return _transferSlot(() async {
        String? downloadUrl;
        try {
          downloadUrl = await RustApi.getMemoriesUrl(
            mediaId: mediaId,
            thumbnail: isThumbnail,
          );
        } catch (_) {}
        if (downloadUrl == null || downloadUrl.isEmpty) return false;

        final client = http.Client();
        try {
          final response = await client.send(
            http.Request('GET', Uri.parse(downloadUrl)),
          );

          if (response.statusCode == 200) {
            final maxBytes = isThumbnail
                ? _maxThumbnailPayloadBytes
                : _maxFullMediaPayloadBytes;
            if ((response.contentLength ?? 0) > maxBytes) {
              throw StateError('Cloud media response exceeds $maxBytes bytes');
            }
            final payload = BytesBuilder(copy: false);
            await for (final chunk in response.stream) {
              // Check actual bytes even when Content-Length is absent or wrong.
              if (chunk.length > maxBytes - payload.length) {
                throw StateError(
                  'Cloud media response exceeds $maxBytes bytes',
                );
              }
              payload.add(chunk);
            }
            return await _decryptFile(payload.takeBytes(), targetPath);
          } else {
            Log.warn(
              'Failed to download ${isThumbnail ? 'thumbnail' : 'full media'} statuscode ${response.statusCode}',
            );
          }
        } catch (e) {
          Log.warn(e);
        } finally {
          client.close();
        }
        return false;
      });
    });
  }

  Future<_BackupResult> _backupMemory(
    MediaFile mediaFile,
    void Function(double progress) onProgress,
  ) async {
    try {
      final ms = MediaFileService(mediaFile);

      if (!ms.storedPath.existsSync()) return _BackupResult.failed;

      final thumbnail = ms.thumbnailPath;
      if (!mediaFile.hasThumbnail ||
          !thumbnail.existsSync() ||
          thumbnail.lengthSync() == 0 ||
          thumbnail.lengthSync() > _maxThumbnailBytes) {
        await ms.createThumbnail();
      }
      if (thumbnail.existsSync() &&
          thumbnail.lengthSync() > _maxThumbnailBytes) {
        throw StateError(
          'Thumbnail still exceeds $_maxThumbnailBytes bytes after regeneration '
          '(${thumbnail.lengthSync()} bytes)',
        );
      }

      final sizeBytes = ms.storedPath.lengthSync();
      final FrbMemoriesUploadUrls? urls;
      try {
        urls = await RustApi.requestMemoriesUpload(
          size: sizeBytes,
          originalDate: mediaFile.createdAt.millisecondsSinceEpoch ~/ 1000,
          mediaId: mediaFile.mediaId,
        );
      } catch (error, stackTrace) {
        const message = 'Could not get upload URLs for memory';
        if (_expectedUploadFailure(error)) {
          // The row remains queued and the periodic worker retries it.
          Log.warn(message, error, stackTrace);
        } else {
          Log.error(message, error: error, stackTrace: stackTrace);
        }
        return _failure(error);
      }

      await rust_mediafiles.updateMediaFiles(
        id: mediaFile.mediaId,
        patch: MediaFilePatch(cloudState: CloudState.pending.name),
        transaction: currentDatabaseSession(),
      );

      final mediaKey = getRandomUint8List(32);
      final encryptedMediaKey = await RustKeyManager.encryptCloudMediaKey(
        mediaKey: mediaKey,
        addition: 'app',
      );

      // 1. Upload thumbnail if exists
      final thumbUpload = urls.thumbnailUpload;
      if (ms.thumbnailPath.existsSync() && thumbUpload != null) {
        final thumbBytes = await _encryptFile(
          ms.thumbnailPath,
          mediaKey,
          encryptedMediaKey,
        );
        await _uploadToS3(thumbUpload, thumbBytes, (_) {});
      }

      // 2. Upload full media if exists
      final fullUpload = urls.fullUpload;
      if (fullUpload != null) {
        final fullBytes = await _encryptFile(
          ms.storedPath,
          mediaKey,
          encryptedMediaKey,
        );
        await _uploadToS3(fullUpload, fullBytes, onProgress);
      }

      // 3. Confirm upload
      // Preserve the actual transport/API failure for retry classification.
      // rustApiResult reduces timeouts and disconnects to an Unknown code.
      await RustApi.confirmMemoriesUpload(mediaId: mediaFile.mediaId);
      await rust_mediafiles.updateMediaFiles(
        id: mediaFile.mediaId,
        patch: MediaFilePatch(cloudState: CloudState.uploaded.name),
        transaction: currentDatabaseSession(),
      );
      Log.info(
        'Cloud backup complete and confirmed for ${mediaFile.mediaId}',
      );
      return _BackupResult.uploaded;
    } catch (error, stackTrace) {
      const message = 'Error backing up memory';
      if (_expectedUploadFailure(error)) {
        Log.warn(message, error, stackTrace);
      } else {
        Log.error(message, error: error, stackTrace: stackTrace);
      }
      await rust_mediafiles.updateMediaFiles(
        id: mediaFile.mediaId,
        patch: MediaFilePatch(cloudState: CloudState.none.name),
        transaction: currentDatabaseSession(),
      );
      return _failure(error);
    }
  }

  static _BackupResult _failure(Object error) =>
      _apiErrorCode(error) == ErrorCode.PlanLimitReached
      ? _BackupResult.overLimit
      : _BackupResult.failed;

  /// The server's error code carried by a Rust API error, if it is one.
  static ErrorCode? _apiErrorCode(Object error) {
    if (error is! AnyhowException) return null;
    final match = RegExp(r'^API error code (\d+)$').firstMatch(error.message);
    if (match == null) return null;
    return ErrorCode.fromValue(int.parse(match.group(1)!));
  }

  static bool _expectedUploadFailure(Object error) {
    // IOClient wraps socket failures (including connection aborts) in a
    // ClientException. Keep these retryable failures out of error reporting.
    if (error is SocketException ||
        error is TimeoutException ||
        error is http.ClientException) {
      return true;
    }
    // Rust transport failures can race with the authenticated state check.
    if (isConnectionError(error)) return true;
    final code = _apiErrorCode(error);
    return code == ErrorCode.PlanNotAllowed ||
        code == ErrorCode.PlanLimitReached ||
        code == ErrorCode.SessionNotAuthenticated ||
        code == ErrorCode.TooManyRequests;
  }

  Future<void> _uploadToS3(
    FrbPresignedPost presignedPost,
    Uint8List encryptedBytes,
    void Function(double progress) onProgress,
  ) async {
    final request = ProgressMultipartRequest(
      'POST',
      Uri.parse(presignedPost.url),
      onProgress: (bytes, total) {
        if (total > 0) {
          onProgress(bytes / total);
        }
      },
    );

    request.fields.addAll(
      Map.fromEntries(presignedPost.fields.map((f) => MapEntry(f.$1, f.$2))),
    );
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        encryptedBytes,
        filename: 'file',
      ),
    );

    final streamedResponse = await request.send();
    final response = await http.Response.fromStream(streamedResponse);
    if (response.statusCode != 200 && response.statusCode != 204) {
      // Request/host IDs and payload sizes differ on every attempt. Retain
      // diagnostics locally and report only the stable status and S3 code.
      Log.warn(
        'S3 upload rejected (${encryptedBytes.length} encrypted bytes): '
        '${response.body}',
      );
      final code = RegExp(
        r'<Code>\s*([A-Za-z][A-Za-z0-9]{0,99})\s*</Code>',
      ).firstMatch(response.body)?.group(1);
      throw Exception(
        'S3 upload failed: ${response.statusCode} (${code ?? 'Unknown'})',
      );
    }
  }

  // Keep the payload in memory until the request finishes. Shared cache paths
  // can be deleted by another upload or evicted while the HTTP stream reads.
  Future<Uint8List> _encryptFile(
    File inputFile,
    Uint8List mediaKey,
    List<int> encryptedMediaKey,
  ) async {
    final dataToEncrypt = await inputFile.readAsBytes();
    final chacha20 = _mediaCipher();
    final nonce = chacha20.newNonce();

    final secretBox = await chacha20.encrypt(
      dataToEncrypt,
      secretKey: SecretKey(mediaKey),
      nonce: nonce,
    );

    final cipherTextWithMac = Uint8List.fromList(
      secretBox.cipherText + secretBox.mac.bytes,
    );

    final payload = CloudMediaBackupEncrypted()
      ..addition = 'app'
      ..encryptedMediaKey = encryptedMediaKey
      ..mediaNonce = nonce
      ..mediaCiphertext = cipherTextWithMac;

    return payload.writeToBuffer();
  }

  static Future<bool> _decryptFile(
    Uint8List encryptedData,
    File outFile,
  ) async {
    try {
      // 2. Parse the protobuf payload FIRST to access the key and addition
      final payload = CloudMediaBackupEncrypted.fromBuffer(encryptedData);

      // 3. Get the media key using the encrypted key and addition from the payload
      final mediaKey = await RustKeyManager.decryptCloudMediaKey(
        encryptedMediaKey: payload.encryptedMediaKey,
        addition: payload.addition,
      );

      // 4. Extract the concatenated ciphertext + MAC, and the nonce
      final nonce = payload.mediaNonce;
      final cipherTextWithMac = payload.mediaCiphertext;

      // 5. Separate the ciphertext and the MAC (Poly1305 MAC is always 16 bytes)
      const macLength = 16;
      final cipherTextLength = cipherTextWithMac.length - macLength;

      final cipherText = cipherTextWithMac.sublist(0, cipherTextLength);
      final macBytes = cipherTextWithMac.sublist(cipherTextLength);

      // 6. Reconstruct the SecretBox
      final secretBox = SecretBox(
        cipherText,
        nonce: nonce,
        mac: Mac(macBytes),
      );

      // 7. Decrypt the data using the newly retrieved media key
      final chacha20 = _mediaCipher();
      final decryptedBytes = await chacha20.decrypt(
        secretBox,
        secretKey: SecretKey(mediaKey),
      );

      await outFile.writeAsBytes(decryptedBytes);
      return true;
    } catch (e) {
      Log.error(e);
      return false;
    }
  }
}

final memoriesCloudService = MemoriesCloudService();
