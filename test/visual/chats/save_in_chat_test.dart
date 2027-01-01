import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/database.dart';
import 'package:twonly/core/database/app/mediafiles/table.dart' hide MediaQuery;
import 'package:twonly/core/database/app/messages/table.dart';
import 'package:twonly/core/frb_generated.dart';
import 'package:twonly/globals.dart';
import 'package:twonly/src/localization/generated/app_localizations.dart';
import 'package:twonly/src/model/media_enums.dart';
import 'package:twonly/src/model/protobuf/client/generated/messages.pb.dart'
    as pb;
import 'package:twonly/src/services/mediafiles/mediafile.service.dart';
import 'package:twonly/src/services/mediafiles/save_in_chat.dart';
import 'package:twonly/src/utils/database_values.dart';
import 'package:twonly/src/visual/themes/light.dart';
import 'package:twonly/src/visual/views/chats/chat_messages_components/message_context_menu.dart';

import '../chat_media_entry_test.dart' show buildGroup;

class _Session implements DatabaseSession {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SaveApi implements RustLibApi {
  final saved = <String>[];
  final sent = <pb.EncryptedContent>[];

  @override
  DatabaseSession crateBridgeDatabaseDatabaseSessionNew() => _Session();

  @override
  Future<void> crateBridgeDatabaseMessagesUpdateMessages({
    required String id,
    required bool byMedia,
    required MessagePatch patch,
    required DatabaseSession transaction,
  }) async {
    expect(patch.mediaStored, isTrue);
    saved.add(id);
  }

  @override
  Future<void> crateBridgeApiRustApiSendEncryptedContentToGroup({
    required String groupId,
    required List<int> content,
    String? messageId,
    bool? onlySendIfNoReceiptsAreOpen,
  }) async => sent.add(pb.EncryptedContent.fromBuffer(content));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Storing does nothing when the plaintext is gone, like in Rust.
class _Media extends MediaFileService {
  _Media(super.file, {this.storable = true});
  final bool storable;
  int stores = 0;

  @override
  Future<void> storeMediaFile() async {
    stores++;
    if (storable) mediaFile = _file(stored: true);
  }
}

MediaFile _file({
  bool stored = false,
  bool requiresAuthentication = false,
  int? displayLimit,
  MediaType type = MediaType.image,
}) => MediaFile(
  mediaId: 'media',
  typeName: type.name,
  cloudStateName: CloudState.none.name,
  requiresAuthentication: requiresAuthentication,
  displayLimitInMilliseconds: displayLimit,
  stored: stored,
  isDraftMedia: false,
  isWidgetMedia: false,
  isFavorite: false,
  hasCropAnalyzed: false,
  hasThumbnail: false,
  galleryExportPending: false,
  createdAtSeconds: databaseSeconds(DateTime(2026)),
);

StoredMessage _message({
  int? sender,
  bool sent = true,
  bool opened = false,
  bool saved = false,
  bool story = false,
  bool deleted = false,
}) => StoredMessage(
  groupId: 'group-1',
  messageId: 'message',
  type: 'media',
  mediaId: 'media',
  senderId: sender,
  mediaStored: saved,
  mediaReopened: false,
  isDeletedFromSender: deleted,
  isWidgetMedia: false,
  isStory: story,
  ackByServerSeconds: databaseNullableSeconds(sent ? DateTime(2026) : null),
  openedAtSeconds: databaseNullableSeconds(opened ? DateTime(2026) : null),
  createdAtSeconds: databaseSeconds(DateTime(2026)),
);

void main() {
  final api = _SaveApi();
  late Directory support;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);
  setUp(() {
    support = Directory.systemTemp.createTempSync('save-in-chat-');
    AppEnvironment.initTesting(customSupportDir: support.path);
    api.saved.clear();
    api.sent.clear();
  });
  tearDown(() => support.deleteSync(recursive: true));

  test('own media can be saved once sent, received media once opened', () {
    final media = MediaFileService(_file(stored: true));
    expect(canSaveInChat(_message(), media), isTrue);
    expect(canSaveInChat(_message(sent: false), media), isFalse);
    expect(canSaveInChat(_message(sender: 7), media), isFalse);
    expect(canSaveInChat(_message(sender: 7, opened: true), media), isTrue);
  });

  test('media that must not or need not be saved is not offered', () {
    final media = MediaFileService(_file(stored: true));
    expect(canSaveInChat(_message(saved: true), media), isFalse);
    expect(canSaveInChat(_message(story: true), media), isFalse);
    expect(canSaveInChat(_message(deleted: true), media), isFalse);
    expect(canSaveInChat(_message(), null), isFalse);
    for (final file in [
      _file(stored: true, requiresAuthentication: true),
      _file(stored: true, displayLimit: 5000),
      _file(stored: true, type: MediaType.audio),
    ]) {
      expect(canSaveInChat(_message(), MediaFileService(file)), isFalse);
    }
  });

  test('a file that is only temporary can be saved while it exists', () {
    final media = MediaFileService(_file());
    expect(canSaveInChat(_message(), media), isFalse);
    media.tempPath.writeAsBytesSync([1]);
    expect(canSaveInChat(_message(), media), isTrue);
  });

  test('a saved image stays hidden until its recipient opens it', () {
    final file = _file();
    expect(_message(sender: 7, saved: true).showsSavedMedia(file), isFalse);
    expect(
      _message(sender: 7, saved: true, opened: true).showsSavedMedia(file),
      isTrue,
    );
    expect(_message(saved: true).showsSavedMedia(file), isTrue);
    expect(_message().showsSavedMedia(file), isFalse);
  });

  test('saving tells the chat, without storing a Memory twice', () async {
    final fresh = _Media(_file());
    expect(await saveInChat(fresh, _message()), isTrue);
    expect(fresh.stores, 1);
    final memory = _Media(_file(stored: true));
    expect(await saveInChat(memory, _message()), isTrue);
    expect(memory.stores, 0);
    expect(api.saved, ['message', 'message']);
    expect(
      api.sent.first.mediaUpdate.type,
      pb.EncryptedContent_MediaUpdate_Type.STORED,
    );
    expect(api.sent.first.mediaUpdate.targetMessageId, 'message');
  });

  for (final storable in [true, false]) {
    testWidgets(
      storable
          ? 'the long-press menu saves an own unopened image'
          : 'the menu reports an image whose file is gone',
      (tester) async {
        final media = _Media(_file(), storable: storable);
        media.tempPath.writeAsBytesSync([1]);
        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: MessageContextMenu(
                message: _message(),
                group: buildGroup(),
                onResponseTriggered: () {},
                galleryItems: const [],
                mediaFileService: media,
                child: const Text('Message row'),
              ),
            ),
          ),
        );
        await tester.longPress(find.text('Message row'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save in chat'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(media.stores, 1);
        expect(api.saved, storable ? ['message'] : isEmpty);
        expect(api.sent, hasLength(storable ? 1 : 0));
        expect(
          find.text('The media could not be saved in the chat.'),
          storable ? findsNothing : findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 10));
      },
    );
  }
}
