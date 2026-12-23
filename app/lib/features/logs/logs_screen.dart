import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/log_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/widgets/markdown_answer_view.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/chat/chat_controller.dart';
import 'package:infra_assist/features/chat/widgets/source_cards.dart';
import 'package:infra_assist/features/logs/logs_controller.dart';
import 'package:infra_assist/features/sources/source_detail_screen.dart';

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});

  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends ConsumerState<LogsScreen> {
  final TextEditingController _filenameController = TextEditingController(
    text: 'synthetic-trace.log',
  );
  final TextEditingController _rawInputController = TextEditingController();
  final TextEditingController _approvedRedactedController =
      TextEditingController();
  final TextEditingController _userQuestionController = TextEditingController();

  @override
  void dispose() {
    _filenameController.dispose();
    _rawInputController.dispose();
    _approvedRedactedController.dispose();
    _userQuestionController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final ok = await ref
        .read(logsControllerProvider.notifier)
        .pickAndRedactFile();
    if (!ok || !mounted) {
      return;
    }
    final analysis = ref.read(logsControllerProvider).analysis;
    if (analysis != null) {
      _filenameController.text = analysis.filename;
      _approvedRedactedController.text = analysis.redactedText;
    }
  }

  Future<void> _analyzeText() async {
    final text = _rawInputController.text;
    if (text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Paste a synthetic log or upload a .log/.txt file.'),
        ),
      );
      return;
    }
    final ok = await ref
        .read(logsControllerProvider.notifier)
        .analyzePastedText(filename: _filenameController.text, content: text);
    if (!ok || !mounted) {
      return;
    }
    final analysis = ref.read(logsControllerProvider).analysis;
    if (analysis != null) {
      _approvedRedactedController.text = analysis.redactedText;
    }
  }

  void _loadPreset(SyntheticLogPreset preset) {
    final controller = ref.read(logsControllerProvider.notifier);
    controller.setProductFilter(preset.product);
    controller.setVersionFilter(preset.version);
    _filenameController.text = preset.filename;
    _rawInputController.text = preset.content;
    controller.discardDraft();
    _approvedRedactedController.clear();
  }

  Future<void> _approveAndTroubleshoot() async {
    final approved = _approvedRedactedController.text.trim();
    if (approved.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Review the redacted log before approving it.'),
        ),
      );
      return;
    }
    await ref
        .read(logsControllerProvider.notifier)
        .troubleshootApproved(
          approvedRedactedText: approved,
          userQuestion: _userQuestionController.text.trim(),
        );
  }

  void _clearAll() {
    _rawInputController.clear();
    _approvedRedactedController.clear();
    _userQuestionController.clear();
    ref.read(logsControllerProvider.notifier).discardDraft();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<LogsState>(logsControllerProvider, (prev, next) {
      if (prev?.analysis != next.analysis && next.analysis != null) {
        _rawInputController.clear();
        if (_approvedRedactedController.text != next.analysis!.redactedText) {
          _approvedRedactedController.text = next.analysis!.redactedText;
        }
      }
    });

    final state = ref.watch(logsControllerProvider);
    final controller = ref.read(logsControllerProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final analysis = state.analysis;
    final trouble = state.troubleshootResult;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Synthetic Log Redaction & Troubleshooting',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              const StatusBanner(
                severity: AppBannerSeverity.info,
                title: 'Use synthetic logs only',
                message:
                    'InfraAssist sends the raw log to its server for redaction. Check the preview for any remaining sensitive details. AI analysis starts only after you approve it.',
              ),
              if (state.lastNotice != null) ...[
                const SizedBox(height: 10),
                StatusBanner(
                  severity: AppBannerSeverity.info,
                  title: 'Redaction & privacy check',
                  message: state.lastNotice!,
                  onDismiss: controller.clearNotice,
                ),
              ],
              if (state.failure != null) ...[
                const SizedBox(height: 10),
                StatusBanner(
                  severity: state.failure!.kind == ApiFailureKind.offline
                      ? AppBannerSeverity.offline
                      : AppBannerSeverity.error,
                  title: 'Log processing issue',
                  message: state.failure!.message,
                  onDismiss: controller.clearFailure,
                ),
              ],
              const SizedBox(height: 14),
              Card(
                elevation: 0,
                color: scheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Step 1: Select .log / .txt file or load synthetic sample',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed:
                                state.isRedacting || state.isTroubleshooting
                                ? null
                                : () => unawaited(_pickFile()),
                            icon: const Icon(Icons.upload_file_rounded),
                            label: Text(
                              state.isRedacting
                                  ? 'Redacting...'
                                  : 'Upload .log / .txt file',
                            ),
                          ),
                          for (final preset in kSyntheticLogPresets)
                            OutlinedButton.icon(
                              onPressed:
                                  state.isRedacting || state.isTroubleshooting
                                  ? null
                                  : () => _loadPreset(preset),
                              icon: const Icon(Icons.science_outlined),
                              label: Text(preset.label),
                            ),
                          TextButton.icon(
                            onPressed:
                                state.isRedacting || state.isTroubleshooting
                                ? null
                                : _clearAll,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(64, 48),
                            ),
                            icon: const Icon(Icons.clear_rounded),
                            label: const Text('Clear'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final fieldWidth = constraints.maxWidth < 520
                              ? constraints.maxWidth
                              : 220.0;
                          return Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            children: [
                              SizedBox(
                                width: fieldWidth,
                                child: TextField(
                                  controller: _filenameController,
                                  decoration: const InputDecoration(
                                    labelText: 'Log filename (.log or .txt)',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: fieldWidth,
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Product filter',
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                  ),
                                  child: DropdownButtonHideUnderline(
                                    child: DropdownButton<String?>(
                                      value: state.productFilter,
                                      isExpanded: true,
                                      items: [
                                        const DropdownMenuItem<String?>(
                                          value: null,
                                          child: Text('Auto-detect product'),
                                        ),
                                        for (final p in kProductFilterOptions)
                                          DropdownMenuItem<String?>(
                                            value: p,
                                            child: Text(p),
                                          ),
                                      ],
                                      onChanged: controller.setProductFilter,
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: fieldWidth,
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Version filter',
                                    border: OutlineInputBorder(),
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                  ),
                                  child: DropdownButtonHideUnderline(
                                    child: DropdownButton<String?>(
                                      value: state.versionFilter,
                                      isExpanded: true,
                                      items: [
                                        const DropdownMenuItem<String?>(
                                          value: null,
                                          child: Text('Any version'),
                                        ),
                                        for (final v in kVersionFilterOptions)
                                          DropdownMenuItem<String?>(
                                            value: v,
                                            child: Text(v),
                                          ),
                                      ],
                                      onChanged: controller.setVersionFilter,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _rawInputController,
                        readOnly: state.isRedacting || state.isTroubleshooting,
                        autocorrect: false,
                        enableSuggestions: false,
                        onChanged: (_) {
                          if (analysis != null) controller.discardDraft();
                        },
                        minLines: 4,
                        maxLines: 8,
                        decoration: const InputDecoration(
                          labelText: 'Synthetic log snippet',
                          hintText:
                              'Paste synthetic log lines to preview redactions before AI analysis.',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Max 256 KB (.log / .txt UTF-8 only). Binary signatures rejected.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed:
                                state.isRedacting || state.isTroubleshooting
                                ? null
                                : () => unawaited(_analyzeText()),
                            icon: const Icon(Icons.shield_outlined),
                            label: Text(
                              state.isRedacting
                                  ? 'Extracting & redacting...'
                                  : 'Redact and preview',
                            ),
                          ),
                        ],
                      ),
                      if (state.isRedacting) ...[
                        const SizedBox(height: 8),
                        const LinearProgressIndicator(),
                      ],
                    ],
                  ),
                ),
              ),
              if (analysis != null) ...[
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Step 2: Review Redacted Log & Signals Before Sending',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: scheme.secondaryContainer,
                              label: Text(
                                analysis.rawDeleted
                                    ? 'Raw upload deleted'
                                    : 'Raw stored',
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                analysis.externalCallMade
                                    ? 'Sent to AI'
                                    : '0 external AI calls made',
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                'Passwords redacted: ${analysis.redactionBreakdown.passwords}',
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                'Keys/tokens: ${analysis.redactionBreakdown.keysAndTokens}',
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                'Emails: ${analysis.redactionBreakdown.emails}',
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                'IPs: ${analysis.redactionBreakdown.ips}',
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                'Hostnames: ${analysis.redactionBreakdown.hostnames}',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _SignalSummarySection(
                          signals: analysis.extractedSignals,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _approvedRedactedController,
                          readOnly: state.isTroubleshooting,
                          autocorrect: false,
                          enableSuggestions: false,
                          minLines: 6,
                          maxLines: 12,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Review and edit the redacted log',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _userQuestionController,
                          readOnly: state.isTroubleshooting,
                          maxLength: 1000,
                          decoration: const InputDecoration(
                            labelText: 'Optional question or focus',
                            hintText:
                                'e.g. Which DNS or SPN setting explains this 0x80090322 failure?',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (state.isTroubleshooting) ...[
                          const LinearProgressIndicator(),
                          const SizedBox(height: 8),
                        ],
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            FilledButton.icon(
                              onPressed:
                                  state.isTroubleshooting || state.isRedacting
                                  ? null
                                  : () => unawaited(_approveAndTroubleshoot()),
                              icon: const Icon(Icons.verified_user_outlined),
                              label: Text(
                                state.isTroubleshooting
                                    ? 'Troubleshooting with RAG...'
                                    : 'Approve & Troubleshoot with RAG',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (trouble != null) ...[
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Step 3: Grounded Troubleshooting Guidance',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              children: [
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text('Status: ${trouble.status}'),
                                ),
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: trouble.citationsVerified
                                      ? scheme.secondaryContainer
                                      : scheme.tertiaryContainer,
                                  label: Text(
                                    trouble.citationsVerified
                                        ? 'Citations verified'
                                        : 'Citations flagged',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        MarkdownAnswerView(
                          markdown: trouble.answer,
                          onTapLink: (url) =>
                              launchExternalSourceUrl(context, url),
                        ),
                        SourceCardsList(citations: trouble.citations),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SignalSummarySection extends StatelessWidget {
  const _SignalSummarySection({required this.signals});

  final ExtractedLogSignals signals;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Extracted Technical Signals (${signals.totalLines} lines scanned)',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (signals.levels.isNotEmpty)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('Levels: ${signals.levels.join(', ')}'),
                ),
              if (signals.errorCodes.isNotEmpty)
                Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: scheme.errorContainer,
                  label: Text('Codes: ${signals.errorCodes.join(', ')}'),
                ),
              if (signals.eventIds.isNotEmpty)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('Event IDs: ${signals.eventIds.join(', ')}'),
                ),
              if (signals.timestamps.isNotEmpty)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('First timestamp: ${signals.timestamps.first}'),
                ),
            ],
          ),
          if (signals.nearbyLines.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Nearby context lines (redacted):',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            SelectableText(
              signals.nearbyLines.join('\n'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
