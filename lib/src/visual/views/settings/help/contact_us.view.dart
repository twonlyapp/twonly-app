import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:twonly/src/constants/routes.keys.dart';
import 'package:twonly/src/services/feedback.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_card.element.dart';
import 'package:twonly/src/visual/elements/my_chip.element.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';
import 'package:twonly/src/visual/views/settings/help/contact_us/submit_message.view.dart';
import 'package:twonly/src/visual/views/settings/help/faq.view.dart';

class ContactUsView extends StatefulWidget {
  const ContactUsView({super.key});

  @override
  State<ContactUsView> createState() => _ContactUsState();
}

class _ContactUsState extends State<ContactUsView> {
  final TextEditingController _controller = TextEditingController();
  bool isLoading = false;
  bool includeDebugLog = true;
  String? _selectedReason;
  final FeedbackService _feedbackService = FeedbackService();
  FeedbackDebugLog? _debugLog;

  @override
  void dispose() {
    _controller.dispose();
    _feedbackService.close();
    super.dispose();
  }

  Future<FeedbackDebugLog> uploadDebugLog() async {
    return _debugLog ??= await _feedbackService.uploadDebugLog(
      await loadLogFile(),
    );
  }

  Future<String?> _getFeedbackText() async {
    setState(() {
      isLoading = true;
    });
    try {
      final locale = context.lang.localeName;
      final platform = Theme.of(context).platform;
      final feedback = _controller.text;
      final packageInfo = await PackageInfo.fromPlatform();
      final deviceInfo = DeviceInfoPlugin();
      var osVersion = '';
      var phoneModel = '';
      var debugLogToken = '';

      if (platform == TargetPlatform.android) {
        final androidInfo = await deviceInfo.androidInfo;
        osVersion = 'Android version: ${androidInfo.version.release}';
        phoneModel = ' ${androidInfo.model} (${androidInfo.brand})';
      } else if (platform == TargetPlatform.iOS) {
        final iosInfo = await deviceInfo.iosInfo;
        osVersion = 'iOS version: ${iosInfo.utsname.release}';
        phoneModel = ' ${iosInfo.name}';
      }

      if (includeDebugLog) {
        final result = await uploadDebugLog();
        debugLogToken =
            'Debug Log: https://logs.twonly.eu#${result.downloadToken}/${result.encryptionKey}';
      }

      if (!mounted) return null;
      return """
$feedback

----------
Reason: ${_selectedReason ?? "Other"}
Locale: $locale
Device info: $phoneModel
twonly Version: ${packageInfo.version}
twonly Package: ${packageInfo.packageName}
$osVersion
$debugLogToken
""";
    } catch (error, stackTrace) {
      Log.error(
        'Could not prepare feedback.',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        showSnackbar(context, 'Could not prepare feedback. Please try again.');
      }
      return null;
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final reasons = <String>[
      context.lang.contactUsReasonNotWorking,
      context.lang.contactUsReasonFeatureRequest,
      context.lang.contactUsReasonQuestion,
      context.lang.contactUsReasonFeedback,
      context.lang.contactUsReasonOther,
    ];
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.lang.settingsHelpContactUs),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            MyCard(
              icon: FontAwesomeIcons.circleQuestion,
              title: context.lang.contactUsFaq,
              onTap: () => context.push(Routes.settingsHelpFaq),
            ),
            _SectionLabel(context.lang.contactUsReason),
            _ReasonGrid(
              reasons: reasons,
              selected: _selectedReason,
              onSelected: (reason) => setState(() => _selectedReason = reason),
            ),
            _SectionLabel(context.lang.contactUsMessageTitle),
            MyInput(
              controller: _controller,
              hintText: context.lang.contactUsYourMessage,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              minLines: 5,
              maxLines: 10,
              dense: true,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: FaIcon(
                      FontAwesomeIcons.circleInfo,
                      size: 12,
                      color: context.color.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.lang.contactUsMessage,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.color.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            IncludeDebugLog(
              isChecked: includeDebugLog,
              onChanged: (value) {
                setState(() {
                  includeDebugLog = value;
                });
              },
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: MyButton(
            onPressed: isLoading
                ? null
                : () async {
                    final fullMessage = await _getFeedbackText();
                    if (!context.mounted || fullMessage == null) return;

                    final feedbackSend = await context.navPush(
                      SubmitMessage(
                        fullMessage: fullMessage,
                        debugLog: _debugLog,
                      ),
                    );

                    if (feedbackSend == true && context.mounted) {
                      Navigator.pop(context);
                    }
                  },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(context.lang.next),
                const SizedBox(width: 10),
                if (isLoading)
                  SizedBox(
                    height: 16,
                    width: 16,
                    child: CircularProgressIndicator.adaptive(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(
                        context.color.onSurface.withValues(alpha: 0.38),
                      ),
                    ),
                  )
                else
                  const FaIcon(FontAwesomeIcons.arrowRight, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The reasons as a compact grid: the first one, the longest label and the
/// most common reason, takes a full row; the rest sit two to a row.
class _ReasonGrid extends StatelessWidget {
  const _ReasonGrid({
    required this.reasons,
    required this.selected,
    required this.onSelected,
  });

  final List<String> reasons;
  final String? selected;
  final ValueChanged<String> onSelected;

  static const _gap = 8.0;

  Widget _chip(String reason) => MyChip(
    label: Text(reason, maxLines: 1, overflow: TextOverflow.ellipsis),
    selected: selected == reason,
    onTap: () => onSelected(reason),
  );

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      Row(children: [Expanded(child: _chip(reasons.first))]),
      for (var i = 1; i < reasons.length; i += 2)
        Row(
          children: [
            Expanded(child: _chip(reasons[i])),
            const SizedBox(width: _gap),
            Expanded(
              child: i + 1 < reasons.length
                  ? _chip(reasons[i + 1])
                  : const SizedBox.shrink(),
            ),
          ],
        ),
    ];
    return Column(
      children: [
        for (final (index, row) in rows.indexed) ...[
          if (index > 0) const SizedBox(height: _gap),
          row,
        ],
      ],
    );
  }
}

/// A small heading above each block of the form.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 28, 4, 12),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.bold,
          color: context.color.onSurfaceVariant,
        ),
      ),
    );
  }
}

class IncludeDebugLog extends StatelessWidget {
  const IncludeDebugLog({
    required this.isChecked,
    required this.onChanged,
    super.key,
  });
  final bool isChecked;
  final void Function(bool) onChanged;

  @override
  Widget build(BuildContext context) {
    return MyCard(
      icon: FontAwesomeIcons.bug,
      title: context.lang.contactUsIncludeLog,
      onTap: () => onChanged(!isChecked),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: context.lang.contactUsWhatsThat,
            visualDensity: VisualDensity.compact,
            color: context.color.onSurfaceVariant,
            icon: const FaIcon(FontAwesomeIcons.circleQuestion, size: 18),
            onPressed: () => context.navPush(
              const FaqView(
                questionId: 'debug-log',
              ),
            ),
          ),
          Switch.adaptive(
            value: isChecked,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
