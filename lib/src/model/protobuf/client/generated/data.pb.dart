// This is a generated file - do not edit.
//
// Generated from data.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

import 'data.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'data.pbenum.dart';

class SharedContact extends $pb.GeneratedMessage {
  factory SharedContact({
    $fixnum.Int64? userId,
    $core.List<$core.int>? publicIdentityKey,
    $core.String? displayName,
    $core.bool? personallyVerified,
  }) {
    final result = create();
    if (userId != null) result.userId = userId;
    if (publicIdentityKey != null) result.publicIdentityKey = publicIdentityKey;
    if (displayName != null) result.displayName = displayName;
    if (personallyVerified != null)
      result.personallyVerified = personallyVerified;
    return result;
  }

  SharedContact._();

  factory SharedContact.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory SharedContact.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SharedContact',
      createEmptyInstance: create)
    ..aInt64(1, _omitFieldNames ? '' : 'userId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'publicIdentityKey', $pb.PbFieldType.OY)
    ..aOS(3, _omitFieldNames ? '' : 'displayName')
    ..aOB(4, _omitFieldNames ? '' : 'personallyVerified')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SharedContact clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SharedContact copyWith(void Function(SharedContact) updates) =>
      super.copyWith((message) => updates(message as SharedContact))
          as SharedContact;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static SharedContact create() => SharedContact._();
  @$core.override
  SharedContact createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static SharedContact getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SharedContact>(create);
  static SharedContact? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get userId => $_getI64(0);
  @$pb.TagNumber(1)
  set userId($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get publicIdentityKey => $_getN(1);
  @$pb.TagNumber(2)
  set publicIdentityKey($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPublicIdentityKey() => $_has(1);
  @$pb.TagNumber(2)
  void clearPublicIdentityKey() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get displayName => $_getSZ(2);
  @$pb.TagNumber(3)
  set displayName($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDisplayName() => $_has(2);
  @$pb.TagNumber(3)
  void clearDisplayName() => $_clearField(3);

  /// The sender verified this key themselves. Sharing alone is no vouch.
  @$pb.TagNumber(4)
  $core.bool get personallyVerified => $_getBF(3);
  @$pb.TagNumber(4)
  set personallyVerified($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasPersonallyVerified() => $_has(3);
  @$pb.TagNumber(4)
  void clearPersonallyVerified() => $_clearField(4);
}

class AdditionalMessageData extends $pb.GeneratedMessage {
  factory AdditionalMessageData({
    AdditionalMessageData_Type? type,
    $core.String? link,
    $core.Iterable<SharedContact>? contacts,
    $fixnum.Int64? restoredFlameCounter,
    $fixnum.Int64? askAboutUserId,
    WebxdcApp? webxdcApp,
    WebxdcUpdate? webxdcUpdate,
    WebxdcOrigin? webxdcOrigin,
    WebxdcSyncChunk? webxdcSync,
    WebxdcSyncRequest? webxdcSyncRequest,
    StickerData? sticker,
    LiveLocationData? liveLocation,
    VacationData? vacation,
    PhotoLocationData? photoLocation,
    $fixnum.Int64? storyExpiresAtMs,
  }) {
    final result = create();
    if (type != null) result.type = type;
    if (link != null) result.link = link;
    if (contacts != null) result.contacts.addAll(contacts);
    if (restoredFlameCounter != null)
      result.restoredFlameCounter = restoredFlameCounter;
    if (askAboutUserId != null) result.askAboutUserId = askAboutUserId;
    if (webxdcApp != null) result.webxdcApp = webxdcApp;
    if (webxdcUpdate != null) result.webxdcUpdate = webxdcUpdate;
    if (webxdcOrigin != null) result.webxdcOrigin = webxdcOrigin;
    if (webxdcSync != null) result.webxdcSync = webxdcSync;
    if (webxdcSyncRequest != null) result.webxdcSyncRequest = webxdcSyncRequest;
    if (sticker != null) result.sticker = sticker;
    if (liveLocation != null) result.liveLocation = liveLocation;
    if (vacation != null) result.vacation = vacation;
    if (photoLocation != null) result.photoLocation = photoLocation;
    if (storyExpiresAtMs != null) result.storyExpiresAtMs = storyExpiresAtMs;
    return result;
  }

  AdditionalMessageData._();

  factory AdditionalMessageData.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory AdditionalMessageData.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'AdditionalMessageData',
      createEmptyInstance: create)
    ..aE<AdditionalMessageData_Type>(1, _omitFieldNames ? '' : 'type',
        enumValues: AdditionalMessageData_Type.values)
    ..aOS(2, _omitFieldNames ? '' : 'link')
    ..pPM<SharedContact>(3, _omitFieldNames ? '' : 'contacts',
        subBuilder: SharedContact.create)
    ..aInt64(4, _omitFieldNames ? '' : 'restoredFlameCounter')
    ..aInt64(5, _omitFieldNames ? '' : 'askAboutUserId')
    ..aOM<WebxdcApp>(6, _omitFieldNames ? '' : 'webxdcApp',
        subBuilder: WebxdcApp.create)
    ..aOM<WebxdcUpdate>(7, _omitFieldNames ? '' : 'webxdcUpdate',
        subBuilder: WebxdcUpdate.create)
    ..aOM<WebxdcOrigin>(8, _omitFieldNames ? '' : 'webxdcOrigin',
        subBuilder: WebxdcOrigin.create)
    ..aOM<WebxdcSyncChunk>(9, _omitFieldNames ? '' : 'webxdcSync',
        subBuilder: WebxdcSyncChunk.create)
    ..aOM<WebxdcSyncRequest>(10, _omitFieldNames ? '' : 'webxdcSyncRequest',
        subBuilder: WebxdcSyncRequest.create)
    ..aOM<StickerData>(11, _omitFieldNames ? '' : 'sticker',
        subBuilder: StickerData.create)
    ..aOM<LiveLocationData>(12, _omitFieldNames ? '' : 'liveLocation',
        subBuilder: LiveLocationData.create)
    ..aOM<VacationData>(13, _omitFieldNames ? '' : 'vacation',
        subBuilder: VacationData.create)
    ..aOM<PhotoLocationData>(14, _omitFieldNames ? '' : 'photoLocation',
        subBuilder: PhotoLocationData.create)
    ..aInt64(15, _omitFieldNames ? '' : 'storyExpiresAtMs')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AdditionalMessageData clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AdditionalMessageData copyWith(
          void Function(AdditionalMessageData) updates) =>
      super.copyWith((message) => updates(message as AdditionalMessageData))
          as AdditionalMessageData;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static AdditionalMessageData create() => AdditionalMessageData._();
  @$core.override
  AdditionalMessageData createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static AdditionalMessageData getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<AdditionalMessageData>(create);
  static AdditionalMessageData? _defaultInstance;

  @$pb.TagNumber(1)
  AdditionalMessageData_Type get type => $_getN(0);
  @$pb.TagNumber(1)
  set type(AdditionalMessageData_Type value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get link => $_getSZ(1);
  @$pb.TagNumber(2)
  set link($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLink() => $_has(1);
  @$pb.TagNumber(2)
  void clearLink() => $_clearField(2);

  @$pb.TagNumber(3)
  $pb.PbList<SharedContact> get contacts => $_getList(2);

  @$pb.TagNumber(4)
  $fixnum.Int64 get restoredFlameCounter => $_getI64(3);
  @$pb.TagNumber(4)
  set restoredFlameCounter($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasRestoredFlameCounter() => $_has(3);
  @$pb.TagNumber(4)
  void clearRestoredFlameCounter() => $_clearField(4);

  @$pb.TagNumber(5)
  $fixnum.Int64 get askAboutUserId => $_getI64(4);
  @$pb.TagNumber(5)
  set askAboutUserId($fixnum.Int64 value) => $_setInt64(4, value);
  @$pb.TagNumber(5)
  $core.bool hasAskAboutUserId() => $_has(4);
  @$pb.TagNumber(5)
  void clearAskAboutUserId() => $_clearField(5);

  @$pb.TagNumber(6)
  WebxdcApp get webxdcApp => $_getN(5);
  @$pb.TagNumber(6)
  set webxdcApp(WebxdcApp value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasWebxdcApp() => $_has(5);
  @$pb.TagNumber(6)
  void clearWebxdcApp() => $_clearField(6);
  @$pb.TagNumber(6)
  WebxdcApp ensureWebxdcApp() => $_ensure(5);

  @$pb.TagNumber(7)
  WebxdcUpdate get webxdcUpdate => $_getN(6);
  @$pb.TagNumber(7)
  set webxdcUpdate(WebxdcUpdate value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasWebxdcUpdate() => $_has(6);
  @$pb.TagNumber(7)
  void clearWebxdcUpdate() => $_clearField(7);
  @$pb.TagNumber(7)
  WebxdcUpdate ensureWebxdcUpdate() => $_ensure(6);

  @$pb.TagNumber(8)
  WebxdcOrigin get webxdcOrigin => $_getN(7);
  @$pb.TagNumber(8)
  set webxdcOrigin(WebxdcOrigin value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasWebxdcOrigin() => $_has(7);
  @$pb.TagNumber(8)
  void clearWebxdcOrigin() => $_clearField(8);
  @$pb.TagNumber(8)
  WebxdcOrigin ensureWebxdcOrigin() => $_ensure(7);

  @$pb.TagNumber(9)
  WebxdcSyncChunk get webxdcSync => $_getN(8);
  @$pb.TagNumber(9)
  set webxdcSync(WebxdcSyncChunk value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasWebxdcSync() => $_has(8);
  @$pb.TagNumber(9)
  void clearWebxdcSync() => $_clearField(9);
  @$pb.TagNumber(9)
  WebxdcSyncChunk ensureWebxdcSync() => $_ensure(8);

  @$pb.TagNumber(10)
  WebxdcSyncRequest get webxdcSyncRequest => $_getN(9);
  @$pb.TagNumber(10)
  set webxdcSyncRequest(WebxdcSyncRequest value) => $_setField(10, value);
  @$pb.TagNumber(10)
  $core.bool hasWebxdcSyncRequest() => $_has(9);
  @$pb.TagNumber(10)
  void clearWebxdcSyncRequest() => $_clearField(10);
  @$pb.TagNumber(10)
  WebxdcSyncRequest ensureWebxdcSyncRequest() => $_ensure(9);

  @$pb.TagNumber(11)
  StickerData get sticker => $_getN(10);
  @$pb.TagNumber(11)
  set sticker(StickerData value) => $_setField(11, value);
  @$pb.TagNumber(11)
  $core.bool hasSticker() => $_has(10);
  @$pb.TagNumber(11)
  void clearSticker() => $_clearField(11);
  @$pb.TagNumber(11)
  StickerData ensureSticker() => $_ensure(10);

  @$pb.TagNumber(12)
  LiveLocationData get liveLocation => $_getN(11);
  @$pb.TagNumber(12)
  set liveLocation(LiveLocationData value) => $_setField(12, value);
  @$pb.TagNumber(12)
  $core.bool hasLiveLocation() => $_has(11);
  @$pb.TagNumber(12)
  void clearLiveLocation() => $_clearField(12);
  @$pb.TagNumber(12)
  LiveLocationData ensureLiveLocation() => $_ensure(11);

  @$pb.TagNumber(13)
  VacationData get vacation => $_getN(12);
  @$pb.TagNumber(13)
  set vacation(VacationData value) => $_setField(13, value);
  @$pb.TagNumber(13)
  $core.bool hasVacation() => $_has(12);
  @$pb.TagNumber(13)
  void clearVacation() => $_clearField(13);
  @$pb.TagNumber(13)
  VacationData ensureVacation() => $_ensure(12);

  @$pb.TagNumber(14)
  PhotoLocationData get photoLocation => $_getN(13);
  @$pb.TagNumber(14)
  set photoLocation(PhotoLocationData value) => $_setField(14, value);
  @$pb.TagNumber(14)
  $core.bool hasPhotoLocation() => $_has(13);
  @$pb.TagNumber(14)
  void clearPhotoLocation() => $_clearField(14);
  @$pb.TagNumber(14)
  PhotoLocationData ensurePhotoLocation() => $_ensure(13);

  /// Absolute story deadline, in Unix milliseconds. Absent on legacy stories
  /// (24 hours). This travels inside the encrypted media message and is stored
  /// with its metadata, so backup/restore preserves the deadline as well.
  @$pb.TagNumber(15)
  $fixnum.Int64 get storyExpiresAtMs => $_getI64(14);
  @$pb.TagNumber(15)
  set storyExpiresAtMs($fixnum.Int64 value) => $_setInt64(14, value);
  @$pb.TagNumber(15)
  $core.bool hasStoryExpiresAtMs() => $_has(14);
  @$pb.TagNumber(15)
  void clearStoryExpiresAtMs() => $_clearField(15);
}

/// The location filter: where the media was taken, and the rectangle the
/// sender left empty for the map. The map is drawn on receipt rather than
/// baked into the pixels. The rectangle is in fractions of the media's width
/// and height, so it fits on every screen size.
class PhotoLocationData extends $pb.GeneratedMessage {
  factory PhotoLocationData({
    $core.double? latitude,
    $core.double? longitude,
    $core.double? accuracy,
    $fixnum.Int64? fixTimestampMs,
    $core.double? mapLeft,
    $core.double? mapTop,
    $core.double? mapWidth,
    $core.double? mapHeight,
    $core.double? mapLatitude,
    $core.double? mapLongitude,
    $core.double? mapZoom,
    $core.bool? hideFilter,
  }) {
    final result = create();
    if (latitude != null) result.latitude = latitude;
    if (longitude != null) result.longitude = longitude;
    if (accuracy != null) result.accuracy = accuracy;
    if (fixTimestampMs != null) result.fixTimestampMs = fixTimestampMs;
    if (mapLeft != null) result.mapLeft = mapLeft;
    if (mapTop != null) result.mapTop = mapTop;
    if (mapWidth != null) result.mapWidth = mapWidth;
    if (mapHeight != null) result.mapHeight = mapHeight;
    if (mapLatitude != null) result.mapLatitude = mapLatitude;
    if (mapLongitude != null) result.mapLongitude = mapLongitude;
    if (mapZoom != null) result.mapZoom = mapZoom;
    if (hideFilter != null) result.hideFilter = hideFilter;
    return result;
  }

  PhotoLocationData._();

  factory PhotoLocationData.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory PhotoLocationData.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PhotoLocationData',
      createEmptyInstance: create)
    ..aD(1, _omitFieldNames ? '' : 'latitude')
    ..aD(2, _omitFieldNames ? '' : 'longitude')
    ..aD(3, _omitFieldNames ? '' : 'accuracy')
    ..aInt64(4, _omitFieldNames ? '' : 'fixTimestampMs')
    ..aD(5, _omitFieldNames ? '' : 'mapLeft')
    ..aD(6, _omitFieldNames ? '' : 'mapTop')
    ..aD(7, _omitFieldNames ? '' : 'mapWidth')
    ..aD(8, _omitFieldNames ? '' : 'mapHeight')
    ..aD(9, _omitFieldNames ? '' : 'mapLatitude')
    ..aD(10, _omitFieldNames ? '' : 'mapLongitude')
    ..aD(11, _omitFieldNames ? '' : 'mapZoom')
    ..aOB(12, _omitFieldNames ? '' : 'hideFilter')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PhotoLocationData clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PhotoLocationData copyWith(void Function(PhotoLocationData) updates) =>
      super.copyWith((message) => updates(message as PhotoLocationData))
          as PhotoLocationData;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static PhotoLocationData create() => PhotoLocationData._();
  @$core.override
  PhotoLocationData createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static PhotoLocationData getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PhotoLocationData>(create);
  static PhotoLocationData? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get latitude => $_getN(0);
  @$pb.TagNumber(1)
  set latitude($core.double value) => $_setDouble(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLatitude() => $_has(0);
  @$pb.TagNumber(1)
  void clearLatitude() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get longitude => $_getN(1);
  @$pb.TagNumber(2)
  set longitude($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLongitude() => $_has(1);
  @$pb.TagNumber(2)
  void clearLongitude() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.double get accuracy => $_getN(2);
  @$pb.TagNumber(3)
  set accuracy($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAccuracy() => $_has(2);
  @$pb.TagNumber(3)
  void clearAccuracy() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get fixTimestampMs => $_getI64(3);
  @$pb.TagNumber(4)
  set fixTimestampMs($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasFixTimestampMs() => $_has(3);
  @$pb.TagNumber(4)
  void clearFixTimestampMs() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.double get mapLeft => $_getN(4);
  @$pb.TagNumber(5)
  set mapLeft($core.double value) => $_setDouble(4, value);
  @$pb.TagNumber(5)
  $core.bool hasMapLeft() => $_has(4);
  @$pb.TagNumber(5)
  void clearMapLeft() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.double get mapTop => $_getN(5);
  @$pb.TagNumber(6)
  set mapTop($core.double value) => $_setDouble(5, value);
  @$pb.TagNumber(6)
  $core.bool hasMapTop() => $_has(5);
  @$pb.TagNumber(6)
  void clearMapTop() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.double get mapWidth => $_getN(6);
  @$pb.TagNumber(7)
  set mapWidth($core.double value) => $_setDouble(6, value);
  @$pb.TagNumber(7)
  $core.bool hasMapWidth() => $_has(6);
  @$pb.TagNumber(7)
  void clearMapWidth() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.double get mapHeight => $_getN(7);
  @$pb.TagNumber(8)
  set mapHeight($core.double value) => $_setDouble(7, value);
  @$pb.TagNumber(8)
  $core.bool hasMapHeight() => $_has(7);
  @$pb.TagNumber(8)
  void clearMapHeight() => $_clearField(8);

  /// Selected map viewport. Absent in older messages, which center on the
  /// location fix at zoom 14. Zoom is relative to a 260 logical pixel card.
  @$pb.TagNumber(9)
  $core.double get mapLatitude => $_getN(8);
  @$pb.TagNumber(9)
  set mapLatitude($core.double value) => $_setDouble(8, value);
  @$pb.TagNumber(9)
  $core.bool hasMapLatitude() => $_has(8);
  @$pb.TagNumber(9)
  void clearMapLatitude() => $_clearField(9);

  @$pb.TagNumber(10)
  $core.double get mapLongitude => $_getN(9);
  @$pb.TagNumber(10)
  set mapLongitude($core.double value) => $_setDouble(9, value);
  @$pb.TagNumber(10)
  $core.bool hasMapLongitude() => $_has(9);
  @$pb.TagNumber(10)
  void clearMapLongitude() => $_clearField(10);

  @$pb.TagNumber(11)
  $core.double get mapZoom => $_getN(10);
  @$pb.TagNumber(11)
  set mapZoom($core.double value) => $_setDouble(10, value);
  @$pb.TagNumber(11)
  $core.bool hasMapZoom() => $_has(10);
  @$pb.TagNumber(11)
  void clearMapZoom() => $_clearField(11);

  /// Include the coordinates for story maps without displaying a filter.
  /// Absent or false keeps the filter visible, including in older messages.
  @$pb.TagNumber(12)
  $core.bool get hideFilter => $_getBF(11);
  @$pb.TagNumber(12)
  set hideFilter($core.bool value) => $_setBool(11, value);
  @$pb.TagNumber(12)
  $core.bool hasHideFilter() => $_has(11);
  @$pb.TagNumber(12)
  void clearHideFilter() => $_clearField(12);
}

/// "On Vacation": the sender's streak with the receiver is frozen from
/// `starts_at_ms` until `ends_at_ms`, the local midnight after the last
/// vacation day. The same start again announces an early end, so it can only
/// shorten the window it names.
class VacationData extends $pb.GeneratedMessage {
  factory VacationData({
    $fixnum.Int64? startsAtMs,
    $fixnum.Int64? endsAtMs,
    $core.String? icon,
  }) {
    final result = create();
    if (startsAtMs != null) result.startsAtMs = startsAtMs;
    if (endsAtMs != null) result.endsAtMs = endsAtMs;
    if (icon != null) result.icon = icon;
    return result;
  }

  VacationData._();

  factory VacationData.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory VacationData.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'VacationData',
      createEmptyInstance: create)
    ..aInt64(1, _omitFieldNames ? '' : 'startsAtMs')
    ..aInt64(2, _omitFieldNames ? '' : 'endsAtMs')
    ..aOS(3, _omitFieldNames ? '' : 'icon')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  VacationData clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  VacationData copyWith(void Function(VacationData) updates) =>
      super.copyWith((message) => updates(message as VacationData))
          as VacationData;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static VacationData create() => VacationData._();
  @$core.override
  VacationData createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static VacationData getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<VacationData>(create);
  static VacationData? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get startsAtMs => $_getI64(0);
  @$pb.TagNumber(1)
  set startsAtMs($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasStartsAtMs() => $_has(0);
  @$pb.TagNumber(1)
  void clearStartsAtMs() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get endsAtMs => $_getI64(1);
  @$pb.TagNumber(2)
  set endsAtMs($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasEndsAtMs() => $_has(1);
  @$pb.TagNumber(2)
  void clearEndsAtMs() => $_clearField(2);

  /// An emoji the receiver shows instead of the flame meanwhile.
  @$pb.TagNumber(3)
  $core.String get icon => $_getSZ(2);
  @$pb.TagNumber(3)
  set icon($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasIcon() => $_has(2);
  @$pb.TagNumber(3)
  void clearIcon() => $_clearField(3);
}

/// One text-message card. Hidden updates replace this payload in place.
class LiveLocationData extends $pb.GeneratedMessage {
  factory LiveLocationData({
    $core.String? sessionId,
    $core.String? messageId,
    $fixnum.Int64? expiresAtMs,
    $fixnum.Int64? updatedAtMs,
    $core.double? latitude,
    $core.double? longitude,
    $core.double? accuracy,
    $core.bool? stopped,
    $fixnum.Int64? fixTimestampMs,
    $core.Iterable<LiveLocationPoint>? history,
  }) {
    final result = create();
    if (sessionId != null) result.sessionId = sessionId;
    if (messageId != null) result.messageId = messageId;
    if (expiresAtMs != null) result.expiresAtMs = expiresAtMs;
    if (updatedAtMs != null) result.updatedAtMs = updatedAtMs;
    if (latitude != null) result.latitude = latitude;
    if (longitude != null) result.longitude = longitude;
    if (accuracy != null) result.accuracy = accuracy;
    if (stopped != null) result.stopped = stopped;
    if (fixTimestampMs != null) result.fixTimestampMs = fixTimestampMs;
    if (history != null) result.history.addAll(history);
    return result;
  }

  LiveLocationData._();

  factory LiveLocationData.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory LiveLocationData.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LiveLocationData',
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'sessionId')
    ..aOS(2, _omitFieldNames ? '' : 'messageId')
    ..aInt64(3, _omitFieldNames ? '' : 'expiresAtMs')
    ..aInt64(4, _omitFieldNames ? '' : 'updatedAtMs')
    ..aD(5, _omitFieldNames ? '' : 'latitude')
    ..aD(6, _omitFieldNames ? '' : 'longitude')
    ..aD(7, _omitFieldNames ? '' : 'accuracy')
    ..aOB(8, _omitFieldNames ? '' : 'stopped')
    ..aInt64(9, _omitFieldNames ? '' : 'fixTimestampMs')
    ..pPM<LiveLocationPoint>(10, _omitFieldNames ? '' : 'history',
        subBuilder: LiveLocationPoint.create)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LiveLocationData clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LiveLocationData copyWith(void Function(LiveLocationData) updates) =>
      super.copyWith((message) => updates(message as LiveLocationData))
          as LiveLocationData;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static LiveLocationData create() => LiveLocationData._();
  @$core.override
  LiveLocationData createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static LiveLocationData getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LiveLocationData>(create);
  static LiveLocationData? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get sessionId => $_getSZ(0);
  @$pb.TagNumber(1)
  set sessionId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSessionId() => $_has(0);
  @$pb.TagNumber(1)
  void clearSessionId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get messageId => $_getSZ(1);
  @$pb.TagNumber(2)
  set messageId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessageId() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessageId() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get expiresAtMs => $_getI64(2);
  @$pb.TagNumber(3)
  set expiresAtMs($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasExpiresAtMs() => $_has(2);
  @$pb.TagNumber(3)
  void clearExpiresAtMs() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get updatedAtMs => $_getI64(3);
  @$pb.TagNumber(4)
  set updatedAtMs($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasUpdatedAtMs() => $_has(3);
  @$pb.TagNumber(4)
  void clearUpdatedAtMs() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.double get latitude => $_getN(4);
  @$pb.TagNumber(5)
  set latitude($core.double value) => $_setDouble(4, value);
  @$pb.TagNumber(5)
  $core.bool hasLatitude() => $_has(4);
  @$pb.TagNumber(5)
  void clearLatitude() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.double get longitude => $_getN(5);
  @$pb.TagNumber(6)
  set longitude($core.double value) => $_setDouble(5, value);
  @$pb.TagNumber(6)
  $core.bool hasLongitude() => $_has(5);
  @$pb.TagNumber(6)
  void clearLongitude() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.double get accuracy => $_getN(6);
  @$pb.TagNumber(7)
  set accuracy($core.double value) => $_setDouble(6, value);
  @$pb.TagNumber(7)
  $core.bool hasAccuracy() => $_has(6);
  @$pb.TagNumber(7)
  void clearAccuracy() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.bool get stopped => $_getBF(7);
  @$pb.TagNumber(8)
  set stopped($core.bool value) => $_setBool(7, value);
  @$pb.TagNumber(8)
  $core.bool hasStopped() => $_has(7);
  @$pb.TagNumber(8)
  void clearStopped() => $_clearField(8);

  @$pb.TagNumber(9)
  $fixnum.Int64 get fixTimestampMs => $_getI64(8);
  @$pb.TagNumber(9)
  set fixTimestampMs($fixnum.Int64 value) => $_setInt64(8, value);
  @$pb.TagNumber(9)
  $core.bool hasFixTimestampMs() => $_has(8);
  @$pb.TagNumber(9)
  void clearFixTimestampMs() => $_clearField(9);

  /// Earlier points, oldest first, so receivers can show the direction of
  /// travel. Older clients ignore this field.
  @$pb.TagNumber(10)
  $pb.PbList<LiveLocationPoint> get history => $_getList(9);
}

class LiveLocationPoint extends $pb.GeneratedMessage {
  factory LiveLocationPoint({
    $core.double? latitude,
    $core.double? longitude,
    $fixnum.Int64? fixTimestampMs,
  }) {
    final result = create();
    if (latitude != null) result.latitude = latitude;
    if (longitude != null) result.longitude = longitude;
    if (fixTimestampMs != null) result.fixTimestampMs = fixTimestampMs;
    return result;
  }

  LiveLocationPoint._();

  factory LiveLocationPoint.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory LiveLocationPoint.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LiveLocationPoint',
      createEmptyInstance: create)
    ..aD(1, _omitFieldNames ? '' : 'latitude')
    ..aD(2, _omitFieldNames ? '' : 'longitude')
    ..aInt64(3, _omitFieldNames ? '' : 'fixTimestampMs')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LiveLocationPoint clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LiveLocationPoint copyWith(void Function(LiveLocationPoint) updates) =>
      super.copyWith((message) => updates(message as LiveLocationPoint))
          as LiveLocationPoint;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static LiveLocationPoint create() => LiveLocationPoint._();
  @$core.override
  LiveLocationPoint createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static LiveLocationPoint getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LiveLocationPoint>(create);
  static LiveLocationPoint? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get latitude => $_getN(0);
  @$pb.TagNumber(1)
  set latitude($core.double value) => $_setDouble(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLatitude() => $_has(0);
  @$pb.TagNumber(1)
  void clearLatitude() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get longitude => $_getN(1);
  @$pb.TagNumber(2)
  set longitude($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLongitude() => $_has(1);
  @$pb.TagNumber(2)
  void clearLongitude() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get fixTimestampMs => $_getI64(2);
  @$pb.TagNumber(3)
  set fixTimestampMs($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasFixTimestampMs() => $_has(2);
  @$pb.TagNumber(3)
  void clearFixTimestampMs() => $_clearField(3);
}

/// A small, self-contained sticker. Keeping the bytes beside the text message
/// makes it available immediately and preserves end-to-end encryption without
/// introducing a second media download lifecycle.
class StickerData extends $pb.GeneratedMessage {
  factory StickerData({
    $core.int? version,
    $core.List<$core.int>? webp,
    $core.List<$core.int>? sha256,
    $core.int? width,
    $core.int? height,
  }) {
    final result = create();
    if (version != null) result.version = version;
    if (webp != null) result.webp = webp;
    if (sha256 != null) result.sha256 = sha256;
    if (width != null) result.width = width;
    if (height != null) result.height = height;
    return result;
  }

  StickerData._();

  factory StickerData.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory StickerData.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'StickerData',
      createEmptyInstance: create)
    ..aI(1, _omitFieldNames ? '' : 'version', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'webp', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'sha256', $pb.PbFieldType.OY)
    ..aI(4, _omitFieldNames ? '' : 'width', fieldType: $pb.PbFieldType.OU3)
    ..aI(5, _omitFieldNames ? '' : 'height', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StickerData clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StickerData copyWith(void Function(StickerData) updates) =>
      super.copyWith((message) => updates(message as StickerData))
          as StickerData;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static StickerData create() => StickerData._();
  @$core.override
  StickerData createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static StickerData getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<StickerData>(create);
  static StickerData? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get version => $_getIZ(0);
  @$pb.TagNumber(1)
  set version($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasVersion() => $_has(0);
  @$pb.TagNumber(1)
  void clearVersion() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get webp => $_getN(1);
  @$pb.TagNumber(2)
  set webp($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasWebp() => $_has(1);
  @$pb.TagNumber(2)
  void clearWebp() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get sha256 => $_getN(2);
  @$pb.TagNumber(3)
  set sha256($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSha256() => $_has(2);
  @$pb.TagNumber(3)
  void clearSha256() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.int get width => $_getIZ(3);
  @$pb.TagNumber(4)
  set width($core.int value) => $_setUnsignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasWidth() => $_has(3);
  @$pb.TagNumber(4)
  void clearWidth() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.int get height => $_getIZ(4);
  @$pb.TagNumber(5)
  set height($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasHeight() => $_has(4);
  @$pb.TagNumber(5)
  void clearHeight() => $_clearField(5);
}

/// A peer-to-peer transfer of existing one-time app state. The encoded payload
/// is split into bounded hidden messages and installed only after every chunk
/// arrived and the digest matches.
class WebxdcSyncChunk extends $pb.GeneratedMessage {
  factory WebxdcSyncChunk({
    $core.String? transferId,
    $core.int? chunkIndex,
    $core.int? chunkCount,
    $core.List<$core.int>? payloadSha256,
    $core.List<$core.int>? payload,
  }) {
    final result = create();
    if (transferId != null) result.transferId = transferId;
    if (chunkIndex != null) result.chunkIndex = chunkIndex;
    if (chunkCount != null) result.chunkCount = chunkCount;
    if (payloadSha256 != null) result.payloadSha256 = payloadSha256;
    if (payload != null) result.payload = payload;
    return result;
  }

  WebxdcSyncChunk._();

  factory WebxdcSyncChunk.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcSyncChunk.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcSyncChunk',
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'transferId')
    ..aI(2, _omitFieldNames ? '' : 'chunkIndex', fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'chunkCount', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'payloadSha256', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'payload', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncChunk clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncChunk copyWith(void Function(WebxdcSyncChunk) updates) =>
      super.copyWith((message) => updates(message as WebxdcSyncChunk))
          as WebxdcSyncChunk;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcSyncChunk create() => WebxdcSyncChunk._();
  @$core.override
  WebxdcSyncChunk createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcSyncChunk getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WebxdcSyncChunk>(create);
  static WebxdcSyncChunk? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get transferId => $_getSZ(0);
  @$pb.TagNumber(1)
  set transferId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasTransferId() => $_has(0);
  @$pb.TagNumber(1)
  void clearTransferId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get chunkIndex => $_getIZ(1);
  @$pb.TagNumber(2)
  set chunkIndex($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasChunkIndex() => $_has(1);
  @$pb.TagNumber(2)
  void clearChunkIndex() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get chunkCount => $_getIZ(2);
  @$pb.TagNumber(3)
  set chunkCount($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasChunkCount() => $_has(2);
  @$pb.TagNumber(3)
  void clearChunkCount() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.List<$core.int> get payloadSha256 => $_getN(3);
  @$pb.TagNumber(4)
  set payloadSha256($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasPayloadSha256() => $_has(3);
  @$pb.TagNumber(4)
  void clearPayloadSha256() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.List<$core.int> get payload => $_getN(4);
  @$pb.TagNumber(5)
  set payload($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasPayload() => $_has(4);
  @$pb.TagNumber(5)
  void clearPayload() => $_clearField(5);
}

class WebxdcSyncRequest extends $pb.GeneratedMessage {
  factory WebxdcSyncRequest() => create();

  WebxdcSyncRequest._();

  factory WebxdcSyncRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcSyncRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcSyncRequest',
      createEmptyInstance: create)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncRequest copyWith(void Function(WebxdcSyncRequest) updates) =>
      super.copyWith((message) => updates(message as WebxdcSyncRequest))
          as WebxdcSyncRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcSyncRequest create() => WebxdcSyncRequest._();
  @$core.override
  WebxdcSyncRequest createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcSyncRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WebxdcSyncRequest>(create);
  static WebxdcSyncRequest? _defaultInstance;
}

class WebxdcSyncPayload extends $pb.GeneratedMessage {
  factory WebxdcSyncPayload({
    $core.Iterable<WebxdcSyncInstance>? instances,
  }) {
    final result = create();
    if (instances != null) result.instances.addAll(instances);
    return result;
  }

  WebxdcSyncPayload._();

  factory WebxdcSyncPayload.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcSyncPayload.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcSyncPayload',
      createEmptyInstance: create)
    ..pPM<WebxdcSyncInstance>(1, _omitFieldNames ? '' : 'instances',
        subBuilder: WebxdcSyncInstance.create)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncPayload clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncPayload copyWith(void Function(WebxdcSyncPayload) updates) =>
      super.copyWith((message) => updates(message as WebxdcSyncPayload))
          as WebxdcSyncPayload;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcSyncPayload create() => WebxdcSyncPayload._();
  @$core.override
  WebxdcSyncPayload createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcSyncPayload getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WebxdcSyncPayload>(create);
  static WebxdcSyncPayload? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<WebxdcSyncInstance> get instances => $_getList(0);
}

class WebxdcSyncInstance extends $pb.GeneratedMessage {
  factory WebxdcSyncInstance({
    $core.String? instanceId,
    $core.String? appId,
    $fixnum.Int64? version,
    $core.String? summary,
    $core.String? document,
    $fixnum.Int64? createdAt,
    $fixnum.Int64? lastUpdateAt,
    $core.Iterable<WebxdcSyncUpdate>? updates,
  }) {
    final result = create();
    if (instanceId != null) result.instanceId = instanceId;
    if (appId != null) result.appId = appId;
    if (version != null) result.version = version;
    if (summary != null) result.summary = summary;
    if (document != null) result.document = document;
    if (createdAt != null) result.createdAt = createdAt;
    if (lastUpdateAt != null) result.lastUpdateAt = lastUpdateAt;
    if (updates != null) result.updates.addAll(updates);
    return result;
  }

  WebxdcSyncInstance._();

  factory WebxdcSyncInstance.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcSyncInstance.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcSyncInstance',
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'instanceId')
    ..aOS(2, _omitFieldNames ? '' : 'appId')
    ..aInt64(3, _omitFieldNames ? '' : 'version')
    ..aOS(4, _omitFieldNames ? '' : 'summary')
    ..aOS(5, _omitFieldNames ? '' : 'document')
    ..aInt64(6, _omitFieldNames ? '' : 'createdAt')
    ..aInt64(7, _omitFieldNames ? '' : 'lastUpdateAt')
    ..pPM<WebxdcSyncUpdate>(8, _omitFieldNames ? '' : 'updates',
        subBuilder: WebxdcSyncUpdate.create)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncInstance clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncInstance copyWith(void Function(WebxdcSyncInstance) updates) =>
      super.copyWith((message) => updates(message as WebxdcSyncInstance))
          as WebxdcSyncInstance;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcSyncInstance create() => WebxdcSyncInstance._();
  @$core.override
  WebxdcSyncInstance createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcSyncInstance getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WebxdcSyncInstance>(create);
  static WebxdcSyncInstance? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get instanceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set instanceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasInstanceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearInstanceId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get appId => $_getSZ(1);
  @$pb.TagNumber(2)
  set appId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAppId() => $_has(1);
  @$pb.TagNumber(2)
  void clearAppId() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get version => $_getI64(2);
  @$pb.TagNumber(3)
  set version($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVersion() => $_has(2);
  @$pb.TagNumber(3)
  void clearVersion() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get summary => $_getSZ(3);
  @$pb.TagNumber(4)
  set summary($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSummary() => $_has(3);
  @$pb.TagNumber(4)
  void clearSummary() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get document => $_getSZ(4);
  @$pb.TagNumber(5)
  set document($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasDocument() => $_has(4);
  @$pb.TagNumber(5)
  void clearDocument() => $_clearField(5);

  @$pb.TagNumber(6)
  $fixnum.Int64 get createdAt => $_getI64(5);
  @$pb.TagNumber(6)
  set createdAt($fixnum.Int64 value) => $_setInt64(5, value);
  @$pb.TagNumber(6)
  $core.bool hasCreatedAt() => $_has(5);
  @$pb.TagNumber(6)
  void clearCreatedAt() => $_clearField(6);

  @$pb.TagNumber(7)
  $fixnum.Int64 get lastUpdateAt => $_getI64(6);
  @$pb.TagNumber(7)
  set lastUpdateAt($fixnum.Int64 value) => $_setInt64(6, value);
  @$pb.TagNumber(7)
  $core.bool hasLastUpdateAt() => $_has(6);
  @$pb.TagNumber(7)
  void clearLastUpdateAt() => $_clearField(7);

  @$pb.TagNumber(8)
  $pb.PbList<WebxdcSyncUpdate> get updates => $_getList(7);
}

class WebxdcSyncUpdate extends $pb.GeneratedMessage {
  factory WebxdcSyncUpdate({
    $core.String? messageId,
    $fixnum.Int64? senderId,
    $core.String? payload,
    $core.String? info,
    $core.String? href,
    $fixnum.Int64? receivedAt,
  }) {
    final result = create();
    if (messageId != null) result.messageId = messageId;
    if (senderId != null) result.senderId = senderId;
    if (payload != null) result.payload = payload;
    if (info != null) result.info = info;
    if (href != null) result.href = href;
    if (receivedAt != null) result.receivedAt = receivedAt;
    return result;
  }

  WebxdcSyncUpdate._();

  factory WebxdcSyncUpdate.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcSyncUpdate.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcSyncUpdate',
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..aInt64(2, _omitFieldNames ? '' : 'senderId')
    ..aOS(3, _omitFieldNames ? '' : 'payload')
    ..aOS(4, _omitFieldNames ? '' : 'info')
    ..aOS(5, _omitFieldNames ? '' : 'href')
    ..aInt64(6, _omitFieldNames ? '' : 'receivedAt')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncUpdate clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcSyncUpdate copyWith(void Function(WebxdcSyncUpdate) updates) =>
      super.copyWith((message) => updates(message as WebxdcSyncUpdate))
          as WebxdcSyncUpdate;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcSyncUpdate create() => WebxdcSyncUpdate._();
  @$core.override
  WebxdcSyncUpdate createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcSyncUpdate getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WebxdcSyncUpdate>(create);
  static WebxdcSyncUpdate? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get senderId => $_getI64(1);
  @$pb.TagNumber(2)
  set senderId($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSenderId() => $_has(1);
  @$pb.TagNumber(2)
  void clearSenderId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get payload => $_getSZ(2);
  @$pb.TagNumber(3)
  set payload($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPayload() => $_has(2);
  @$pb.TagNumber(3)
  void clearPayload() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get info => $_getSZ(3);
  @$pb.TagNumber(4)
  set info($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasInfo() => $_has(3);
  @$pb.TagNumber(4)
  void clearInfo() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get href => $_getSZ(4);
  @$pb.TagNumber(5)
  set href($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasHref() => $_has(4);
  @$pb.TagNumber(5)
  void clearHref() => $_clearField(5);

  @$pb.TagNumber(6)
  $fixnum.Int64 get receivedAt => $_getI64(5);
  @$pb.TagNumber(6)
  set receivedAt($fixnum.Int64 value) => $_setInt64(5, value);
  @$pb.TagNumber(6)
  $core.bool hasReceivedAt() => $_has(5);
  @$pb.TagNumber(6)
  void clearReceivedAt() => $_clearField(6);
}

/// Attached to a message a webxdc app asked the user to send, so the chat can
/// say which app it came from.
///
/// `instance_id` is the app card in the chat the app runs in, which is not
/// necessarily the chat this message was sent to: the user picks the recipient.
/// `app_id` and `version` are carried as well so the receiver can name and
/// picture the app even when it has no instance of its own.
class WebxdcOrigin extends $pb.GeneratedMessage {
  factory WebxdcOrigin({
    $core.String? instanceId,
    $core.String? appId,
    $fixnum.Int64? version,
    $core.String? notificationContent,
  }) {
    final result = create();
    if (instanceId != null) result.instanceId = instanceId;
    if (appId != null) result.appId = appId;
    if (version != null) result.version = version;
    if (notificationContent != null)
      result.notificationContent = notificationContent;
    return result;
  }

  WebxdcOrigin._();

  factory WebxdcOrigin.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcOrigin.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcOrigin',
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'instanceId')
    ..aOS(2, _omitFieldNames ? '' : 'appId')
    ..aInt64(3, _omitFieldNames ? '' : 'version')
    ..aOS(4, _omitFieldNames ? '' : 'notificationContent')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcOrigin clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcOrigin copyWith(void Function(WebxdcOrigin) updates) =>
      super.copyWith((message) => updates(message as WebxdcOrigin))
          as WebxdcOrigin;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcOrigin create() => WebxdcOrigin._();
  @$core.override
  WebxdcOrigin createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcOrigin getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WebxdcOrigin>(create);
  static WebxdcOrigin? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get instanceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set instanceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasInstanceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearInstanceId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get appId => $_getSZ(1);
  @$pb.TagNumber(2)
  set appId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAppId() => $_has(1);
  @$pb.TagNumber(2)
  void clearAppId() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get version => $_getI64(2);
  @$pb.TagNumber(3)
  set version($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVersion() => $_has(2);
  @$pb.TagNumber(3)
  void clearVersion() => $_clearField(3);

  /// Local presentation metadata on automatic activity rows. Uses the same
  /// recipient-specific text or outcome descriptor as the notification outbox.
  @$pb.TagNumber(4)
  $core.String get notificationContent => $_getSZ(3);
  @$pb.TagNumber(4)
  set notificationContent($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasNotificationContent() => $_has(3);
  @$pb.TagNumber(4)
  void clearNotificationContent() => $_clearField(4);
}

/// The app itself is never sent. Peers resolve the id and version against the
/// twonly store and download the bundle from the API server, so a sender can
/// only point at code that has already been published.
class WebxdcApp extends $pb.GeneratedMessage {
  factory WebxdcApp({
    $core.String? appId,
    $fixnum.Int64? version,
  }) {
    final result = create();
    if (appId != null) result.appId = appId;
    if (version != null) result.version = version;
    return result;
  }

  WebxdcApp._();

  factory WebxdcApp.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcApp.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcApp',
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'appId')
    ..aInt64(2, _omitFieldNames ? '' : 'version')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcApp clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcApp copyWith(void Function(WebxdcApp) updates) =>
      super.copyWith((message) => updates(message as WebxdcApp)) as WebxdcApp;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcApp create() => WebxdcApp._();
  @$core.override
  WebxdcApp createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcApp getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<WebxdcApp>(create);
  static WebxdcApp? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get appId => $_getSZ(0);
  @$pb.TagNumber(1)
  set appId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAppId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAppId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get version => $_getI64(1);
  @$pb.TagNumber(2)
  set version($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasVersion() => $_has(1);
  @$pb.TagNumber(2)
  void clearVersion() => $_clearField(2);
}

class WebxdcUpdate extends $pb.GeneratedMessage {
  factory WebxdcUpdate({
    $core.String? instanceId,
    $core.String? payload,
    $core.String? info,
    $core.String? href,
    $core.String? summary,
    $core.String? document,
    $core.String? notify,
    $core.String? gameStatus,
  }) {
    final result = create();
    if (instanceId != null) result.instanceId = instanceId;
    if (payload != null) result.payload = payload;
    if (info != null) result.info = info;
    if (href != null) result.href = href;
    if (summary != null) result.summary = summary;
    if (document != null) result.document = document;
    if (notify != null) result.notify = notify;
    if (gameStatus != null) result.gameStatus = gameStatus;
    return result;
  }

  WebxdcUpdate._();

  factory WebxdcUpdate.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromBuffer(data, registry);
  factory WebxdcUpdate.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      create()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WebxdcUpdate',
      createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'instanceId')
    ..aOS(2, _omitFieldNames ? '' : 'payload')
    ..aOS(3, _omitFieldNames ? '' : 'info')
    ..aOS(4, _omitFieldNames ? '' : 'href')
    ..aOS(5, _omitFieldNames ? '' : 'summary')
    ..aOS(6, _omitFieldNames ? '' : 'document')
    ..aOS(7, _omitFieldNames ? '' : 'notify')
    ..aOS(8, _omitFieldNames ? '' : 'gameStatus')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcUpdate clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WebxdcUpdate copyWith(void Function(WebxdcUpdate) updates) =>
      super.copyWith((message) => updates(message as WebxdcUpdate))
          as WebxdcUpdate;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static WebxdcUpdate create() => WebxdcUpdate._();
  @$core.override
  WebxdcUpdate createEmptyInstance() => create();
  @$core.pragma('dart2js:noInline')
  static WebxdcUpdate getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WebxdcUpdate>(create);
  static WebxdcUpdate? _defaultInstance;

  /// The message id of the app card this update belongs to.
  @$pb.TagNumber(1)
  $core.String get instanceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set instanceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasInstanceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearInstanceId() => $_clearField(1);

  /// JSON, as the app produced it. Never parsed by twonly.
  @$pb.TagNumber(2)
  $core.String get payload => $_getSZ(1);
  @$pb.TagNumber(2)
  set payload($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPayload() => $_has(1);
  @$pb.TagNumber(2)
  void clearPayload() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get info => $_getSZ(2);
  @$pb.TagNumber(3)
  set info($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasInfo() => $_has(2);
  @$pb.TagNumber(3)
  void clearInfo() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get href => $_getSZ(3);
  @$pb.TagNumber(4)
  set href($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasHref() => $_has(3);
  @$pb.TagNumber(4)
  void clearHref() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get summary => $_getSZ(4);
  @$pb.TagNumber(5)
  set summary($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasSummary() => $_has(4);
  @$pb.TagNumber(5)
  void clearSummary() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.String get document => $_getSZ(5);
  @$pb.TagNumber(6)
  set document($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasDocument() => $_has(5);
  @$pb.TagNumber(6)
  void clearDocument() => $_clearField(6);

  /// JSON map of app-scoped member addresses to notification text or
  /// {"game":"turn"|"won"|"lost"}, localized by the receiving twonly host.
  /// Absent preserves legacy broadcast; an empty map notifies nobody.
  @$pb.TagNumber(7)
  $core.String get notify => $_getSZ(6);
  @$pb.TagNumber(7)
  set notify($core.String value) => $_setString(6, value);
  @$pb.TagNumber(7)
  $core.bool hasNotify() => $_has(6);
  @$pb.TagNumber(7)
  void clearNotify() => $_clearField(7);

  /// Optional per-player chat status, independent of push recipients.
  /// JSON map of member addresses to "played", "turn", "won", "lost", "draw".
  /// An absent player gets the generic played status. Older hosts ignore it.
  @$pb.TagNumber(8)
  $core.String get gameStatus => $_getSZ(7);
  @$pb.TagNumber(8)
  set gameStatus($core.String value) => $_setString(7, value);
  @$pb.TagNumber(8)
  $core.bool hasGameStatus() => $_has(7);
  @$pb.TagNumber(8)
  void clearGameStatus() => $_clearField(8);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
