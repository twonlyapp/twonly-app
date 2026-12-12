import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/utils/uuid.dart';

final _format = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[47][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  test('v4 has the right version, variant and format', () {
    final id = uuid.v4();
    expect(id, matches(_format));
    expect(id[14], '4');
    expect(uuid.v4(), isNot(id));
  });

  test('v7 starts with the millisecond timestamp', () {
    final time = DateTime.fromMillisecondsSinceEpoch(
      0x0189ABCDEF12,
      isUtc: true,
    );
    final id = uuid.v7(utc: time);
    expect(id, matches(_format));
    expect(id.substring(0, 13), '0189abcd-ef12');
    expect(id[14], '7');
  });

  test('v7 ids sort by time', () {
    final earlier = uuid.v7(utc: DateTime.utc(2026, 1, 1, 0, 0, 0, 1));
    final later = uuid.v7(utc: DateTime.utc(2026, 1, 1, 0, 0, 0, 2));
    expect(earlier.compareTo(later), lessThan(0));
  });
}
