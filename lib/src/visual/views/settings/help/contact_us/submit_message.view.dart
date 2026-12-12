import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:twonly/src/services/feedback.service.dart';
import 'package:twonly/src/utils/log.dart';
import 'package:twonly/src/utils/misc.dart';
import 'package:twonly/src/visual/components/snackbar.dart';
import 'package:twonly/src/visual/elements/my_button.element.dart';
import 'package:twonly/src/visual/elements/my_card.element.dart';
import 'package:twonly/src/visual/elements/my_input.element.dart';

class SubmitMessage extends StatefulWidget {
  const SubmitMessage({required this.fullMessage, this.debugLog, super.key});

  final String fullMessage;
  final FeedbackDebugLog? debugLog;

  @override
  State<SubmitMessage> createState() => _ContactUsState();
}

class _ContactUsState extends State<SubmitMessage> {
  final TextEditingController _controller = TextEditingController();
  final FeedbackService _feedbackService = FeedbackService();
  bool isLoading = false;

  @override
  void initState() {
    super.initState();
    _controller.text = widget.fullMessage;
  }

  @override
  void dispose() {
    _controller.dispose();
    _feedbackService.close();
    super.dispose();
  }

  Future<void> _submitFeedback() async {
    final feedback = _controller.text.trim();
    if (feedback.isEmpty) {
      showSnackbar(
        context,
        'Please enter a message.',
        level: SnackbarLevel.info,
      );
      return;
    }

    setState(() {
      isLoading = true;
    });

    try {
      final debugLog = widget.debugLog;
      // The preview is editable: removing its log link must also remove the
      // attachment sent to the API.
      final includesLog =
          debugLog != null &&
          feedback.contains(
            'https://logs.twonly.eu#${debugLog.downloadToken}/${debugLog.encryptionKey}',
          );
      await _feedbackService.submit(
        feedback,
        debugLog: includesLog ? debugLog : null,
      );
      if (!mounted) return;
      showSnackbar(
        context,
        context.lang.contactUsSuccess,
        level: SnackbarLevel.success,
      );
      Navigator.pop(context, true);
    } catch (error, stackTrace) {
      Log.error(
        'Could not submit feedback.',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      showSnackbar(
        context,
        'Failed to submit feedback.',
      );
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
              icon: FontAwesomeIcons.eye,
              title: context.lang.contactUsLastWarning,
            ),
            const SizedBox(height: 20),
            MyInput(
              controller: _controller,
              hintText: context.lang.contactUsYourMessage,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              minLines: 5,
              maxLines: 20,
              dense: true,
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: MyButton(
            onPressed: isLoading ? null : _submitFeedback,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(context.lang.submit),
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
                  const FaIcon(FontAwesomeIcons.paperPlane, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
