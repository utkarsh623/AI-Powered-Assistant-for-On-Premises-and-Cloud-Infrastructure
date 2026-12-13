import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/evaluation_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/evaluation/evaluation_controller.dart';
import 'package:infra_assist/features/evaluation/widgets/evaluation_charts.dart';
import 'package:infra_assist/features/evaluation/widgets/evaluation_dialogs.dart';

class EvaluationScreen extends ConsumerStatefulWidget {
  const EvaluationScreen({super.key});

  @override
  ConsumerState<EvaluationScreen> createState() => _EvaluationScreenState();
}

class _EvaluationScreenState extends ConsumerState<EvaluationScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _onlyIssuesFilter = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _openCreateRunDialog() async {
    ref.read(evaluationControllerProvider.notifier).clearFailure();
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const CreateEvalRunDialog(),
    );
  }

  Future<void> _openCreateQuestionDialog() async {
    ref.read(evaluationControllerProvider.notifier).clearFailure();
    await showDialog<bool>(
      context: context,
      builder: (_) => const CreateEvalQuestionDialog(),
    );
  }

  Future<void> _exportSummaryCsv() async {
    final csv = await ref
        .read(evaluationControllerProvider.notifier)
        .fetchSummaryCsv();
    if (csv == null || !mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) =>
          CsvPreviewDialog(title: 'Cross-Run Comparison CSV Export', csv: csv),
    );
  }

  Future<void> _exportRunCsv(EvalRunItem run) async {
    final csv = await ref
        .read(evaluationControllerProvider.notifier)
        .fetchRunCsv(run.id);
    if (csv == null || !mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) =>
          CsvPreviewDialog(title: 'Run Results CSV: ${run.name}', csv: csv),
    );
  }

  Future<void> _openScoreDialog(EvalResultItem item) async {
    final res = await showDialog<ScoreEvalResultResult>(
      context: context,
      builder: (_) => ScoreEvalResultDialog(result: item),
    );
    if (res == null || !mounted) {
      return;
    }
    await ref
        .read(evaluationControllerProvider.notifier)
        .submitHumanScore(
          resultId: item.id,
          correctness: res.correctness,
          clarity: res.clarity,
          notes: res.notes,
        );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!authState.isAdmin) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: StatusBanner(
            severity: AppBannerSeverity.error,
            title: 'Administrator access required',
            message:
                'Only administrators can inspect evaluation benchmarks, runs, and exports.',
          ),
        ),
      );
    }

    final state = ref.watch(evaluationControllerProvider);
    final controller = ref.read(evaluationControllerProvider.notifier);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactWidth = constraints.maxWidth < 520;
        final headerMaxHeight = math.max(96.0, constraints.maxHeight * 0.36);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: headerMaxHeight),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Material(
                      color: scheme.surfaceContainerLow,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          compactWidth ? 10 : 14,
                          16,
                          10,
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 560),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Thesis Evaluation Dashboard',
                                    style:
                                        (compactWidth
                                                ? theme.textTheme.titleMedium
                                                : theme.textTheme.titleLarge)
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                  ),
                                  if (!compactWidth) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      'Compare keyword, LLM-only, semantic, and hybrid runs; review claims & latency; and export CSV tables.',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: state.isExecutingRun
                                      ? null
                                      : _openCreateRunDialog,
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: const Text('New eval run'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _exportSummaryCsv,
                                  icon: const Icon(Icons.download_rounded),
                                  label: const Text('Export summary CSV'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      unawaited(controller.refreshAll()),
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Refresh'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (state.lastNotice != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                        child: StatusBanner(
                          severity: AppBannerSeverity.info,
                          title: 'Evaluation update',
                          message: state.lastNotice!,
                          onDismiss: controller.clearNotice,
                        ),
                      ),
                    if (state.failure != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                        child: StatusBanner(
                          severity:
                              state.failure!.kind == ApiFailureKind.offline
                              ? AppBannerSeverity.offline
                              : AppBannerSeverity.error,
                          title: 'Evaluation request issue',
                          message: state.failure!.message,
                          onRetry: () => unawaited(controller.refreshAll()),
                          onDismiss: controller.clearFailure,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Material(
              color: scheme.surface,
              child: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  _EvalTabLabel(
                    icon: Icons.bar_chart_rounded,
                    label: 'Overview (${state.runs.length})',
                  ),
                  const _EvalTabLabel(
                    icon: Icons.fact_check_outlined,
                    label: 'Results & Scoring',
                  ),
                  _EvalTabLabel(
                    icon: Icons.quiz_outlined,
                    label: 'Questions (${state.questions.length})',
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _OverviewTab(
                    state: state,
                    onRefresh: () => controller.loadRuns(),
                    onExportRunCsv: _exportRunCsv,
                    onSelectRunAndOpenResults: (runId) {
                      unawaited(controller.selectRun(runId));
                      _tabController.animateTo(1);
                    },
                  ),
                  _ResultsTab(
                    state: state,
                    onlyIssues: _onlyIssuesFilter,
                    onToggleOnlyIssues: (val) {
                      setState(() => _onlyIssuesFilter = val);
                    },
                    onSelectRun: (runId) =>
                        unawaited(controller.selectRun(runId)),
                    onExportRunCsv: _exportRunCsv,
                    onScoreResult: _openScoreDialog,
                    onFailureLabelChanged: (resultId, label) => unawaited(
                      controller.setFailureLabel(
                        resultId: resultId,
                        failureLabel: label,
                      ),
                    ),
                  ),
                  _QuestionsTab(
                    state: state,
                    onSplitFilterChanged: controller.setSplitFilter,
                    onCategoryFilterChanged: controller.setCategoryFilter,
                    onAddQuestion: _openCreateQuestionDialog,
                    onRefresh: controller.loadQuestions,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _EvalTabLabel extends StatelessWidget {
  const _EvalTabLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Tab(
      height: 56,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(icon, size: 18), const SizedBox(width: 6), Text(label)],
      ),
    );
  }
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.state,
    required this.onRefresh,
    required this.onExportRunCsv,
    required this.onSelectRunAndOpenResults,
  });

  final EvaluationState state;
  final Future<void> Function() onRefresh;
  final Future<void> Function(EvalRunItem run) onExportRunCsv;
  final void Function(String runId) onSelectRunAndOpenResults;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (state.isLoadingRuns && state.runs.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final activeSummary =
        state.selectedRunDetails?.summary ??
        (state.runs.isNotEmpty ? state.runs.first.summary : null);

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            EvalQualityBarChartCard(runs: state.runs),
            const SizedBox(height: 12),
            EvalLatencyBarChartCard(runs: state.runs),
            if (activeSummary != null) ...[
              const SizedBox(height: 16),
              Text(
                'Selected Run Quality Scores (Human vs. AI-Judge)',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cardWidth = constraints.maxWidth >= 600
                      ? (constraints.maxWidth - 12) / 2
                      : constraints.maxWidth;
                  final human = activeSummary.humanScores;
                  final ai = activeSummary.aiJudgeScores;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: cardWidth,
                        child: Card(
                          elevation: 0,
                          color: scheme.secondaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Human Reviewer Scores (0–2)',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: scheme.onSecondaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  human.count > 0
                                      ? 'Correctness: ${human.avgCorrectness?.toStringAsFixed(2) ?? 'N/A'}  •  '
                                            'Clarity: ${human.avgClarity?.toStringAsFixed(2) ?? 'N/A'}'
                                      : 'No human reviews recorded yet.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSecondaryContainer,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${human.count} human reviews across ${human.scoredResultsCount} answers',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSecondaryContainer,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: cardWidth,
                        child: Card(
                          elevation: 0,
                          color: scheme.surfaceContainerHighest,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'AI-Judged Scores (Reported Separately)',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  ai.count > 0
                                      ? 'Correctness: ${ai.avgCorrectness?.toStringAsFixed(2) ?? 'N/A'}  •  '
                                            'Clarity: ${ai.avgClarity?.toStringAsFixed(2) ?? 'N/A'}'
                                      : 'No AI-judge scores recorded (is_ai_judge = true).',
                                  style: theme.textTheme.bodyMedium,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Kept isolated from human scores (${ai.count} AI evaluations)',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              Text(
                'Failure Taxonomy Breakdown',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final label in kEvalFailureLabels)
                    Chip(
                      label: Text(
                        '${formatFailureLabelDisplay(label)}: ${activeSummary.failureBreakdown[label] ?? 0}',
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            Text(
              'Recorded Evaluation Runs (Models, Settings & Dates)',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (state.runs.isEmpty)
              Text(
                'No evaluation runs recorded yet. Start one with "New eval run" or via CLI (`npm run eval`).',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              for (final run in state.runs) ...[
                _RunOverviewCard(
                  run: run,
                  onInspectResults: () => onSelectRunAndOpenResults(run.id),
                  onExportCsv: () => unawaited(onExportRunCsv(run)),
                ),
                const SizedBox(height: 10),
              ],
          ],
        ),
      ),
    );
  }
}

class _RunOverviewCard extends StatelessWidget {
  const _RunOverviewCard({
    required this.run,
    required this.onInspectResults,
    required this.onExportCsv,
  });

  final EvalRunItem run;
  final VoidCallback onInspectResults;
  final VoidCallback onExportCsv;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = run.summary;

    String pct(double? v) =>
        v == null ? 'N/A' : '${(v * 100).toStringAsFixed(1)}%';
    String dec(double? v) => v == null ? 'N/A' : v.toStringAsFixed(3);

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              run.name,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('Mode: ${run.mode}'),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('Split: ${run.split}'),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('Status: ${run.status}'),
                ),
                if (run.chunkSize != null)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('Chunk: ${run.chunkSize} tokens'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Chat model: ${run.chatModel}'
              '${run.embedModel != null ? '  •  Embed: ${run.embedModel}' : '  •  Embed: none'}'
              '  •  Date: ${_formatTimestamp(run.completedAt ?? run.createdAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (s != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  Text(
                    'Questions: ${s.totalQuestions} (${s.errorCount} errors)',
                  ),
                  Text('Hit@k: ${pct(s.hitRateAtK)}'),
                  Text('MRR: ${dec(s.mrr)}'),
                  Text('Citation support: ${pct(s.meanCitationSupportRate)}'),
                  Text('Refusal accuracy: ${pct(s.correctRefusalRate)}'),
                  Text(
                    'Latency p50/p95: ${s.medianLatencyMs ?? 'N/A'} / ${s.p95LatencyMs ?? 'N/A'} ms',
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: onInspectResults,
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Inspect & score results'),
                ),
                OutlinedButton.icon(
                  onPressed: onExportCsv,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Export run CSV'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ResultsTab extends StatelessWidget {
  const _ResultsTab({
    required this.state,
    required this.onlyIssues,
    required this.onToggleOnlyIssues,
    required this.onSelectRun,
    required this.onExportRunCsv,
    required this.onScoreResult,
    required this.onFailureLabelChanged,
  });

  final EvaluationState state;
  final bool onlyIssues;
  final void Function(bool val) onToggleOnlyIssues;
  final void Function(String runId) onSelectRun;
  final Future<void> Function(EvalRunItem run) onExportRunCsv;
  final Future<void> Function(EvalResultItem item) onScoreResult;
  final void Function(String resultId, String? failureLabel)
  onFailureLabelChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final details = state.selectedRunDetails;
    final allResults = details?.results ?? const <EvalResultItem>[];
    final displayed = onlyIssues
        ? allResults
              .where(
                (r) =>
                    r.status == 'error' ||
                    r.refusalCorrect == false ||
                    r.hitAtK == false ||
                    r.failureLabel != null,
              )
              .toList()
        : allResults;

    final controlsHeader = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final selectorWidth = constraints.maxWidth < 520
              ? constraints.maxWidth
              : 320.0;
          return Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: selectorWidth,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Evaluation run',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: details?.run.id,
                      isExpanded: true,
                      hint: const Text('Select a run'),
                      items: [
                        for (final run in state.runs)
                          DropdownMenuItem<String>(
                            value: run.id,
                            child: Text(
                              '${run.name} (${run.mode})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          onSelectRun(val);
                        }
                      },
                    ),
                  ),
                ),
              ),
              FilterChip(
                selected: onlyIssues,
                label: const Text('Failed / flagged cases only'),
                onSelected: onToggleOnlyIssues,
              ),
              if (details != null)
                OutlinedButton.icon(
                  onPressed: () => unawaited(onExportRunCsv(details.run)),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Export run CSV'),
                ),
            ],
          );
        },
      ),
    );

    final emptyOrLoading = state.isLoadingResults || displayed.isEmpty;

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 20),
      itemCount: emptyOrLoading ? 2 : 1 + displayed.length,
      itemBuilder: (context, index) {
        if (index == 0) {
          return controlsHeader;
        }
        if (state.isLoadingResults) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (displayed.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                allResults.isEmpty
                    ? 'No evaluation results in this run yet.'
                    : 'No failed or flagged items in this run.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }

        final item = displayed[index - 1];
        final isBusy = state.busyResultId == item.id;
        final isError = item.status == 'error';

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Card(
            elevation: 0,
            color: isError
                ? scheme.errorContainer.withValues(alpha: 0.45)
                : scheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.questionText,
                    style: theme.textTheme.titleSmall?.copyWith(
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
                        label: Text(item.category),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('${item.product} • ${item.version}'),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: isError
                            ? scheme.errorContainer
                            : scheme.secondaryContainer,
                        label: Text('Status: ${item.status}'),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('${item.latencyMs} ms'),
                      ),
                      if (item.hitAtK != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            item.hitAtK!
                                ? 'Hit@k: Yes (MRR ${item.mrr?.toStringAsFixed(2) ?? '-'})'
                                : 'Hit@k: Miss',
                          ),
                        ),
                      if (item.citationSupportRate != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'Citation support: ${(item.citationSupportRate! * 100).round()}%',
                          ),
                        ),
                      if (item.refusalCorrect != null)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            item.refusalCorrect!
                                ? 'Refusal/Answer OK'
                                : 'Wrong refusal/answer',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SelectableText(
                      item.answer.length > 500
                          ? '${item.answer.substring(0, 500)}...'
                          : item.answer,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  if (item.humanScores.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final s in item.humanScores)
                      Text(
                        'Human score — Correctness: ${s.correctness}/2, Clarity: ${s.clarity}/2'
                        '${s.notes != null && s.notes!.isNotEmpty ? ' (${s.notes})' : ''}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                  if (item.aiJudgeScores.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    for (final s in item.aiJudgeScores)
                      Text(
                        'AI-judge score (separate) — Correctness: ${s.correctness}/2, Clarity: ${s.clarity}/2',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                  if (isBusy) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: isBusy ? null : () => onScoreResult(item),
                        icon: const Icon(Icons.rate_review_outlined),
                        label: const Text('Score (0/1/2)'),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 180,
                          maxWidth: 260,
                        ),
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Failure label',
                            border: OutlineInputBorder(),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 2,
                            ),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String?>(
                              value: item.failureLabel,
                              isExpanded: true,
                              items: [
                                const DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text('None'),
                                ),
                                for (final lbl in kEvalFailureLabels)
                                  DropdownMenuItem<String?>(
                                    value: lbl,
                                    child: Text(
                                      formatFailureLabelDisplay(lbl),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: isBusy
                                  ? null
                                  : (val) =>
                                        onFailureLabelChanged(item.id, val),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _QuestionsTab extends StatelessWidget {
  const _QuestionsTab({
    required this.state,
    required this.onSplitFilterChanged,
    required this.onCategoryFilterChanged,
    required this.onAddQuestion,
    required this.onRefresh,
  });

  final EvaluationState state;
  final void Function(String? split) onSplitFilterChanged;
  final void Function(String? category) onCategoryFilterChanged;
  final Future<void> Function() onAddQuestion;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final filterBar = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fieldWidth = constraints.maxWidth < 520
              ? constraints.maxWidth
              : 200.0;
          return Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: fieldWidth,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Split filter',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      value: state.splitFilter,
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All splits'),
                        ),
                        for (final s in kEvalSplits)
                          DropdownMenuItem<String?>(value: s, child: Text(s)),
                      ],
                      onChanged: onSplitFilterChanged,
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: fieldWidth,
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Category filter',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      value: state.categoryFilter,
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All categories'),
                        ),
                        for (final c in kEvalCategories)
                          DropdownMenuItem<String?>(value: c, child: Text(c)),
                      ],
                      onChanged: onCategoryFilterChanged,
                    ),
                  ),
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: () => unawaited(onAddQuestion()),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add question'),
              ),
            ],
          );
        },
      ),
    );

    final emptyOrLoading =
        (state.isLoadingQuestions && state.questions.isEmpty) ||
        state.questions.isEmpty;

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 20),
        itemCount: emptyOrLoading ? 2 : 1 + state.questions.length,
        itemBuilder: (context, index) {
          if (index == 0) {
            return filterBar;
          }
          if (state.isLoadingQuestions && state.questions.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (state.questions.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No evaluation questions found for the current filter.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            );
          }

          final q = state.questions[index - 1];
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Card(
              elevation: 0,
              color: scheme.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      q.questionText,
                      style: theme.textTheme.titleSmall?.copyWith(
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
                          label: Text('Split: ${q.split}'),
                        ),
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(q.category),
                        ),
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text('${q.product} • ${q.version}'),
                        ),
                        if (q.isUnsupported)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: scheme.errorContainer,
                            label: const Text('Expect refusal'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Symptom: ${q.symptom}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Expected checks: ${q.expectedChecks}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (q.expectedSource != null &&
                        q.expectedSource!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Expected source: ${q.expectedSource}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

String _formatTimestamp(DateTime? dt) {
  if (dt == null) {
    return 'N/A';
  }
  final local = dt.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
