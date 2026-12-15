import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/core/database/app/groups/table.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/floating_header.comp.dart';
import 'package:twonly/src/visual/components/glass_menu.comp.dart';
import 'package:twonly/src/visual/components/home_navigation_bar.comp.dart'
    show selectedIconColor;
import 'package:twonly/src/visual/components/spring_press.comp.dart';
import 'package:twonly/src/visual/context_menu/group.context_menu.dart';

/// The chat's header, floating over the messages in the glass of the menu
/// bar and the composer: a back button and a menu with the chat's settings.
/// The chat's name between them is a `ChatIdentity`, drawn over the header.
class ChatHeader extends StatefulWidget {
  const ChatHeader({
    required this.group,
    required this.muted,
    required this.onOpenProfile,
    this.directContactId,
    super.key,
  });

  final Group group;

  /// Whether the chat is muted right now. A direct chat is muted through its
  /// contact, so this is not always the group's own flag.
  final bool muted;

  /// The other person in a direct chat, which is muted through them.
  final int? directContactId;
  final Future<void> Function() onOpenProfile;

  static const double controlSize = FloatingHeader.controlSize;

  /// How far down the header reaches, status bar included. Content scrolls
  /// on beneath it, so a list keeps this much free at its top.
  static double extentOf(BuildContext context) =>
      FloatingHeader.extentOf(context);

  @override
  State<ChatHeader> createState() => _ChatHeaderState();
}

class _ChatHeaderState extends State<ChatHeader> {
  final GlobalKey _menuButtonKey = GlobalKey();
  bool _menuOpen = false;

  Future<void> _openMenu() async {
    final box = _menuButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || _menuOpen) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    setState(() => _menuOpen = true);
    unawaited(HapticFeedback.selectionClick());
    final action = await Navigator.of(context).push(
      _ChatMenuRoute(
        anchor: anchor,
        entries: _menuEntries(),
        barrierLabel: MaterialLocalizations.of(context).closeButtonLabel,
      ),
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    // Runs once the menu is gone, so a dialog it opens is not stacked on it.
    await action?.call();
  }

  List<_MenuEntry> _menuEntries() {
    final group = widget.group;
    final lang = context.lang;
    final canMute = !group.isDirectChat || widget.directContactId != null;
    return [
      if (canMute)
        _MenuEntry(
          icon: widget.muted
              ? FontAwesomeIcons.bell
              : FontAwesomeIcons.bellSlash,
          label: widget.muted
              ? lang.contextMenuUnmute
              : lang.contactMuteNotifications,
          action: () => setChatMuted(
            group,
            muted: !widget.muted,
            directContactId: widget.directContactId,
          ),
        ),
      if (!group.archived)
        _MenuEntry(
          icon: group.pinned
              ? FontAwesomeIcons.thumbtackSlash
              : FontAwesomeIcons.thumbtack,
          label: group.pinned ? lang.contextMenuUnpin : lang.contextMenuPin,
          action: () => setChatPinned(group, pinned: !group.pinned),
        ),
      _MenuEntry(
        icon: group.isDirectChat
            ? FontAwesomeIcons.circleUser
            : FontAwesomeIcons.users,
        label: group.isDirectChat
            ? lang.chatMenuViewProfile
            : lang.chatMenuGroupInfo,
        action: widget.onOpenProfile,
      ),
      _MenuEntry(
        icon: group.archived
            ? FontAwesomeIcons.boxOpen
            : FontAwesomeIcons.boxArchive,
        label: group.archived
            ? lang.contextMenuUndoArchiveUser
            : lang.contextMenuArchiveUser,
        action: () => setChatArchived(group, archived: !group.archived),
      ),
      _MenuEntry(
        icon: FontAwesomeIcons.trashCan,
        label: lang.chatMenuClearChat,
        destructive: true,
        action: () => confirmAndClearChat(context, group),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return FloatingHeader(
      child: Row(
        children: [
          if (canPop)
            GlassIconButton(
              tooltip: MaterialLocalizations.of(
                context,
              ).backButtonTooltip,
              onTap: () => Navigator.of(context).maybePop(),
              icon: FaIcon(
                FontAwesomeIcons.chevronLeft,
                size: 18,
                color: context.color.onSurface,
              ),
            )
          else
            // Keeps the name centered between the two sides.
            const SizedBox(width: ChatHeader.controlSize),
          const SizedBox(width: FloatingHeader.gap),
          // The chat's name floats here, see ChatIdentity.
          const Spacer(),
          const SizedBox(width: FloatingHeader.gap),
          GlassIconButton(
            key: _menuButtonKey,
            tooltip: MaterialLocalizations.of(
              context,
            ).moreButtonTooltip,
            selected: _menuOpen,
            onTap: _openMenu,
            // Turns into a cross while the menu is open.
            icon: AnimatedRotation(
              turns: _menuOpen ? 0.25 : 0,
              duration: const Duration(milliseconds: 420),
              curve: const SpringCurve(),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(
                    opacity: animation,
                    child: child,
                  ),
                ),
                child: FaIcon(
                  _menuOpen
                      ? FontAwesomeIcons.xmark
                      : FontAwesomeIcons.ellipsis,
                  key: ValueKey(_menuOpen),
                  size: 18,
                  color: _menuOpen
                      ? selectedIconColor(context)
                      : context.color.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuEntry {
  const _MenuEntry({
    required this.icon,
    required this.label,
    required this.action,
    this.destructive = false,
  });

  final FaIconData icon;
  final String label;
  final Future<void> Function() action;
  final bool destructive;
}

/// The chat's menu: a glass panel that springs open from the menu button.
/// Pops with the chosen entry's action, for the header to run.
class _ChatMenuRoute extends PopupRoute<Future<void> Function()> {
  _ChatMenuRoute({
    required this.anchor,
    required this.entries,
    required this.barrierLabel,
  });

  /// The menu button, in global coordinates.
  final Rect anchor;
  final List<_MenuEntry> entries;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => Colors.black.withAlpha(30);

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final screen = MediaQuery.sizeOf(context);
    final open = CurvedAnimation(
      parent: animation,
      curve: const SpringCurve(),
      reverseCurve: Curves.easeInCubic,
    );
    return Stack(
      children: [
        PositionedDirectional(
          top: anchor.bottom + 8,
          end: Directionality.of(context) == TextDirection.rtl
              ? anchor.left
              : screen.width - anchor.right,
          child: AnimatedBuilder(
            animation: open,
            builder: (context, child) {
              final t = open.value;
              return Opacity(
                opacity: t.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: 0.6 + 0.4 * t,
                  alignment: AlignmentDirectional.topEnd.resolve(
                    Directionality.of(context),
                  ),
                  child: child,
                ),
              );
            },
            child: _buildPanel(context, animation),
          ),
        ),
      ],
    );
  }

  Widget _buildPanel(BuildContext context, Animation<double> animation) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 280),
      child: IntrinsicWidth(
        child: GlassMenu(
          appear: animation,
          entries: [
            for (final entry in entries)
              GlassMenuEntry(
                icon: entry.icon,
                label: entry.label,
                destructive: entry.destructive,
              ),
          ],
          onSelected: (index) =>
              Navigator.of(context).pop(entries[index].action),
        ),
      ),
    );
  }
}
