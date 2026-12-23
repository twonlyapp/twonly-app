import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:twonly/src/utils/log.dart';

enum PasswordBreachResult { notFound, breached, unavailable }

/// Looks a password up in the Pwned Passwords list of Have I Been Pwned.
///
/// Only the first five characters of the SHA-1 hash leave the device. The
/// service answers with every known hash that starts with them, and the
/// comparison happens here. The padding hides the number of matches from
/// anyone who sees the size of the encrypted response.
Future<PasswordBreachResult> checkPasswordBreach(String password) async {
  final hash = sha1.convert(utf8.encode(password)).toString().toUpperCase();
  final prefix = hash.substring(0, 5);
  final suffix = hash.substring(5);
  try {
    final response = await http
        .get(
          Uri.https('api.pwnedpasswords.com', '/range/$prefix'),
          headers: const {'Add-Padding': 'true'},
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      Log.warn('Password breach check failed: code ${response.statusCode}');
      return PasswordBreachResult.unavailable;
    }
    final entry = RegExp(r'^([0-9A-F]{35}):(\d+)$');
    var hasEntries = false;
    for (final line in const LineSplitter().convert(response.body)) {
      final match = entry.firstMatch(line.trim());
      if (match == null) continue;
      hasEntries = true;
      // Padding entries have a count of zero.
      if (match[1] == suffix && int.parse(match[2]!) > 0) {
        return PasswordBreachResult.breached;
      }
    }
    // Every prefix has entries. Anything else, such as the login page of a
    // public Wi-Fi, did not come from the service.
    return hasEntries
        ? PasswordBreachResult.notFound
        : PasswordBreachResult.unavailable;
  } catch (error) {
    // The error can name the URL, which contains a part of the password hash.
    Log.warn('Password breach check failed: ${error.runtimeType}');
    return PasswordBreachResult.unavailable;
  }
}
