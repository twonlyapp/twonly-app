import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:twonly/core/bridge.dart'
    show FlameImportCandidate, FlameImportStatus;
import 'package:twonly/core/bridge/groups.dart' as rust_groups;
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/animate_icon.comp.dart';
import 'package:twonly/src/visual/components/avatar_icon.comp.dart';
import 'package:twonly/src/visual/components/flame_counter.comp.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';
import 'package:twonly/src/visual/views/settings/components/settings_layout.dart';

/// Matches `CARRY_OVER_WINDOW_DAYS` in Rust, which enforces it.
const _windowDays = 60;

/// "Import Your Flames": sets the streak of a new direct chat once, to the
/// one the two friends had on Snapchat. Rust decides which chats qualify and
/// forces the value onto the peer; this view only asks for the number.
class ImportFlamesView extends StatefulWidget {
  const ImportFlamesView({super.key});

  @override
  State<ImportFlamesView> createState() => _ImportFlamesViewState();
}

class _ImportFlamesViewState extends State<ImportFlamesView> {
  List<FlameImportCandidate>? _candidates;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<FlameImportCandidate> candidates;
    try {
      candidates = await rust_groups.flameImportCandidates();
    } catch (error, stackTrace) {
      Log.warn(
        'Could not load the flame import candidates.',
        error,
        stackTrace,
      );
      candidates = [];
    }
    if (!mounted) return;
    setState(() => _candidates = candidates);
  }

  Future<void> _import(FlameImportCandidate candidate) async {
    if (_busy) return;
    final days = await showModalBottomSheet<int>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.color.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (_) => _ImportFlamesSheet(candidate: candidate),
    );
    if (days == null || !mounted) return;

    setState(() => _busy = true);
    bool? imported;
    try {
      imported = await rust_groups.importFlames(
        groupId: candidate.groupId,
        days: days,
      );
    } catch (error, stackTrace) {
      Log.warn('Could not import the flames.', error, stackTrace);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;

    final lang = context.lang;
    switch (imported) {
      case true:
        showSnackbar(
          context,
          lang.importFlamesSuccess(candidate.name, days),
          level: SnackbarLevel.success,
        );
      case false:
        showSnackbar(context, lang.importFlamesRefused);
      case null:
        showSnackbar(context, lang.importFlamesFailed);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final candidates = _candidates;
    final available = [
      ...?candidates?.where((c) => c.status == FlameImportStatus.available),
    ];
    final unavailable = [
      ...?candidates?.where((c) => c.status != FlameImportStatus.available),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(lang.settingsImportFlamesTitle)),
      body: candidates == null
          ? const Center(child: CircularProgressIndicator())
          : SettingsList(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                Text(
                  lang.settingsImportFlamesSubtitle,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  lang.importFlamesExplanation(_windowDays),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: context.color.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 16),
                if (candidates.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      lang.importFlamesEmpty,
                      textAlign: TextAlign.center,
                    ),
                  ),
                if (available.isNotEmpty) ...[
                  SettingsSectionTitle(lang.importFlamesSectionAvailable),
                  for (final candidate in available)
                    _CandidateCard(
                      candidate: candidate,
                      onTap: _busy ? null : () => _import(candidate),
                    ),
                ],
                if (unavailable.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SettingsSectionTitle(lang.importFlamesSectionUnavailable),
                  for (final candidate in unavailable)
                    _CandidateCard(candidate: candidate),
                ],
              ],
            ),
    );
  }
}

/// One friend, in the shape of `MyCard` but with their avatar and streak.
class _CandidateCard extends StatelessWidget {
  const _CandidateCard({required this.candidate, this.onTap});

  final FlameImportCandidate candidate;
  final VoidCallback? onTap;

  static const _radius = 16.0;

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final colors = context.color;
    final available = candidate.status == FlameImportStatus.available;
    final subtitle = switch (candidate.status) {
      FlameImportStatus.available => lang.importFlamesDaysLeft(
        candidate.daysLeft ?? 0,
      ),
      FlameImportStatus.alreadyImported => lang.importFlamesAlreadyImported,
      FlameImportStatus.tooOld => lang.importFlamesTooOld(_windowDays),
    };
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          AvatarIcon(contactId: candidate.contactId, fontSize: 22),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  candidate.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FlameCounterWidget(groupId: candidate.groupId),
          if (available) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
          ],
        ],
      ),
    );
    return Opacity(
      opacity: available ? 1 : 0.6,
      child: Card(
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: colors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_radius),
        ),
        child: onTap == null
            ? content
            : InkWell(
                borderRadius: BorderRadius.circular(_radius),
                onTap: onTap,
                child: content,
              ),
      ),
    );
  }
}

/// Asks for the streak in days. Pops with the number, or null on cancel.
class _ImportFlamesSheet extends StatefulWidget {
  const _ImportFlamesSheet({required this.candidate});

  final FlameImportCandidate candidate;

  @override
  State<_ImportFlamesSheet> createState() => _ImportFlamesSheetState();
}

class _ImportFlamesSheetState extends State<_ImportFlamesSheet> {
  final _controller = TextEditingController();
  final int _max = rust_groups.maxFlameImportDays();
  bool _showError = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int? get _days => int.tryParse(_controller.text.trim());

  void _submit() {
    final days = _days;
    if (days == null || days < 1 || days > _max) {
      setState(() => _showError = true);
      return;
    }
    Navigator.pop(context, days);
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.lang;
    final colors = context.color;
    final textTheme = Theme.of(context).textTheme;
    final name = widget.candidate.name;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AvatarIcon(contactId: widget.candidate.contactId, fontSize: 32),
              const SizedBox(height: 12),
              Text(
                lang.importFlamesDialogTitle(name),
                textAlign: TextAlign.center,
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                lang.importFlamesDialogBody(name),
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  lang.importFlamesFieldLabel,
                  style: textTheme.labelLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              MyInput(
                controller: _controller,
                autofocus: true,
                hintText: '1500',
                fontWeight: FontWeight.bold,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(_max.toString().length),
                ],
                suffixIcon: const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: EmojiAnimationComp(emoji: '🔥'),
                  ),
                ),
                errorText: _showError ? lang.importFlamesInvalid(_max) : null,
                onChanged: (_) => setState(() => _showError = false),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 24),
              OverflowBar(
                alignment: MainAxisAlignment.center,
                spacing: 12,
                overflowSpacing: 8,
                overflowAlignment: OverflowBarAlignment.center,
                children: [
                  MyButton(
                    variant: MyButtonVariant.secondaryMiddle,
                    onPressed: () => Navigator.pop(context),
                    child: Text(lang.cancel),
                  ),
                  MyButton(
                    variant: MyButtonVariant.primaryMiddle,
                    onPressed: (_days ?? 0) > 0 ? _submit : null,
                    child: Text(lang.importFlamesConfirm),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
