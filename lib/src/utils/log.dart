import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:twonly/core/bridge/logging.dart' as rust_logging;
import 'package:twonly/globals.dart';

class Log {
  static bool _isInitialized = false;
  static bool _rustSinkReady = false;
  static const int _maxBufferedRecords = 1000;
  static final List<({LogRecord record, bool inBackground})> _bufferedRecords =
      [];

  static void init() {
    if (_isInitialized) return;
    _isInitialized = true;
    Logger.root.level = Level.ALL;
    Logger.root.onRecord.listen((record) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final inBackground = switch (lifecycle) {
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached => true,
        _ => false,
      };
      if (_rustSinkReady) {
        if (!_writeLogToRust(record, inBackground)) {
          _rustSinkReady = false;
          _buffer(record, inBackground);
        }
      } else {
        _buffer(record, inBackground);
      }
      if (!kReleaseMode) {
        if (!Platform.environment.containsKey('FLUTTER_TEST') ||
            record.level >= Level.WARNING) {
          // ignore: avoid_print
          print(
            '${record.level.name} [${inBackground ? 'b' : 'f'}] [twonly] ${record.loggerName} > ${_formatRecord(record)}',
          );
        }
      }
    });
  }

  /// Enables the Rust-owned app.log and flushes records emitted before Rust
  /// initialization completed.
  static void enableRustSink() {
    if (_rustSinkReady) return;
    _rustSinkReady = true;
    final pending = List.of(_bufferedRecords);
    _bufferedRecords.clear();
    for (var i = 0; i < pending.length; i++) {
      if (_writeLogToRust(pending[i].record, pending[i].inBackground)) continue;
      _rustSinkReady = false;
      for (var j = i; j < pending.length; j++) {
        _buffer(pending[j].record, pending[j].inBackground);
      }
      break;
    }
  }

  /// Opens app.log through Rust right after the bridge is loaded, before the
  /// Rust context exists. Startup records then reach the file even if Rust
  /// initialization never returns. On failure they stay buffered until
  /// [enableRustSink] runs after initialization.
  static void openRustSinkEarly(String dataDir) {
    try {
      rust_logging.openLogFile(dataDir: dataDir);
    } catch (error) {
      if (!kReleaseMode) {
        // ignore: avoid_print
        print('Could not open app.log before Rust initialization: $error');
      }
      return;
    }
    enableRustSink();
  }

  static void _buffer(LogRecord record, bool inBackground) {
    if (_bufferedRecords.length == _maxBufferedRecords) {
      _bufferedRecords.removeAt(0);
    }
    _bufferedRecords.add((record: record, inBackground: inBackground));
  }

  static bool _writeLogToRust(LogRecord record, bool inBackground) {
    try {
      rust_logging.writeLog(
        level: switch (record.level) {
          >= Level.SHOUT => rust_logging.LogLevel.shout,
          >= Level.WARNING => rust_logging.LogLevel.warning,
          >= Level.INFO => rust_logging.LogLevel.info,
          >= Level.FINE => rust_logging.LogLevel.fine,
          _ => rust_logging.LogLevel.finest,
        },
        source: record.loggerName,
        message: _formatRecord(record),
        inBackground: inBackground,
      );
      return true;
    } catch (error) {
      if (!kReleaseMode) {
        // ignore: avoid_print
        print('Could not forward log record to Rust: $error');
      }
      return false;
    }
  }

  /// Folds the optional [LogRecord.error] and [LogRecord.stackTrace] into the
  /// rendered line. Without this, callers passing an error see only their own
  /// message and never the cause.
  static String _formatRecord(LogRecord record) {
    final buffer = StringBuffer(record.message);
    if (record.error != null) {
      buffer.write(': ${filterLogMessage('${record.error}')}');
    }
    if (record.stackTrace != null) {
      buffer.write('\n${record.stackTrace}');
    }
    return buffer.toString();
  }

  static String filterLogMessage(String msg) {
    if (msg.contains('SqliteException')) {
      // Do not log data which would be inserted into the DB.
      final paramIndex = msg.indexOf('parameters: ');
      if (paramIndex != -1) {
        msg = msg.substring(0, paramIndex);
      }
    }
    return _redactUrls(msg);
  }

  static final _url = RegExp(r'\b[a-z][a-z0-9+.-]*://[^\s)"<>]+');
  static final _secretSegment = RegExp(
    r'^(?:[0-9a-fA-F]{32,}|[A-Za-z0-9_\-]{40,})$',
  );

  /// Errors from `package:http` and others print the URL they failed on.
  /// Some URLs carry a capability: a backup ID or token in the path, or the
  /// signature of a presigned upload in the query. Keep the host and the
  /// shape of the path for diagnosis, and drop everything that can be a
  /// secret.
  static String _redactUrls(String msg) {
    if (!msg.contains('://')) return msg;
    return msg.replaceAllMapped(_url, (match) {
      final url = match[0]!;
      final scheme = url.indexOf('://') + 3;
      final cut = url.indexOf(RegExp('[?#]'), scheme);
      final base = cut == -1 ? url : url.substring(0, cut);
      final pathStart = base.indexOf('/', scheme);
      if (pathStart == -1) return cut == -1 ? base : '$base?<redacted>';
      final path = base
          .substring(pathStart)
          .split('/')
          .map((part) => _secretSegment.hasMatch(part) ? '<redacted>' : part)
          .join('/');
      final redacted = '${base.substring(0, pathStart)}$path';
      return cut == -1 ? redacted : '$redacted?<redacted>';
    });
  }

  /// [diagnostics] carries fixed operation states, flags and counts. Keep user
  /// content, identifiers, paths and URLs out of this structured context.
  static void error(
    Object? messageInput, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? diagnostics,
    bool onlyIfSentryEnabled = false,
  }) {
    if (!AppState.allowErrorTrackingViaSentry && onlyIfSentryEnabled) {
      return;
    }
    final message = filterLogMessage('$messageInput');
    if (AppState.allowErrorTrackingViaSentry) {
      final cause =
          error ??
          (messageInput is Exception || messageInput is Error
              ? messageInput
              : null);
      final causeMessage = cause == null ? null : '$cause';
      final filteredCause = causeMessage == null
          ? null
          : filterLogMessage(causeMessage);
      // Preserve the original exception type unless its text needs redaction.
      final exception = cause == null
          ? Exception(message)
          : filteredCause == causeMessage
          ? cause
          : Exception(filteredCause);
      Sentry.captureException(
        exception,
        stackTrace: stackTrace ?? StackTrace.current,
        withScope: (scope) {
          scope.setContexts('log', {'message': message});
          if (diagnostics != null) scope.setContexts('operation', diagnostics);
        },
      );
    }
    Logger(_getCallerSourceCodeFilename()).shout(
      diagnostics == null ? message : '$message diagnostics=$diagnostics',
      error,
      stackTrace,
    );
  }

  static void warn(
    Object? messageInput, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    final message = filterLogMessage('$messageInput');
    Logger(_getCallerSourceCodeFilename()).warning(message, error, stackTrace);
  }

  /// Records a small state transition locally and in consented crash reports.
  /// Use the same state-only values as [error]'s diagnostics.
  static void breadcrumb(
    String message, {
    required String category,
    Map<String, Object?>? data,
  }) {
    // Log directly, not through info(): the caller lookup reads a fixed stack
    // depth and would otherwise attribute every breadcrumb to this file.
    Logger(
      _getCallerSourceCodeFilename(),
    ).fine(filterLogMessage(data == null ? message : '$message $data'));
    if (!AppState.allowErrorTrackingViaSentry) return;
    Sentry.addBreadcrumb(
      Breadcrumb(message: message, category: category, data: data),
    );
  }

  static void info(
    Object? messageInput, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    final message = filterLogMessage('$messageInput');
    Logger(_getCallerSourceCodeFilename()).fine(message, error, stackTrace);
  }
}

Future<String> loadLogFile() async {
  return rust_logging.loadLogFile();
}

Future<String> readLast1000Lines() async {
  return rust_logging.readLastLogLines(lineCount: 1000);
}

Future<bool> deleteLogFile() async {
  return rust_logging.clearLogFile();
}

String _getCallerSourceCodeFilename() {
  final stackTrace = StackTrace.current;
  final stackTraceString = stackTrace.toString();
  var fileName = '';
  var lineNumber = '';
  final stackLines = stackTraceString.split('\n');
  if (stackLines.length > 2) {
    final callerInfo = stackLines[2];
    final parts = callerInfo.split('/');
    fileName = parts.last.split(':').first; // Extract the file name
    lineNumber = parts.last.split(':')[1]; // Extract the line number
  } else {
    final firstLine = stackTraceString.split('\n')[0];
    fileName = firstLine
        .split('/')
        .last
        .split(':')
        .first; // Extract the file name
    lineNumber = firstLine.split(':')[1]; // Extract the line number
  }
  lineNumber = lineNumber.replaceAll(')', '');
  return '$fileName:$lineNumber';
}
