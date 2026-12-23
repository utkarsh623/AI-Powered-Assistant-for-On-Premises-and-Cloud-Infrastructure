import 'package:flutter/material.dart';

class FeedbackBar extends StatefulWidget {
  const FeedbackBar({
    required this.messageId,
    required this.currentRating,
    required this.onSubmitFeedback,
    super.key,
  });

  final String messageId;
  final int? currentRating;
  final Future<void> Function(int rating, String? comment) onSubmitFeedback;

  @override
  State<FeedbackBar> createState() => _FeedbackBarState();
}

class _FeedbackBarState extends State<FeedbackBar> {
  bool _submitting = false;

  Future<void> _handleVote(int rating, {bool report = false}) async {
    final hint = rating == -1
        ? 'What was missing or unclear? (optional)'
        : 'What worked well? (optional)';
    final comment = await showDialog<String>(
      context: context,
      builder: (_) => _FeedbackCommentDialog(
        report: report,
        optionalHint: report
            ? 'What made this unsafe or offensive? (optional)'
            : hint,
      ),
    );
    if (!mounted || comment == null) {
      return;
    }

    setState(() => _submitting = true);
    try {
      await widget.onSubmitFeedback(
        rating,
        report ? '[Safety report] $comment'.trim() : comment,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              report
                  ? 'Report sent for review.'
                  : 'Feedback recorded. Thank you!',
            ),
          ),
        );
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save feedback: $err')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final upSelected = widget.currentRating == 1;
    final downSelected = widget.currentRating == -1;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Helpful answer',
          isSelected: upSelected,
          onPressed: _submitting ? null : () => _handleVote(1),
          selectedIcon: Icon(Icons.thumb_up, size: 18, color: scheme.primary),
          icon: Icon(
            Icons.thumb_up_outlined,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
        ),
        IconButton(
          tooltip: 'Needs improvement',
          isSelected: downSelected,
          onPressed: _submitting ? null : () => _handleVote(-1),
          selectedIcon: Icon(Icons.thumb_down, size: 18, color: scheme.error),
          icon: Icon(
            Icons.thumb_down_outlined,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
        ),
        IconButton(
          tooltip: 'Report unsafe or offensive answer',
          onPressed: _submitting ? null : () => _handleVote(-1, report: true),
          icon: const Icon(Icons.outlined_flag, size: 20),
        ),
      ],
    );
  }
}

class _FeedbackCommentDialog extends StatefulWidget {
  const _FeedbackCommentDialog({
    required this.optionalHint,
    required this.report,
  });

  final bool report;
  final String optionalHint;

  @override
  State<_FeedbackCommentDialog> createState() => _FeedbackCommentDialogState();
}

class _FeedbackCommentDialogState extends State<_FeedbackCommentDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.report ? 'Report this answer' : 'Answer feedback'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 3,
        maxLength: 500,
        decoration: InputDecoration(
          labelText: 'Comment',
          hintText: widget.optionalHint,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(widget.report ? 'Send report' : 'Submit'),
        ),
      ],
    );
  }
}
