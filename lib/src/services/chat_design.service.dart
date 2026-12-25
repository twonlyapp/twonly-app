import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:twonly/core/bridge/database/groups.dart' as rust_groups;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/patch.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/model/chat_design.model.dart';
import 'package:twonly/src/services/subscription.service.dart';
import 'package:twonly/src/services/user.service.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/mutex.dart';

class ChatDesignService {
  /// Keeps the clean-up from running between an image being copied and the
  /// chat that uses it being saved.
  static final Mutex _files = Mutex();

  static Directory get _directory =>
      Directory(p.join(AppEnvironment.supportDir, 'chat_backgrounds'));

  static File imageFile(String name) => File(p.join(_directory.path, name));

  /// Whether the user's plan includes chat designs. Without it chats show the
  /// default look; a design from a former plan comes back with the plan.
  static bool get isAllowed =>
      locator.isRegistered<UserService>() &&
      userService.isUserCreated &&
      isUserAllowed(
        planFromString(userService.currentUser.subscriptionPlan),
        PremiumFeatures.ChatDesign,
      );

  /// Saves [design] for one chat. [newImage] is the path of a just picked
  /// background. It is copied, so the chat keeps it when the memory is
  /// deleted or the gallery's temporary file goes away.
  static Future<void> save(
    String groupId,
    ChatDesign design, {
    String? newImage,
  }) async {
    await _files.protect(() async {
      var saved = design;
      if (newImage != null) {
        final name = '${getRandomString(24)}${p.extension(newImage)}';
        await _directory.create(recursive: true);
        await File(newImage).copy(imageFile(name).path);
        saved = design.withBackground(image: name, blurImage: design.blurImage);
      }
      await rust_groups.updateGroup(
        id: groupId,
        patch: GroupPatch(chatDesign: NullableText(value: saved.toJson())),
        transaction: currentDatabaseSession(),
      );
    });
    await removeUnusedImages();
  }

  /// Deletes the images no chat uses anymore: replaced ones, and those of
  /// chats that are gone.
  static Future<void> removeUnusedImages() => _files.protect(() async {
    try {
      final directory = _directory;
      if (!directory.existsSync()) return;
      final groups = await rust_groups.listGroups(
        input: const GroupQuery(filter: GroupFilter.all),
        transaction: currentDatabaseSession(),
      );
      final used = {
        for (final group in groups) ChatDesign.parse(group.chatDesign).image,
      };
      await for (final file in directory.list(followLinks: false)) {
        if (!used.contains(p.basename(file.path))) await file.delete();
      }
    } catch (error, stackTrace) {
      Log.error(
        'Could not remove unused chat backgrounds',
        error: error,
        stackTrace: stackTrace,
      );
    }
  });
}
