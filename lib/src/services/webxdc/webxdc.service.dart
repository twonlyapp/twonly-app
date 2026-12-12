import 'dart:async';
import 'dart:convert';

import 'package:twonly/core/bridge/database/webxdc.dart' as rust_webxdc;
import 'package:twonly/core/bridge/webxdc.dart' as rust_webxdc;
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/core/database/app/webxdc/table.dart';
import 'package:twonly/src/utils/database/database_watch.dart';
import 'package:twonly/src/utils/database/session.dart';
import 'package:twonly/src/utils/log.dart';

export 'package:twonly/core/database/app/webxdc/table.dart'
    show WebxdcCardApp, WebxdcCardInstance;

/// The Flutter side of the webxdc runtime.
///
/// Everything that decides anything -- which bundle an instance runs, what an
/// app may send, what its text may contain -- lives in Rust. This class moves
/// values across and reads the mirrored tables for the chat UI; it deliberately
/// makes no judgements of its own, because the calls it forwards originate in
/// a webview running third-party code.
class WebxdcService {
  /// The last row seen for an instance and for a store entry, held for the
  /// life of the process.
  ///
  /// A chat recycles a card's state whenever it scrolls out of view, and both
  /// lookups behind a card are asynchronous, so a rebuilt card would paint
  /// nothing for a frame or two and then pop back in with a freshly decoded
  /// icon. Reading the last known values synchronously means it comes back
  /// looking the way it left, while the queries behind it still run and
  /// correct anything that changed.
  static final Map<String, WebxdcCardInstance> _instanceCache = {};
  static final Map<String, WebxdcCardApp> _appCache = {};

  static String _appKey(String appId, int version) => '$appId:$version';

  /// The read behind [preloadApps] while it runs.
  static Future<List<WebxdcCardApp>>? _appsPreload;

  /// Whether the cached catalog offered anything when it was last read, keyed
  /// by `isDirectChat`. Which apps a chat is offered depends only on whether
  /// it is a direct chat, so one answer covers every chat of that kind.
  static final Map<bool, bool> _offersApps = {};

  /// How long a fetched catalog is trusted before [refreshCatalogIfStale]
  /// asks the server again.
  static const _catalogMaxAge = Duration(hours: 1);
  static DateTime? _catalogRefreshedAt;
  static Future<bool>? _catalogRefresh;

  /// Refreshes the store listing from the API. Metadata only, no bundles.
  ///
  /// Callers that overlap share one request.
  static Future<bool> refreshCatalog() => _catalogRefresh ??= _refreshCatalog()
      .whenComplete(() => _catalogRefresh = null);

  static Future<bool> _refreshCatalog() async {
    try {
      await rust_webxdc.refreshCatalog();
      _catalogRefreshedAt = DateTime.now();
      // A refresh can add a version or rename one the cache already holds.
      unawaited(preloadApps());
      return true;
    } catch (error) {
      Log.warn('refreshing the webxdc catalog failed: $error');
      return false;
    }
  }

  /// [refreshCatalog], unless the last successful one is recent. Returns
  /// whether the catalog was fetched.
  static Future<bool> refreshCatalogIfStale() async {
    final refreshedAt = _catalogRefreshedAt;
    if (refreshedAt != null &&
        DateTime.now().difference(refreshedAt) < _catalogMaxAge) {
      return false;
    }
    return refreshCatalog();
  }

  /// What the store currently offers: newest published version of each app.
  ///
  /// `languages` is what the UI prefers, most preferred first. Every app is
  /// cached with all its translations, so choosing one costs nothing and is
  /// never sent anywhere.
  static Future<List<rust_webxdc.WebxdcStoreApp>> catalog(
    Group group,
    List<String> languages,
  ) async {
    try {
      final apps = await rust_webxdc.catalog(
        groupId: group.groupId,
        languages: languages,
      );
      _offersApps[group.isDirectChat] = apps.isNotEmpty;
      return apps;
    } catch (error) {
      Log.warn('reading the webxdc catalog failed: $error');
      return [];
    }
  }

  /// Whether the cached catalog offers this chat any app. Local only; see
  /// [refreshCatalogIfStale] for bringing the cache up to date.
  static Future<bool> offersApps(Group group) async =>
      (await catalog(group, const [])).isNotEmpty;

  /// [offersApps] as it was last read, without touching the database, so the
  /// chat's + panel opens with the right entries. Null until a chat of this
  /// kind has read the catalog in this process.
  static bool? cachedOffersApps(Group group) => _offersApps[group.isDirectChat];

  static Future<List<rust_webxdc.WebxdcOneTimeInstance>> oneTimeInstances(
    String groupId,
    List<String> languages,
  ) async {
    try {
      return await rust_webxdc.oneTimeInstances(
        groupId: groupId,
        languages: languages,
      );
    } catch (error) {
      Log.warn('reading one-time webxdc apps for $groupId failed: $error');
      return [];
    }
  }

  /// Places an app into a chat. Returns the id of the message carrying it,
  /// which is also the instance id.
  static Future<String?> createInstance(
    String groupId,
    String appId,
    int version,
  ) async {
    try {
      return await rust_webxdc.createInstance(
        groupId: groupId,
        appId: appId,
        version: version,
      );
    } catch (error) {
      Log.error('placing a webxdc app into $groupId failed: $error');
      return null;
    }
  }

  /// Gets the bundle an instance runs onto disk, verified.
  ///
  /// Opens cached code without a network update check. Only a bundle that
  /// has not been downloaded yet needs the server.
  static Future<String?> prepareBundle(String instanceId) async {
    try {
      return await rust_webxdc.prepareBundle(instanceId: instanceId);
    } catch (error) {
      Log.warn('preparing the bundle for $instanceId failed: $error');
      return null;
    }
  }

  static final Set<String> _updatingInstances = {};

  /// Best effort after closing. A failed check leaves the existing code usable.
  static Future<void> cacheUpdate(String instanceId) async {
    if (!_updatingInstances.add(instanceId)) return;
    try {
      await rust_webxdc.cacheUpdate(instanceId: instanceId);
    } catch (error) {
      Log.warn('checking for a webxdc update after closing failed: $error');
    } finally {
      _updatingInstances.remove(instanceId);
    }
  }

  static Future<rust_webxdc.WebxdcInstanceInfo?> instance(
    String instanceId,
  ) async {
    try {
      return await rust_webxdc.instance(instanceId: instanceId);
    } catch (error) {
      Log.warn('reading webxdc instance $instanceId failed: $error');
      return null;
    }
  }

  static Future<List<rust_webxdc.WebxdcUpdateEntry>> updatesAfter(
    String instanceId,
    int serial,
  ) async {
    try {
      return await rust_webxdc.updatesAfter(
        instanceId: instanceId,
        serial: serial,
      );
    } catch (error) {
      Log.warn('reading updates for $instanceId failed: $error');
      return [];
    }
  }

  /// Forwards an update the running app produced. Rust applies the size, rate
  /// and text limits and throws when one is exceeded, which the caller passes
  /// back to the app as a rejected promise.
  static Future<void> sendUpdate({
    required String instanceId,
    required String payload,
    String? info,
    String? href,
    String? summary,
    String? document,
    String? notify,
    String? gameStatus,
  }) => rust_webxdc.sendUpdate(
    instanceId: instanceId,
    payload: payload,
    info: info,
    href: href,
    summary: summary,
    document: document,
    notify: notify,
    gameStatus: gameStatus,
  );

  /// Removes an instance, its whole update log, and the web storage its origin
  /// accumulated. The log is only half the state: an app is free to keep
  /// everything in `localStorage`, which no database delete reaches.
  static Future<void> deleteInstance(String instanceId) async {
    _instanceCache.remove(instanceId);
    final origin = await rust_webxdc.deleteInstance(instanceId: instanceId);
    if (origin != null) {
      await _clearDeletedOrigin(origin);
    }
  }

  /// Clears the web storage of instances deleted without this screen: games
  /// that expired unplayed, cleared chats, deleted groups, and manual deletes
  /// that were interrupted. Rust queues each origin when its instance goes.
  static Future<void> clearDeletedOrigins() async {
    try {
      final origins = await rust_webxdc.pendingOriginCleanups();
      for (final origin in origins) {
        await _clearDeletedOrigin(origin);
      }
    } catch (error) {
      Log.warn('clearing deleted webxdc origins failed: $error');
    }
  }

  static Future<void> _clearDeletedOrigin(String origin) async {
    // Without a registered cleaner the origin stays queued for the next run.
    if (!await WebxdcWebviewStorage.clearOrigin(origin)) return;
    await rust_webxdc.originCleaned(origin: origin);
  }

  /// The store entry an instance runs, for the chat card. Null while the
  /// catalog has not been fetched on this device yet.
  static Future<WebxdcCardApp?> appFor(WebxdcCardInstance instance) =>
      appNamed(instance.appId, instance.version);

  static Future<WebxdcCardApp?> appNamed(String appId, int version) async {
    final app = await rust_webxdc.webxdcCardApp(
      id: appId,
      version: version,
      transaction: currentDatabaseSession(),
    );
    if (app != null) _appCache[_appKey(appId, version)] = app;
    return app;
  }

  /// Reads every store entry this device holds into the card cache, icons
  /// included. There are only a handful, a few KB each.
  ///
  /// Without it, the first card of each app after a start waited for a read of
  /// its own, queued behind everything else the opening chat asks for, before
  /// it could show its name and icon.
  static Future<List<WebxdcCardApp>> preloadApps() =>
      _appsPreload ??= _preloadApps().whenComplete(() => _appsPreload = null);

  static Future<List<WebxdcCardApp>> _preloadApps() async {
    try {
      final apps = await rust_webxdc.webxdcCardApps(
        transaction: currentDatabaseSession(),
      );
      for (final app in apps) {
        _appCache[_appKey(app.appId, app.version)] = app;
      }
      return apps;
    } catch (error) {
      Log.warn('preloading webxdc apps failed: $error');
      return const [];
    }
  }

  /// The store entry a card shows: from memory once [preloadApps] ran, and
  /// only read on its own for a version the cache has not seen yet.
  static Future<WebxdcCardApp?> cardApp(String appId, int version) async {
    final key = _appKey(appId, version);
    final cached = _appCache[key];
    if (cached != null) return cached;
    // A card built during startup waits for the read already under way rather
    // than queueing one of its own behind it.
    final pending = _appsPreload;
    if (pending != null) {
      await pending;
      final preloaded = _appCache[key];
      if (preloaded != null) return preloaded;
    }
    return appNamed(appId, version);
  }

  /// What to call an app on the card in a chat, in the language the reader
  /// asked for.
  ///
  /// The same rules Rust applies to the store list, because the two are read
  /// side by side: an exact tag wins, then one sharing its primary language
  /// (`de-at` for a reader of `de`), then English, then whatever the app is
  /// translated into at all. `name` is what an app translated into none of the
  /// reader's languages is called.
  static String localizedName(WebxdcCardApp app, List<String> languages) {
    Map<String, dynamic> byLanguage;
    try {
      final decoded = jsonDecode(app.nameTranslations);
      if (decoded is! Map<String, dynamic>) return app.name;
      byLanguage = decoded;
    } catch (_) {
      return app.name;
    }

    String? named(bool Function(String tag) matches) {
      for (final entry in byLanguage.entries) {
        final value = entry.value;
        if (value is String && value.isNotEmpty && matches(entry.key)) {
          return value;
        }
      }
      return null;
    }

    for (final language in languages.map((tag) => tag.toLowerCase())) {
      final exact = named((tag) => tag == language);
      if (exact != null) return exact;
      final primary = language.split('-').first;
      final related = named((tag) => tag.split('-').first == primary);
      if (related != null) return related;
    }
    return named((tag) => tag == 'en') ?? named((_) => true) ?? app.name;
  }

  /// The store entry as it was last read, without touching the database, for
  /// the first frame of a card whose state was just recreated. Null until some
  /// card has looked the version up; the caller still runs [appNamed].
  static WebxdcCardApp? cachedApp(String appId, int version) =>
      _appCache[_appKey(appId, version)];

  /// The instance as it was last read, for the same reason as [cachedApp].
  static WebxdcCardInstance? cachedInstance(String instanceId) =>
      _instanceCache[instanceId];

  /// The instance row, if this device has the app card the message points at.
  /// A `sendToChat` message can land in a chat that has no instance of its own.
  static Future<WebxdcCardInstance?> instanceRow(String instanceId) async {
    final row = await rust_webxdc.webxdcCardInstance(
      id: instanceId,
      transaction: currentDatabaseSession(),
    );
    if (row != null) _instanceCache[instanceId] = row;
    return row;
  }

  static Stream<WebxdcCardInstance?> watchInstance(String instanceId) {
    return watchRustDatabase(
      (control) =>
          rust_webxdc.watchWebxdcCard(id: instanceId, control: control),
    ).map((row) {
      if (row != null) _instanceCache[instanceId] = row;
      return row;
    });
  }

  /// Only changes to the open instance's serial cross the bridge.
  static Stream<void> watchUpdates(String instanceId) => watchRustDatabase(
    (control) =>
        rust_webxdc.watchWebxdcSerial(id: instanceId, control: control),
  ).map((_) {});
}

/// Clearing a webview origin is the platform's job; the channel is declared
/// here so the service can finish a deletion without reaching into the view
/// layer.
abstract final class WebxdcWebviewStorage {
  static Future<void> Function(String origin)? clear;

  /// Whether a cleaner was registered to clear [origin].
  static Future<bool> clearOrigin(String origin) async {
    final clear = WebxdcWebviewStorage.clear;
    if (clear == null) {
      Log.warn('no webview storage cleaner registered, $origin kept its data');
      return false;
    }
    await clear(origin);
    return true;
  }
}
