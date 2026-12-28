import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/error_code.dart';
import 'package:twonly/src/providers/settings.provider.dart';
import 'package:twonly/src/services/backup.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/visual/themes/colors.dart';

export 'package:twonly/src/visual/themes/colors.dart' show AppColor;

extension ShortCutsExtension on BuildContext {
  AppLocalizations get lang => AppLocalizations.of(this)!;
  ColorScheme get color => Theme.of(this).colorScheme;
  Color appColor(AppColor color) {
    return Theme.of(this).extension<AppColors>()![color];
  }

  Future<dynamic> navPush(Widget route) async {
    return Navigator.push(
      this,
      MaterialPageRoute(
        builder: (context) {
          return route;
        },
      ),
    );
  }
}

Uint8List getRandomUint8List(int length) {
  final random = Random.secure();
  final randomBytes = Uint8List(length);

  for (var i = 0; i < length; i++) {
    randomBytes[i] = random.nextInt(256); // Generate a random byte (0-255)
  }

  return randomBytes;
}

const _chars = 'AaBbCcDdEeFfGgHhIiJjKkLlMmNnOoPpQqRrSsTtUuVvWwXxYyZz1234567890';
Random _rnd = Random();

String getRandomString(int length) => String.fromCharCodes(
  Iterable.generate(
    length,
    (_) => _chars.codeUnitAt(_rnd.nextInt(_chars.length)),
  ),
);

String errorCodeToText(BuildContext context, ErrorCode code) {
  switch (code) {
    case ErrorCode.InternalError:
      return context.lang.errorInternalError;
    case ErrorCode.InvalidInvitationCode:
      return context.lang.errorInvalidInvitationCode;
    case ErrorCode.UsernameAlreadyTaken:
      return context.lang.errorUsernameAlreadyTaken;
    case ErrorCode.UsernameNotValid:
      return context.lang.errorUsernameNotValid;
    case ErrorCode.NotEnoughCredit:
      return context.lang.errorNotEnoughCredit;
    case ErrorCode.PlanLimitReached:
      return context.lang.errorPlanLimitReached;
    case ErrorCode.PlanNotAllowed:
      return context.lang.errorPlanNotAllowed;
    case ErrorCode.VoucherInValid:
      return context.lang.errorVoucherInvalid;
    case ErrorCode.PlanUpgradeNotYearly:
      return context.lang.errorPlanUpgradeNotYearly;
    // ignore: no_default_cases
    default:
      return code.toString();
  }
}

String formatDuration(BuildContext context, int seconds) {
  if (seconds < 60) {
    return '$seconds ${context.lang.durationShortSecond}';
  } else if (seconds < 3600) {
    final minutes = seconds ~/ 60;
    return '$minutes ${context.lang.durationShortMinute}';
  } else if (seconds < 86400) {
    final hours = seconds ~/ 3600;
    return '$hours ${context.lang.durationShortHour}';
  } else {
    final days = seconds ~/ 86400;
    return context.lang.durationShortDays(days);
  }
}

String formatChatDeletionDuration(BuildContext context, int milliseconds) {
  if (milliseconds % Duration.millisecondsPerDay == 0) {
    // The German "after" wording requires the dative here.
    return context.lang.durationAfterDays(
      milliseconds ~/ Duration.millisecondsPerDay,
    );
  }
  if (milliseconds % Duration.millisecondsPerHour == 0) {
    return context.lang.liveLocationHours(
      milliseconds ~/ Duration.millisecondsPerHour,
    );
  }
  if (milliseconds % Duration.millisecondsPerMinute == 0) {
    return context.lang.liveLocationMinutes(
      milliseconds ~/ Duration.millisecondsPerMinute,
    );
  }
  return formatDuration(
    context,
    milliseconds ~/ Duration.millisecondsPerSecond,
  );
}

String formatJoinedAt(BuildContext context, DateTime joinedAt) {
  final elapsed = clock.now().toUtc().difference(joinedAt.toUtc());
  final days = max(0, elapsed.inDays);

  if (days == 0) {
    return context.lang.contactJoinedToday;
  }
  if (days < 30) {
    return context.lang.contactJoinedDaysAgo(days);
  }
  if (days < 365) {
    return context.lang.contactJoinedMonthsAgo(days ~/ 30);
  }
  return context.lang.contactJoinedYearsAgo(days ~/ 365);
}

bool _authenticationInProgress = false;

Future<bool> authenticateUser(
  String localizedReason, {
  bool force = true,
}) async {
  // Each protected action needs its own successful prompt. A second tap must
  // neither start another native prompt nor reuse the first action's result.
  if (_authenticationInProgress) return false;
  _authenticationInProgress = true;
  try {
    final auth = LocalAuthentication();
    final didAuthenticate = await auth.authenticate(
      localizedReason: localizedReason,
    );
    if (didAuthenticate) {
      await waitUntilAppResumed();
      return true;
    }
  } on LocalAuthException catch (e) {
    if (e.code == LocalAuthExceptionCode.userCanceled ||
        e.code == LocalAuthExceptionCode.systemCanceled ||
        e.code == LocalAuthExceptionCode.authInProgress) {
      return false;
    }
    Log.error(e.toString());
    if (e.code == LocalAuthExceptionCode.noBiometricHardware ||
        e.code == LocalAuthExceptionCode.noBiometricsEnrolled ||
        e.code == LocalAuthExceptionCode.noCredentialsSet) {
      if (!force) {
        return true;
      }
    }
  } catch (e) {
    // Catch unexpected platform exceptions (e.g. PlatformException) that
    // would otherwise propagate and leave callers in a broken state.
    Log.error('Unexpected authentication error: $e');
  } finally {
    _authenticationInProgress = false;
  }
  return false;
}

/// The Face ID and passcode sheets make the app inactive on iOS, and it stays
/// inactive for a moment after they close. Database work refuses to start
/// until the app is active again, so protected actions wait for that.
Future<void> waitUntilAppResumed({
  Duration timeout = const Duration(seconds: 3),
}) async {
  final state = WidgetsBinding.instance.lifecycleState;
  if (state == null || state == AppLifecycleState.resumed) return;
  final resumed = Completer<void>();
  final listener = AppLifecycleListener(
    onResume: () {
      if (!resumed.isCompleted) resumed.complete();
    },
  );
  try {
    await resumed.future.timeout(timeout, onTimeout: () {});
  } finally {
    listener.dispose();
  }
}

bool isDarkMode(BuildContext context) {
  final selectedTheme = context.read<SettingsChangeProvider>().themeMode;

  final isDarkMode =
      MediaQuery.of(context).platformBrightness == Brightness.dark;

  return selectedTheme == ThemeMode.dark ||
      (selectedTheme == ThemeMode.system && isDarkMode);
}

bool isToday(DateTime lastImageSend) {
  final now = clock.now();
  return lastImageSend.year == now.year &&
      lastImageSend.month == now.month &&
      lastImageSend.day == now.day;
}

String truncateString(String input, {int maxLength = 20}) {
  if (input.length > maxLength) {
    return '${input.characters.take(maxLength)}...';
  }
  return input;
}

String formatDateTime(BuildContext context, DateTime? dateTime) {
  if (dateTime == null) {
    return 'Never';
  }
  final now = clock.now();
  final difference = now.difference(dateTime);

  final date = DateFormat.yMd(
    Localizations.localeOf(context).toLanguageTag(),
  ).format(dateTime);

  final time = DateFormat.Hm(
    Localizations.localeOf(context).toLanguageTag(),
  ).format(dateTime);

  if (difference.inDays == 0) {
    return time;
  } else {
    return '$time $date';
  }
}

String formatRelativeDateTime(BuildContext context, DateTime? dateTime) {
  if (dateTime == null) {
    return '-';
  }
  final now = clock.now();
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = today.subtract(const Duration(days: 1));
  final dateDay = DateTime(dateTime.year, dateTime.month, dateTime.day);

  final time = DateFormat.Hm(
    Localizations.localeOf(context).toLanguageTag(),
  ).format(dateTime);

  if (dateDay == today) {
    return context.lang.todayAt(time);
  } else if (dateDay == yesterday) {
    return context.lang.yesterdayAt(time);
  } else {
    return formatDateTime(context, dateTime);
  }
}

/// A file size for the user, such as `585 KB` or `1.3 GB`. From megabytes on
/// it has one decimal, since a rounded `2 GB` can be off by almost half.
String formatBytes(int bytes, {String? locale}) {
  if (bytes <= 0) return '0 Bytes';
  const units = <String>['Bytes', 'KB', 'MB', 'GB', 'TB'];
  var unit = 0;
  var size = bytes.toDouble();
  // Compares the rounded value, so 999,999 bytes are 1 MB and not 1000 KB.
  while (unit < units.length - 1 &&
      (unit < 2 ? size.round() : (size * 10).round() / 10) >= 1000) {
    size /= 1000;
    unit++;
  }
  final format = NumberFormat(
    unit < 2 ? '0' : '0.#',
    Intl.verifiedLocale(
      locale ?? ui.PlatformDispatcher.instance.locale.toString(),
      NumberFormat.localeExists,
      onFailure: (_) => 'en',
    ),
  );
  return '${format.format(size)} ${units[unit]}';
}

bool isUUIDNewer(String uuid1, String uuid2) {
  try {
    final timestamp1 = int.parse(uuid1.substring(0, 8), radix: 16);
    final timestamp2 = int.parse(uuid2.substring(0, 8), radix: 16);
    return timestamp1 > timestamp2;
  } catch (e) {
    return false;
  }
}

String uint8ListToHex(List<int> bytes) {
  return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

Uint8List hexToUint8List(String hex) => Uint8List.fromList(
  List<int>.generate(
    hex.length ~/ 2,
    (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
  ),
);

String friendlyDateTime(
  BuildContext context,
  DateTime dt, {
  bool includeSeconds = false,
  Locale? locale,
}) {
  // Build date part
  final datePart = DateFormat.yMd(
    Localizations.localeOf(context).toString(),
  ).format(dt);

  final use24Hour = MediaQuery.of(context).alwaysUse24HourFormat;

  var timePart = '';
  if (use24Hour) {
    timePart = DateFormat.jm(
      Localizations.localeOf(context).toString(),
    ).format(dt);
  } else {
    timePart = DateFormat.Hm(
      Localizations.localeOf(context).toString(),
    ).format(dt);
  }

  return '$timePart $datePart';
}

Future<List<int>> sha256File(File file) async {
  final input = file.openRead();
  final sha256Sink = AccumulatorSink<Digest>();
  final converter = sha256.startChunkedConversion(sha256Sink);
  await input.forEach(converter.add);
  converter.close();
  return sha256Sink.events.single.bytes;
}

List<TextSpan> formattedText(
  BuildContext context,
  String input, {
  Color? textColor,
  Color? boldTextColor,
}) {
  final defaultColor = textColor ?? Theme.of(context).colorScheme.onSurface;

  final regex = RegExp(r'\*(.*?)\*');
  final spans = <TextSpan>[];

  var lastMatchEnd = 0;

  for (final match in regex.allMatches(input)) {
    if (match.start > lastMatchEnd) {
      spans.add(
        TextSpan(
          text: input.substring(lastMatchEnd, match.start),
          style: TextStyle(color: defaultColor),
        ),
      );
    }

    spans.add(
      TextSpan(
        text: match.group(1),
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: boldTextColor ?? defaultColor,
        ),
      ),
    );

    lastMatchEnd = match.end;
  }

  if (lastMatchEnd < input.length) {
    spans.add(
      TextSpan(
        text: input.substring(lastMatchEnd),
        style: TextStyle(color: defaultColor),
      ),
    );
  }

  return spans;
}

String joinWithAnd(List<String> items, String andWord) {
  if (items.isEmpty) return '';
  if (items.length == 1) return items.first;
  return '${items.sublist(0, items.length - 1).join(', ')} $andWord ${items.last}';
}

String createEmailHint(String email) {
  final parts = email.split('@');
  if (parts.length != 2) return email;

  final local = parts[0];
  final domain = parts[1];

  final localMasked = local.length > 2
      ? '${local[0]}${'*' * (local.length - 2)}${local[local.length - 1]}'
      : local;

  final domainParts = domain.split('.');
  if (domainParts.isEmpty) return '$localMasked@$domain';

  final domainName = domainParts[0];
  final domainNameMasked = domainName.length > 1
      ? '${domainName[0]}${'*' * (domainName.length - 1)}'
      : domainName;

  final restDomain = domainParts.skip(1).join('.');
  return '$localMasked@$domainNameMasked${restDomain.isNotEmpty ? '.$restDomain' : ''}';
}

extension RecoveryErrorLocalization on RecoveryError {
  String toLocalizedString(BuildContext context) {
    switch (this) {
      case RecoveryError.noInternet:
        return context.lang.recoverErrorNoInternet;
      case RecoveryError.usernameNotValid:
        return context.lang.recoverErrorUsernameNotValid;
      case RecoveryError.accountDeleted:
        return context.lang.recoverErrorAccountDeleted;
      case RecoveryError.passwordInvalid:
        return context.lang.recoverErrorPasswordInvalid;
      case RecoveryError.tryAgainLater:
        return context.lang.recoverErrorTryAgainLater;
      case RecoveryError.unkownError:
        return context.lang.recoverErrorUnknown;
      case RecoveryError.appUpdateRequired:
        return context.lang.recoverErrorAppUpdateRequired;
    }
  }
}
