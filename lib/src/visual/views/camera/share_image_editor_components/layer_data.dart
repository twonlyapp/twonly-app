import 'dart:typed_data';

import 'package:hand_signature/signature.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twonly/core/bridge/api.dart';
import 'package:twonly/src/visual/helpers/screenshot.helper.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/image_item.dart';
import 'package:twonly/src/visual/views/camera/share_image_editor_components/layers/link_preview/parser/base.dart';

typedef EditorColorSampler = Color? Function(Offset position, Size editorSize);
typedef EditorColorSamplerLoader = Future<EditorColorSampler?> Function();

/// Layer class with some common properties
class Layer {
  Layer({
    required this.key,
    this.offset = Offset.zero,
    this.opacity = 1,
    this.isEditing = false,
    this.isDeleted = false,
    this.hasCustomActionButtons = false,
    this.showCustomButtons = true,
    this.rotation = 0,
    this.scale = 1,
  });
  Key key;
  Offset offset;
  double rotation;
  double scale;
  double opacity;
  bool isEditing;
  bool isDeleted;
  bool hasCustomActionButtons;
  bool showCustomButtons;
}

class BackgroundLayerData extends Layer {
  BackgroundLayerData({
    required super.key,
    required this.image,
  });
  ImageItem image;

  /// How the user zoomed, moved and rotated the image with two fingers.
  final ValueNotifier<BackgroundTransform> transform = ValueNotifier(
    BackgroundTransform.identity,
  );

  bool get isTransformed => transform.value != BackgroundTransform.identity;
}

/// Places the background image relative to its contained, centered position.
@immutable
class BackgroundTransform {
  const BackgroundTransform({
    this.offset = Offset.zero,
    this.scale = 1,
    this.rotation = 0,
  });

  static const identity = BackgroundTransform();

  final Offset offset;
  final double scale;
  final double rotation;

  @override
  bool operator ==(Object other) =>
      other is BackgroundTransform &&
      other.offset == offset &&
      other.scale == scale &&
      other.rotation == rotation;

  @override
  int get hashCode => Object.hash(offset, scale, rotation);
}

class LinkPreviewLayerData extends Layer {
  LinkPreviewLayerData({
    required super.key,
    required this.link,
  });
  Uri link;
  Metadata? metadata;
  bool error = false;
}

class FilterLayerData extends Layer {
  FilterLayerData({
    required super.key,
    this.flashbackLabel,
  }) : page = flashbackLabel == null ? 1 : 2;

  /// Page 1 is "no filter". A shared flashback starts on its own filter,
  /// which comes right after it.
  int page;

  /// "One year ago", ... when a flashback memory is shared.
  final String? flashbackLabel;

  /// Whether the location filter is the selected page.
  bool locationSelected = false;

  /// The location filter's fix, once it arrived.
  FilterLocation? location;

  /// Started with the editor, so the fix is usually there before the user
  /// swipes to the location filter.
  Future<FilterLocation?>? locationRequest;

  /// The location card, to measure where the receiver draws the map.
  final GlobalKey locationCardKey = GlobalKey();

  /// The map's selected center and zoom, retained across filter changes.
  CameraPosition? locationCamera;

  /// False while the editor captures the media. The location card never ends
  /// up in the pixels; the receiver draws the map from the sent coordinates.
  final showLocationCard = ValueNotifier<bool>(true);

  /// Where the user moved the date and time clock, relative to its default
  /// spot, and how they scaled and rotated it.
  Offset clockOffset = Offset.zero;
  double clockScale = 1;
  double clockRotation = 0;
}

class EmojiLayerData extends Layer {
  EmojiLayerData({
    required super.key,
    this.text = '',
    this.size = 94,
    super.offset,
    super.opacity,
    super.rotation,
    super.scale,
    super.isEditing,
  });
  String text;
  double size;
}

abstract class TransformableStickerLayerData extends Layer {
  TransformableStickerLayerData({
    required super.key,
    this.size = 160,
    super.offset,
    super.opacity,
    super.rotation,
    super.scale,
    super.isEditing,
  });

  double size;
}

class StickerLayerData extends TransformableStickerLayerData {
  StickerLayerData({
    required super.key,
    required this.webp,
    required this.contentHash,
    required this.width,
    required this.height,
    super.size,
    super.offset,
    super.opacity,
    super.rotation,
    super.scale,
    super.isEditing,
  });

  final Uint8List webp;
  final String contentHash;
  final int width;
  final int height;
}

/// The dual camera's second picture, shown small on top of the photo. It is
/// moved, scaled, rotated and deleted like a sticker; a tap swaps it with the
/// photo.
class DualCameraInsetLayerData extends TransformableStickerLayerData {
  DualCameraInsetLayerData({
    required super.key,
    required this.picture,
    required this.widthFactor,
  });

  /// Holds a decoded image.
  ScreenshotImageHelper picture;

  /// Share of the editor's width the inset starts with, as in the camera.
  final double widthFactor;

  /// Whether [place] set the starting size and position.
  bool placed = false;

  /// Puts the inset where the camera showed it: in the top left corner, at
  /// the same share of the width.
  void place(double editorWidth) {
    // The sticker layer keeps this much room around the picture to grab it.
    const grabPadding = 36.0;
    const margin = 12.0;
    size = editorWidth * widthFactor * 16 / 9;
    offset = const Offset(margin - grabPadding, margin - grabPadding);
    placed = true;
  }

  /// Set by the editor: swaps the inset with the photo.
  VoidCallback? onTap;
}

class TextLayerData extends Layer {
  TextLayerData({
    required super.key,
    required this.textLayersBefore,
    this.text = '',
    super.offset,
    super.opacity,
    super.rotation,
    super.scale,
    super.isEditing = true,
  });
  String text;
  int textLayersBefore;
}

class DrawLayerData extends Layer {
  DrawLayerData({
    required super.key,
    this.colorSamplerLoader,
    super.offset,
    super.opacity,
    super.rotation,
    super.scale,
    super.hasCustomActionButtons = true,
    super.isEditing = true,
  });
  final EditorColorSamplerLoader? colorSamplerLoader;
  final control = HandSignatureControl(
    // ignore: prefer_const_constructors
    setup: () => SignaturePathSetup(
      args: {
        'color': null,
      },
    ),
  );
}
