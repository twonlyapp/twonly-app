import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/utils/misc.dart';

void main() {
  test('formats sizes without rounding them up to the next unit', () {
    const sizes = {
      0: '0 Bytes',
      1: '1 Bytes',
      999: '999 Bytes',
      1000: '1 KB',
      999499: '999 KB',
      999999: '1 MB',
      1000000: '1 MB',
      10200000: '10.2 MB',
      999960000: '1 GB',
      1000000000: '1 GB',
      1278000000: '1.3 GB',
      10000000000: '10 GB',
      2000000000000000: '2000 TB',
    };
    for (final MapEntry(key: bytes, value: text) in sizes.entries) {
      expect(formatBytes(bytes, locale: 'en'), text, reason: '$bytes');
    }
  });

  test('uses the decimal separator of the locale', () {
    expect(formatBytes(1278000000, locale: 'de_DE'), '1,3 GB');
    expect(formatBytes(1278000000, locale: 'xx_YY'), '1.3 GB');
  });
}
