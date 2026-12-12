import 'dart:async';

/// Runs asynchronous critical sections one at a time, in call order.
///
/// Not reentrant: calling [protect] from inside a section protected by the
/// same mutex waits for itself forever.
class Mutex {
  Future<void> _last = Future.value();
  int _sections = 0;

  /// Whether a section is running or waiting to run.
  bool get isLocked => _sections > 0;

  /// Runs [criticalSection] once every earlier section has finished, and
  /// completes with its result or error. A failing section does not block
  /// later ones.
  Future<T> protect<T>(FutureOr<T> Function() criticalSection) async {
    // Wait only while a section is pending. A finished one's future still
    // delivers through the zone it was created in, which may no longer run
    // (a previous widget test's fake clock, for one).
    final previous = _sections == 0 ? Future<void>.value() : _last;
    final done = Completer<void>();
    _last = done.future;
    _sections++;
    try {
      await previous;
      return await criticalSection();
    } finally {
      _sections--;
      done.complete();
    }
  }
}
