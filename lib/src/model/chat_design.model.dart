import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// A chat background to choose from. Each has its own light and dark colors,
/// so the names and dates written straight onto it stay readable in either
/// theme. Saved by name: renaming one resets the chats that use it.
enum ChatBackgroundPreset {
  blush([Color(0xFFF9DCDC)], [Color(0xFF3A1F22)]),
  sand([Color(0xFFF5E6CC)], [Color(0xFF35291A)]),
  sage([Color(0xFFDDEBDD)], [Color(0xFF1C2F22)]),
  mint([Color(0xFFCFF0E4)], [Color(0xFF12322A)]),
  sky([Color(0xFFD6E8FA)], [Color(0xFF162B40)]),
  lavender([Color(0xFFE5DDF7)], [Color(0xFF2A2141)]),
  rose([Color(0xFFF8D9EA)], [Color(0xFF3B1C2F)]),
  stone([Color(0xFFE2E4E8)], [Color(0xFF24272C)]),
  sunset(
    [Color(0xFFFFDFC4), Color(0xFFF9CFDC)],
    [Color(0xFF43261A), Color(0xFF35182A)],
  ),
  ocean(
    [Color(0xFFCDEBFA), Color(0xFFD3DAF9)],
    [Color(0xFF0F3142), Color(0xFF1B2148)],
  ),
  meadow(
    [Color(0xFFE9F3C5), Color(0xFFC6EBD6)],
    [Color(0xFF2B3415), Color(0xFF12332A)],
  ),
  aurora(
    [Color(0xFFD0F1EA), Color(0xFFE6D8F8)],
    [Color(0xFF10352F), Color(0xFF2F1D46)],
  );

  const ChatBackgroundPreset(this.light, this.dark);

  /// One color, or the top and bottom of a gradient.
  final List<Color> light;
  final List<Color> dark;

  List<Color> resolve(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// The bubble colors offered next to the custom one.
const chatBubblePresets = [
  Color(0xFF32BE80),
  Color(0xFF3A76F0),
  Color(0xFF6B5CE0),
  Color(0xFFB04BC4),
  Color(0xFFD6457E),
  Color(0xFFD4473B),
  Color(0xFFE08A2C),
  Color(0xFFF2C94C),
  Color(0xFF1F8A8A),
  Color(0xFF5B6770),
];

/// How one chat looks on this device. Saved with the chat as JSON; whatever
/// is null keeps the look of the app.
@immutable
class ChatDesign {
  const ChatDesign({
    this.sentBubble,
    this.receivedBubble,
    this.preset,
    this.image,
    this.blurImage = false,
  });

  /// Reads what [toJson] wrote. A design this version cannot read, or parts
  /// of it, fall back to the default: a chat must open whatever it says.
  factory ChatDesign.parse(String? json) {
    if (json == null) return const ChatDesign();
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      Color? color(String key) => switch (map[key]) {
        final int value => Color(value),
        _ => null,
      };
      return ChatDesign(
        sentBubble: color('sentBubble'),
        receivedBubble: color('receivedBubble'),
        preset: ChatBackgroundPreset.values.asNameMap()[map['preset']],
        image: switch (map['image']) {
          // Only ever a plain file name, see ChatDesignService.
          final String name when !name.contains('/') => name,
          _ => null,
        },
        blurImage: map['blurImage'] == true,
      );
    } on Object {
      return const ChatDesign();
    }
  }

  final Color? sentBubble;
  final Color? receivedBubble;
  final ChatBackgroundPreset? preset;

  /// The name of the background image's file, which wins over [preset].
  final String? image;
  final bool blurImage;

  bool get isDefault => this == const ChatDesign();

  /// Null for the default look.
  String? toJson() => isDefault
      ? null
      : jsonEncode({
          'sentBubble': ?sentBubble?.toARGB32(),
          'receivedBubble': ?receivedBubble?.toARGB32(),
          'preset': ?preset?.name,
          'image': ?image,
          if (blurImage) 'blurImage': true,
        });

  ChatDesign withSentBubble(Color? color) => ChatDesign(
    sentBubble: color,
    receivedBubble: receivedBubble,
    preset: preset,
    image: image,
    blurImage: blurImage,
  );

  ChatDesign withReceivedBubble(Color? color) => ChatDesign(
    sentBubble: sentBubble,
    receivedBubble: color,
    preset: preset,
    image: image,
    blurImage: blurImage,
  );

  /// Replaces the whole background: a preset, an image, or neither.
  ChatDesign withBackground({
    ChatBackgroundPreset? preset,
    String? image,
    bool blurImage = false,
  }) => ChatDesign(
    sentBubble: sentBubble,
    receivedBubble: receivedBubble,
    preset: preset,
    image: image,
    blurImage: blurImage,
  );

  @override
  bool operator ==(Object other) =>
      other is ChatDesign &&
      other.sentBubble == sentBubble &&
      other.receivedBubble == receivedBubble &&
      other.preset == preset &&
      other.image == image &&
      other.blurImage == blurImage;

  @override
  int get hashCode =>
      Object.hash(sentBubble, receivedBubble, preset, image, blurImage);
}
