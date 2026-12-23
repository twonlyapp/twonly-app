import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/src/visual/elements/svg_icon.element.dart';

/// Monochrome assets. Only directional actions mirror in right-to-left layouts.
enum MyIcons {
  accessTime('access_time'),
  accessTimeFilledOutlined('access_time_filled_outlined'),
  accountCircle('account_circle'),
  accountCircleFilled('account_circle_filled'),
  add('add'),
  addModeratorRounded('add_moderator_rounded'),
  addPhotoAlternateOutlined('add_photo_alternate_outlined'),
  addReactionOutlined('add_reaction_outlined'),
  alternateEmail('alternate_email'),
  announcement('announcement'),
  appsRounded('apps_rounded'),
  archiveOutlined('archive_outlined'),
  arrowBack('arrow_back', matchTextDirection: true),
  arrowBackIosNewRounded(
    'arrow_back_ios_new_rounded',
    matchTextDirection: true,
  ),
  arrowForwardRounded('arrow_forward_rounded', matchTextDirection: true),
  autoAwesomeRounded('auto_awesome_rounded'),
  backspace('backspace', matchTextDirection: true),
  batteryAlertOutlined('battery_alert_outlined'),
  batteryFullOutlined('battery_full_outlined'),
  blockRounded('block_rounded'),
  boltRounded('bolt_rounded'),
  brokenImage('broken_image'),
  brokenImageOutlined('broken_image_outlined'),
  bug('bug'),
  buildRounded('build_rounded'),
  cakeOutlined('cake_outlined'),
  calendarDay('calendar_day'),
  camera('camera'),
  cameraFilled('camera_filled'),
  chatBubble('chat_bubble'),
  chatBubbleRound('chat_bubble_round'),
  chats('chats'),
  chatsFilled('chats_filled'),
  check('check'),
  checkBox('check_box'),
  checkBoxOutlineBlank('check_box_outline_blank'),
  checkCircleOutline('check_circle_outline'),
  checkCircleRounded('check_circle_rounded'),
  checkRounded('check_rounded'),
  chevronDown('chevron_down'),
  chevronLeft('chevron_left', matchTextDirection: true),
  chevronRight('chevron_right', matchTextDirection: true),
  chevronRightRounded('chevron_right_rounded', matchTextDirection: true),
  chevronUp('chevron_up'),
  circle('circle'),
  circleOutlined('circle_outlined'),
  close('close'),
  closeRounded('close_rounded'),
  cloudDoneOutlined('cloud_done_outlined'),
  cloudDoneRounded('cloud_done_rounded'),
  cloudDownload('cloud_download'),
  cloudOffOutlined('cloud_off_outlined'),
  cloudOffRounded('cloud_off_rounded'),
  cloudOutlined('cloud_outlined'),
  cloudQueueRounded('cloud_queue_rounded'),
  cloudRounded('cloud_rounded'),
  cloudUploadOutlined('cloud_upload_outlined'),
  cloudUploadRounded('cloud_upload_rounded'),
  code('code'),
  colorizeRounded('colorize_rounded'),
  contentCutRounded('content_cut_rounded'),
  contract('contract'),
  copy('copy'),
  cropSquare('crop_square'),
  delete('delete'),
  deleteOutline('delete_outline'),
  deleteOutlineRounded('delete_outline_rounded'),
  deselect('deselect'),
  deselectRounded('deselect_rounded'),
  dialpadRounded('dialpad_rounded'),
  directionsRun('directions_run'),
  doubleCheck('double_check'),
  drawRounded('draw_rounded'),
  dualCamera('dual_camera'),
  dualCameraFilled('dual_camera_filled'),
  edit('edit'),
  editOutlined('edit_outlined'),
  editSquare('edit_square'),
  emailOutlined('email_outlined'),
  emailRounded('email_rounded'),
  emojiSymbols('emoji_symbols'),
  eraser('eraser'),
  errorOutline('error_outline'),
  errorOutlineRounded('error_outline_rounded'),
  errorRounded('error_rounded'),
  eye('eye'),
  eyeFilled('eye_filled'),
  eyeOff('eye_off'),
  family('family'),
  fastfood('fastfood'),
  favorite('favorite'),
  favoriteBorder('favorite_border'),
  fileDownloadOutlined('file_download_outlined'),
  filterListRounded('filter_list_rounded'),
  fingerprint('fingerprint'),
  flag('flag'),
  flashOffRounded('flash_off_rounded'),
  flashOnRounded('flash_on_rounded'),
  folderOpenRounded('folder_open_rounded'),
  formatColorReset('format_color_reset'),
  gamepad('gamepad'),
  gavel('gavel'),
  gppBadOutlined('gpp_bad_outlined'),
  gridViewRounded('grid_view_rounded'),
  groupOutlined('group_outlined'),
  handPointer('hand_pointer'),
  hdOutlined('hd_outlined'),
  hdRounded('hd_rounded'),
  helpCircle('help_circle'),
  historyRounded('history_rounded'),
  hourglassBottomRounded('hourglass_bottom_rounded'),
  hourglassTopRounded('hourglass_top_rounded'),
  imageOutlined('image_outlined'),
  infoOutline('info_outline'),
  infoOutlineRounded('info_outline_rounded'),
  infoRounded('info_rounded'),
  iosShareRounded('ios_share_rounded'),
  keyOffRounded('key_off_rounded'),
  keyRounded('key_rounded'),
  keyboard('keyboard'),
  laptop('laptop'),
  layers('layers'),
  lightbulbOutline('lightbulb_outline'),
  linkOff('link_off'),
  locationCity('location_city'),
  locationOffOutlined('location_off_outlined'),
  locationOnOutlined('location_on_outlined'),
  locationOnRounded('location_on_rounded'),
  locationSearchingRounded('location_searching_rounded'),
  lock('lock'),
  lockClockRounded('lock_clock_rounded'),
  lockOpenRounded('lock_open_rounded'),
  lockOutlineRounded('lock_outline_rounded'),
  lockRounded('lock_rounded'),
  logOut('log_out', matchTextDirection: true),
  manageAccountsRounded('manage_accounts_rounded'),
  mapOutlined('map_outlined'),
  mapPin('map_pin'),
  mastodon('mastodon'),
  mediaLibrary('media_library'),
  mediaLibraryFilled('media_library_filled'),
  micOffRounded('mic_off_rounded'),
  microphone('microphone'),
  moreHorizontal('more_horizontal'),
  moreVertical('more_vertical'),
  myLocation('my_location'),
  notes('notes'),
  notifications('notifications'),
  notificationsActiveRounded('notifications_active_rounded'),
  notificationsOffOutlined('notifications_off_outlined'),
  openInNew('open_in_new', matchTextDirection: true),
  paletteOutlined('palette_outlined'),
  pauseCircle('pause_circle'),
  pauseRounded('pause_rounded'),
  peopleOutline('people_outline'),
  peopleOutlineRounded('people_outline_rounded'),
  permCameraMic('perm_camera_mic'),
  personAddAlt1Outlined('person_add_alt_1_outlined'),
  personAddRounded('person_add_rounded'),
  personEdit('person_edit'),
  personOffRounded('person_off_rounded'),
  personOutline('person_outline'),
  personPinCircleOutlined('person_pin_circle_outlined'),
  personRemove('person_remove'),
  pets('pets'),
  phonelinkEraseOutlined('phonelink_erase_outlined'),
  photoAlbumOutlined('photo_album_outlined'),
  photoLibraryOutlined('photo_library_outlined'),
  photoLibraryRounded('photo_library_rounded'),
  pieChart('pie_chart'),
  pin('pin'),
  pinOff('pin_off'),
  pinOutlined('pin_outlined'),
  playArrowRounded('play_arrow_rounded'),
  playCircle('play_circle'),
  playCircleOutline('play_circle_outline'),
  puzzle('puzzle'),
  qrCodeScannerRounded('qr_code_scanner_rounded'),
  redo('redo', matchTextDirection: true),
  refresh('refresh'),
  refreshRounded('refresh_rounded'),
  repeat('repeat'),
  repeatOneRounded('repeat_one_rounded'),
  repeatRounded('repeat_rounded'),
  replay('replay'),
  reply('reply', matchTextDirection: true),
  restartAltRounded('restart_alt_rounded'),
  restoreRounded('restore_rounded'),
  rotateRight('rotate_right'),
  save('save'),
  schedule('schedule'),
  scheduleRounded('schedule_rounded'),
  science('science'),
  search('search'),
  selectAll('select_all'),
  selectAllRounded('select_all_rounded'),
  send('send', matchTextDirection: true),
  sendOutlined('send_outlined', matchTextDirection: true),
  settingsOutlined('settings_outlined'),
  shareOutlined('share_outlined'),
  shieldHeart('shield_heart'),
  shieldRounded('shield_rounded'),
  shuffle('shuffle'),
  smartphoneRounded('smartphone_rounded'),
  sortRounded('sort_rounded', matchTextDirection: true),
  squareRounded('square_rounded'),
  starBorder('star_border'),
  starRounded('star_rounded'),
  stickyNote('sticky_note'),
  sun('sun'),
  switchCamera('switch_camera'),
  syncRounded('sync_rounded'),
  tag('tag'),
  tagFaces('tag_faces'),
  textFieldsRounded('text_fields_rounded'),
  timerOutlined('timer_outlined'),
  trendingUpRounded('trending_up_rounded', matchTextDirection: true),
  trophy('trophy'),
  tuneRounded('tune_rounded'),
  twitter('twitter'),
  unarchiveOutlined('unarchive_outlined'),
  undo('undo', matchTextDirection: true),
  volumeOffRounded('volume_off_rounded'),
  volumeUpRounded('volume_up_rounded'),
  warningAmberOutlined('warning_amber_outlined'),
  warningAmberRounded('warning_amber_rounded'),
  widgetsOutlined('widgets_outlined'),
  widgetsRounded('widgets_rounded'),
  workspacePremiumRounded('workspace_premium_rounded'),
  youtube('youtube');

  const MyIcons(String name, {this.matchTextDirection = false})
    : assetPath = 'assets/icons/$name.svg';

  final String assetPath;
  final bool matchTextDirection;
}

/// An SVG that follows the surrounding [IconTheme], including button states.
class MyIcon extends StatelessWidget {
  const MyIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.shadows,
    this.semanticLabel,
    this.textDirection,
    this.applyTextScaling,
  });

  final MyIcons icon;
  final double? size;
  final Color? color;
  final List<Shadow>? shadows;
  final String? semanticLabel;
  final TextDirection? textDirection;
  final bool? applyTextScaling;

  static const actionIconTheme = ActionIconThemeData(
    backButtonIconBuilder: _back,
    closeButtonIconBuilder: _close,
  );

  static Widget _back(BuildContext context) {
    final platform = Theme.of(context).platform;
    final apple =
        !kIsWeb &&
        (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS);
    return MyIcon(
      apple ? MyIcons.arrowBackIosNewRounded : MyIcons.arrowBack,
      semanticLabel: defaultTargetPlatform == TargetPlatform.android
          ? MaterialLocalizations.of(context).backButtonTooltip
          : null,
    );
  }

  static Widget _close(BuildContext context) => MyIcon(
    MyIcons.close,
    semanticLabel: defaultTargetPlatform == TargetPlatform.android
        ? MaterialLocalizations.of(context).closeButtonTooltip
        : null,
  );

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final baseSize = size ?? theme.size ?? 24;
    final dimension = (applyTextScaling ?? theme.applyTextScaling ?? false)
        ? MediaQuery.textScalerOf(context).scale(baseSize)
        : baseSize;
    final tint = color ?? theme.color!;
    final opacity = theme.opacity ?? 1;
    final effects = shadows ?? theme.shadows;

    Widget glyph(Color color, {bool blur = false}) => SvgIcon(
      assetPath: icon.assetPath,
      size: dimension,
      color: color,
      // Blur one silhouette so individual SVG paths can't cast boxy shadows.
      renderingStrategy: blur ? .raster : .picture,
    );

    var child = glyph(
      opacity == 1 ? tint : tint.withValues(alpha: tint.a * opacity),
    );
    if (effects != null && effects.isNotEmpty) {
      child = Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          for (final shadow in effects)
            Transform.translate(
              offset: shadow.offset,
              child: ImageFiltered(
                enabled: shadow.blurRadius > 0,
                imageFilter: ImageFilter.blur(
                  sigmaX: shadow.blurSigma,
                  sigmaY: shadow.blurSigma,
                  tileMode: TileMode.decal,
                ),
                child: glyph(shadow.color, blur: shadow.blurRadius > 0),
              ),
            ),
          child,
        ],
      );
    }
    if (icon.matchTextDirection &&
        (textDirection ?? Directionality.of(context)) == TextDirection.rtl) {
      child = Transform.flip(flipX: true, child: child);
    }
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: dimension,
        child: Center(child: child),
      ),
    );
  }
}
