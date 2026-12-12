import 'dart:math';
import 'dart:typed_data';

/// Generates random (v4) and time-ordered (v7) UUIDs as in RFC 9562.
const uuid = Uuid._();

final _random = Random.secure();

class Uuid {
  const Uuid._();

  /// A random UUID.
  String v4() => _format(_randomBytes(), version: 4);

  /// A UUID that sorts by [utc] (default: now) at millisecond precision,
  /// followed by random bits.
  String v7({DateTime? utc}) {
    final bytes = _randomBytes();
    var ms = (utc ?? DateTime.now()).millisecondsSinceEpoch;
    // The first 48 bits are the Unix time in milliseconds, big-endian.
    for (var i = 5; i >= 0; i--) {
      bytes[i] = ms & 0xFF;
      ms ~/= 256;
    }
    return _format(bytes, version: 7);
  }

  static Uint8List _randomBytes() {
    final bytes = Uint8List(16);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return bytes;
  }

  static String _format(Uint8List bytes, {required int version}) {
    bytes[6] = (bytes[6] & 0x0F) | (version << 4);
    bytes[8] = (bytes[8] & 0x3F) | 0x80; // RFC 9562 variant
    final hex = [
      for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
