import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:twonly/core/database/app/contacts/table.dart';
import 'package:twonly/locator.dart';
import 'package:twonly/src/services/key_verification.service.dart';
import 'package:twonly/src/utils/contact_name.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/utils/qr.utils.dart';

class ProfileQrCodeComp extends StatefulWidget {
  const ProfileQrCodeComp({
    this.size = 250,
    this.showAvatar = true,
    super.key,
  });

  final double size;
  final bool showAvatar;

  static Future<void> showSheet(
    BuildContext context, {
    Contact? contact,
    bool openToVerify = false,
  }) async {
    StreamSubscription<void>? subscription;

    if (openToVerify) {
      subscription = KeyVerificationService.onVerificationSuccessClose.listen((
        _,
      ) {
        if (context.mounted) {
          KeyVerificationService.closeVerificationFlows(context);
        }
      });
    }

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (context) {
          return Container(
            decoration: BoxDecoration(
              color: context.color.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: double.infinity),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.color.onSurface.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  openToVerify
                      ? (contact != null
                            ? context.lang.letUserScanQrCode(
                                getContactDisplayName(contact),
                              )
                            : context.lang.letFriendScanQrToVerify)
                      : (contact != null
                            ? context.lang.letUserScanQrCode(
                                getContactDisplayName(contact),
                              )
                            : context.lang.addContactQrSheetSubtext),
                  style: TextStyle(
                    fontSize: 14,
                    color: context.color.onSurface.withValues(alpha: 0.6),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                const ProfileQrCodeComp(),
                const SizedBox(height: 34),
              ],
            ),
          );
        },
      );
    } finally {
      await subscription?.cancel();
    }
  }

  @override
  State<ProfileQrCodeComp> createState() => _ProfileQrCodeCompState();
}

class _ProfileQrCodeCompState extends State<ProfileQrCodeComp> {
  String? _qrCode;
  Uint8List? _userAvatar;
  bool _isLoading = true;

  /// New contacts are only accepted automatically for five minutes after the
  /// code was created, so a code that stays open is replaced before that.
  static const Duration _refreshInterval = Duration(minutes: 4);
  Timer? _refreshTimer;
  late final AppLifecycleListener _lifecycleListener;
  DateTime? _createdAt;

  @override
  void initState() {
    super.initState();
    _loadData();
    _startRefreshTimer();
    // Timers stand still while the app is suspended.
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        final createdAt = _createdAt;
        if (createdAt != null &&
            clock.now().difference(createdAt) >= _refreshInterval) {
          _startRefreshTimer();
          _refreshCode();
        }
      },
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _lifecycleListener.dispose();
    super.dispose();
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(_refreshInterval, (_) => _refreshCode());
  }

  Future<void> _refreshCode() async {
    try {
      final createdAt = clock.now();
      final qr = await QrCodeUtils.publicProfileLink();
      if (!mounted) return;
      setState(() {
        _qrCode = qr;
        _createdAt = createdAt;
      });
    } catch (error) {
      // The shown code still verifies, it only no longer connects on its own.
      Log.warn('Could not refresh the profile QR code: $error');
    }
  }

  Future<void> _loadData() async {
    final createdAt = clock.now();
    final qr = await QrCodeUtils.publicProfileLink();
    Uint8List? avatarBytes;
    if (widget.showAvatar) {
      final avatarPath = await RustApi.currentUserAvatarPath();
      if (avatarPath != null) {
        avatarBytes = await File(avatarPath).readAsBytes();
      } else {
        final data = await rootBundle.load('assets/images/default_avatar.png');
        avatarBytes = data.buffer.asUint8List();
      }
    }
    if (mounted) {
      setState(() {
        _qrCode = qr;
        _createdAt = createdAt;
        _userAvatar = avatarBytes;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final loaded = !_isLoading && _qrCode != null;
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: loaded
            ? Container(
                key: const ValueKey('qr_code_container'),
                decoration: BoxDecoration(
                  color: context.appColor(AppColor.qrBackground),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: context.color.shadow.withValues(alpha: 0.2),
                      blurRadius: 3,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: QrImageView.withQr(
                  qr: QrCode.fromData(
                    data: _qrCode!,
                    errorCorrectLevel: QrErrorCorrectLevel.M,
                  ),
                  eyeStyle: QrEyeStyle(
                    color: context.appColor(AppColor.qrForeground),
                    borderRadius: 2,
                  ),
                  dataModuleStyle: QrDataModuleStyle(
                    color: context.appColor(AppColor.qrForeground),
                    borderRadius: 2,
                  ),
                  gapless: false,
                  embeddedImage: (widget.showAvatar && _userAvatar != null)
                      ? MemoryImage(_userAvatar!)
                      : null,
                  embeddedImageStyle: QrEmbeddedImageStyle(
                    size: const Size(60, 66),
                    embeddedImageShape: EmbeddedImageShape.square,
                    shapeColor: context.appColor(AppColor.qrBackground),
                    safeArea: true,
                  ),
                  size: widget.size,
                ),
              )
            : const SizedBox.shrink(key: ValueKey('qr_code_placeholder')),
      ),
    );
  }
}
