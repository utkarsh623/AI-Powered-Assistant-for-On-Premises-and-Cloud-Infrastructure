import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/admin/admin_controller.dart';
import 'package:infra_assist/features/admin/widgets/admin_dialogs.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/chat/chat_controller.dart';

class AdminScreen extends ConsumerStatefulWidget {
  const AdminScreen({super.key});

  @override
  ConsumerState<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends ConsumerState<AdminScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _openUploadDialog() async {
    ref.read(adminControllerProvider.notifier).clearFailure();
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const UploadDocumentDialog(),
    );
  }

  Future<void> _openImportUrlDialog() async {
    ref.read(adminControllerProvider.notifier).clearFailure();
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const ImportUrlDialog(),
    );
  }

  Future<void> _editDocument(AdminDocumentItem doc) async {
    final result = await showDialog<EditDocumentResult>(
      context: context,
      builder: (_) => EditDocumentMetadataDialog(document: doc),
    );
    if (result == null || !mounted) {
      return;
    }
    await ref
        .read(adminControllerProvider.notifier)
        .updateDocumentMetadata(
          documentId: doc.id,
          title: result.title,
          product: result.product,
          version: result.version,
          sourceUrl: result.sourceUrl,
          clearSourceUrl: result.clearSourceUrl,
        );
  }

  Future<void> _confirmDeleteDocument(AdminDocumentItem doc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Delete document?'),
          content: Text(
            'Remove "${doc.title}" (${doc.product} • ${doc.version}) and all of its indexed chunks? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }
    await ref.read(adminControllerProvider.notifier).deleteDocument(doc);
  }

  Future<void> _openChunkPreview(AdminDocumentItem doc) async {
    await showDialog<void>(
      context: context,
      builder: (_) => ChunkPreviewDialog(document: doc),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!authState.isAdmin) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: StatusBanner(
              severity: AppBannerSeverity.error,
              title: 'Administrator access required',
              message:
                  'Your account does not have the admin role required to manage knowledge sources.',
            ),
          ),
        ),
      );
    }

    final state = ref.watch(adminControllerProvider);
    final controller = ref.read(adminControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: scheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Admin Knowledge Sources',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Upload documents, inspect chunks, monitor ingestion jobs, check scenario coverage, and review answer feedback.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: state.isUploading ? null : _openUploadDialog,
                      icon: const Icon(Icons.upload_file_rounded),
                      label: const Text('Upload file'),
                    ),
                    OutlinedButton.icon(
                      onPressed: state.isUploading
                          ? null
                          : _openImportUrlDialog,
                      icon: const Icon(Icons.link_rounded),
                      label: const Text('Import URL'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => unawaited(controller.refreshAll()),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Refresh all'),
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
              title: 'Completed',
              message: state.lastNotice!,
              onDismiss: controller.clearNotice,
            ),
          ),
        if (state.failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: StatusBanner(
              severity: state.failure!.kind == ApiFailureKind.offline
                  ? AppBannerSeverity.offline
                  : AppBannerSeverity.error,
              title: 'Admin request issue',
              message: state.failure!.message,
              onRetry: () => unawaited(controller.refreshAll()),
              onDismiss: controller.clearFailure,
            ),
          ),
        Material(
          color: scheme.surface,
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(
                icon: const Icon(Icons.folder_copy_outlined),
                text: 'Documents (${state.documents.length})',
              ),
              Tab(
                icon: const Icon(Icons.work_history_outlined),
                text: 'Jobs (${state.jobs.length})',
              ),
              const Tab(
                icon: Icon(Icons.donut_small_outlined),
                text: 'Coverage',
              ),
              Tab(
                icon: const Icon(Icons.reviews_outlined),
                text: 'Feedback (${state.feedback.length})',
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _DocumentsTab(
                state: state,
                onProductFilterChanged: controller.setProductFilter,
                onStatusFilterChanged: controller.setStatusFilter,
                onRefresh: controller.loadDocuments,
                onPreviewChunks: _openChunkPreview,
                onEdit: _editDocument,
                onReindex: controller.reindexDocument,
                onDelete: _confirmDeleteDocument,
              ),
              _JobsTab(
                state: state,
                onStatusFilterChanged: controller.setJobStatusFilter,
                onRefresh: controller.loadJobs,
                onResume: controller.resumeJob,
              ),
              _CoverageTab(state: state, onRefresh: controller.loadCoverage),
              _FeedbackTab(
                state: state,
                onRatingFilterChanged: controller.setFeedbackRatingFilter,
                onRefresh: controller.loadFeedback,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DocumentsTab extends StatelessWidget {
  const _DocumentsTab({
    required this.state,
    required this.onProductFilterChanged,
    required this.onStatusFilterChanged,
    required this.onRefresh,
    required this.onPreviewChunks,
    required this.onEdit,
    required this.onReindex,
    required this.onDelete,
  });

  final AdminState state;
  final void Function(String? product) onProductFilterChanged;
  final void Function(String? status) onStatusFilterChanged;
  final Future<void> Function() onRefresh;
  final Future<void> Function(AdminDocumentItem doc) onPreviewChunks;
  final Future<void> Function(AdminDocumentItem doc) onEdit;
  final Future<void> Function(AdminDocumentItem doc) onReindex;
  final Future<void> Function(AdminDocumentItem doc) onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final productChoices = <String>{
      ...kProductFilterOptions,
      if (state.productFilter != null) state.productFilter!,
      for (final d in state.documents)
        if (d.product.isNotEmpty) d.product,
    }.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fieldWidth = constraints.maxWidth < 520
                  ? constraints.maxWidth
                  : 220.0;
              return Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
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
                              child: Text('All products'),
                            ),
                            for (final p in productChoices)
                              DropdownMenuItem<String?>(
                                value: p,
                                child: Text(p, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: onProductFilterChanged,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: fieldWidth,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Status filter',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          value: state.statusFilter,
                          isExpanded: true,
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('All statuses'),
                            ),
                            for (final s in kAdminDocumentStatuses)
                              DropdownMenuItem<String?>(
                                value: s,
                                child: Text(s),
                              ),
                          ],
                          onChanged: onStatusFilterChanged,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: state.isLoadingDocuments && state.documents.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : state.documents.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.library_books_outlined,
                          size: 48,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No documents match the current filter.',
                          style: theme.textTheme.titleMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Upload a PDF, HTML, or Markdown file or import an official URL to make it searchable.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: onRefresh,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: state.documents.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final doc = state.documents[index];
                      final isBusy = state.busyDocumentId == doc.id;
                      final statusColors = _statusColors(scheme, doc.status);
                      final updatedLabel = _formatTimestamp(
                        doc.updatedAt ?? doc.retrievedAt ?? doc.createdAt,
                      );

                      return Card(
                        elevation: 0,
                        color: scheme.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                doc.title,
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
                                    backgroundColor: statusColors.background,
                                    labelStyle: TextStyle(
                                      color: statusColors.foreground,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    label: Text('Status: ${doc.status}'),
                                  ),
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(doc.product),
                                  ),
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text('Version: ${doc.version}'),
                                  ),
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(doc.docType.toUpperCase()),
                                  ),
                                ],
                              ),
                              if (doc.sourceUrl != null &&
                                  doc.sourceUrl!.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Source URL: ${doc.sourceUrl}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 4),
                              Text(
                                'Updated: $updatedLabel'
                                '${doc.contentHash.length >= 8 ? '  •  Hash: ${doc.contentHash.substring(0, 8)}...' : ''}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              if (isBusy) ...[
                                const SizedBox(height: 8),
                                const LinearProgressIndicator(),
                              ],
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: isBusy
                                        ? null
                                        : () => unawaited(onPreviewChunks(doc)),
                                    icon: const Icon(Icons.article_outlined),
                                    label: const Text('Preview chunks'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: isBusy
                                        ? null
                                        : () => unawaited(onEdit(doc)),
                                    icon: const Icon(Icons.edit_outlined),
                                    label: const Text('Edit metadata'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: isBusy
                                        ? null
                                        : () => unawaited(onReindex(doc)),
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: const Text('Reindex'),
                                  ),
                                  TextButton.icon(
                                    onPressed: isBusy
                                        ? null
                                        : () => unawaited(onDelete(doc)),
                                    style: TextButton.styleFrom(
                                      foregroundColor: scheme.error,
                                      minimumSize: const Size(64, 48),
                                    ),
                                    icon: const Icon(Icons.delete_outline),
                                    label: const Text('Delete'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _JobsTab extends StatelessWidget {
  const _JobsTab({
    required this.state,
    required this.onStatusFilterChanged,
    required this.onRefresh,
    required this.onResume,
  });

  final AdminState state;
  final void Function(String? status) onStatusFilterChanged;
  final Future<void> Function() onRefresh;
  final Future<void> Function(IngestionJobItem job) onResume;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final titleByDocId = <String, String>{
      for (final d in state.documents) d.id: d.title,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fieldWidth = constraints.maxWidth < 480
                  ? constraints.maxWidth
                  : 220.0;
              return Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: fieldWidth,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Job status filter',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          value: state.jobStatusFilter,
                          isExpanded: true,
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('All statuses'),
                            ),
                            for (final s in kAdminJobStatuses)
                              DropdownMenuItem<String?>(
                                value: s,
                                child: Text(s),
                              ),
                          ],
                          onChanged: onStatusFilterChanged,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: state.isLoadingJobs && state.jobs.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : state.jobs.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No ingestion jobs found.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: onRefresh,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: state.jobs.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final job = state.jobs[index];
                      final isBusy = state.busyJobId == job.id;
                      final docTitle =
                          titleByDocId[job.documentId] ??
                          'Document ${job.documentId}';
                      final colors = _statusColors(scheme, job.status);
                      final canResume =
                          job.status == 'failed' || job.status == 'queued';
                      final total = job.totalChunks;

                      return Card(
                        elevation: 0,
                        color: scheme.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                docTitle,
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
                                    backgroundColor: colors.background,
                                    labelStyle: TextStyle(
                                      color: colors.foreground,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    label: Text('Status: ${job.status}'),
                                  ),
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text('Stage: ${job.stage}'),
                                  ),
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(
                                      total != null
                                          ? 'Chunks: ${job.processedChunks}/$total'
                                          : 'Chunks: ${job.processedChunks}',
                                    ),
                                  ),
                                ],
                              ),
                              if (total != null && total > 0) ...[
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: (job.processedChunks / total).clamp(
                                    0.0,
                                    1.0,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                'Created: ${_formatTimestamp(job.createdAt)}'
                                '${job.completedAt != null ? '  •  Finished: ${_formatTimestamp(job.completedAt)}' : ''}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              if (job.errorMessage != null &&
                                  job.errorMessage!.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: scheme.errorContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        Icons.error_outline,
                                        color: scheme.onErrorContainer,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          job.errorMessage!,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: scheme.onErrorContainer,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (canResume) ...[
                                const SizedBox(height: 10),
                                FilledButton.tonalIcon(
                                  onPressed: isBusy
                                      ? null
                                      : () => unawaited(onResume(job)),
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: Text(
                                    isBusy ? 'Resuming...' : 'Resume job',
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _CoverageTab extends StatelessWidget {
  const _CoverageTab({required this.state, required this.onRefresh});

  final AdminState state;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final coverage = state.coverage;

    if (state.isLoadingCoverage && coverage == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (coverage == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: StatusBanner(
            severity: AppBannerSeverity.info,
            message: 'Coverage report is not loaded yet.',
            onRetry: () => unawaited(onRefresh()),
          ),
        ),
      );
    }

    final totals = coverage.totals;

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Corpus Summary',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = constraints.maxWidth >= 700
                    ? 190.0
                    : (constraints.maxWidth >= 420
                          ? (constraints.maxWidth - 10) / 2
                          : constraints.maxWidth);
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _MetricCard(
                      width: cardWidth,
                      label: 'Total documents',
                      value: '${totals.documents}',
                    ),
                    _MetricCard(
                      width: cardWidth,
                      label: 'Ready',
                      value: '${totals.readyDocuments}',
                    ),
                    _MetricCard(
                      width: cardWidth,
                      label: 'Pending',
                      value: '${totals.pendingDocuments}',
                    ),
                    _MetricCard(
                      width: cardWidth,
                      label: 'Failed',
                      value: '${totals.failedDocuments}',
                    ),
                    _MetricCard(
                      width: cardWidth,
                      label: 'Indexed chunks',
                      value: '${totals.chunks}',
                    ),
                    _MetricCard(
                      width: cardWidth,
                      label: 'Total tokens',
                      value: '${totals.totalTokens}',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 20),
            Text(
              'Demo Scenario Coverage',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (coverage.scenarioChecks.isEmpty)
              Text(
                'No scenario checks reported.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              for (final scenario in coverage.scenarioChecks) ...[
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              scenario.scenario,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: scenario.covered
                                  ? scheme.secondaryContainer
                                  : scheme.tertiaryContainer,
                              labelStyle: TextStyle(
                                color: scenario.covered
                                    ? scheme.onSecondaryContainer
                                    : scheme.onTertiaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                              label: Text(
                                scenario.covered ? 'Covered' : 'Needs sources',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${scenario.readyDocuments} ready docs  •  ${scenario.readyChunks} chunks'
                          '${scenario.matchedProducts.isNotEmpty ? '  •  Products: ${scenario.matchedProducts.join(', ')}' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            const SizedBox(height: 12),
            Text(
              'By Document Format',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (coverage.byDocType.isEmpty)
              Text(
                'No documents indexed yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in coverage.byDocType.entries)
                    Chip(
                      label: Text('${entry.key.toUpperCase()}: ${entry.value}'),
                    ),
                ],
              ),
            const SizedBox(height: 20),
            Text(
              'By Product & Version',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (coverage.byProduct.isEmpty)
              Text(
                'No product buckets yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              for (final bucket in coverage.byProduct) ...[
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${bucket.product} (${bucket.version})',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${bucket.readyCount}/${bucket.documentCount} ready  •  ${bucket.chunkCount} chunks  •  ${bucket.tokenCount} tokens',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
          ],
        ),
      ),
    );
  }
}

class _FeedbackTab extends StatelessWidget {
  const _FeedbackTab({
    required this.state,
    required this.onRatingFilterChanged,
    required this.onRefresh,
  });

  final AdminState state;
  final void Function(int? rating) onRatingFilterChanged;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fieldWidth = constraints.maxWidth < 480
                  ? constraints.maxWidth
                  : 220.0;
              return Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: fieldWidth,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Rating filter',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int?>(
                          value: state.feedbackRatingFilter,
                          isExpanded: true,
                          items: const [
                            DropdownMenuItem<int?>(
                              value: null,
                              child: Text('All ratings'),
                            ),
                            DropdownMenuItem<int?>(
                              value: 1,
                              child: Text('Helpful (+1)'),
                            ),
                            DropdownMenuItem<int?>(
                              value: -1,
                              child: Text('Needs work (-1)'),
                            ),
                          ],
                          onChanged: onRatingFilterChanged,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: state.isLoadingFeedback && state.feedback.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : state.feedback.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No user feedback submitted for this filter yet.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: onRefresh,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: state.feedback.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = state.feedback[index];
                      final isPositive = item.rating > 0;
                      final snippet = (item.messageContent ?? '').trim();
                      final preview = snippet.length > 320
                          ? '${snippet.substring(0, 320)}...'
                          : snippet;

                      return Card(
                        elevation: 0,
                        color: scheme.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Chip(
                                    visualDensity: VisualDensity.compact,
                                    backgroundColor: isPositive
                                        ? scheme.secondaryContainer
                                        : scheme.errorContainer,
                                    labelStyle: TextStyle(
                                      color: isPositive
                                          ? scheme.onSecondaryContainer
                                          : scheme.onErrorContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    label: Text(
                                      isPositive
                                          ? 'Helpful (+1)'
                                          : 'Needs work (-1)',
                                    ),
                                  ),
                                  if (item.messageMode != null)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text('Mode: ${item.messageMode}'),
                                    ),
                                  if (item.messageStatus != null)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text('${item.messageStatus}'),
                                    ),
                                  if (item.citationsVerified != null)
                                    Chip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        item.citationsVerified!
                                            ? 'Citations verified'
                                            : 'Citations flagged',
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                (item.comment != null &&
                                        item.comment!.trim().isNotEmpty)
                                    ? 'Comment: ${item.comment!.trim()}'
                                    : 'No written comment provided.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight:
                                      (item.comment != null &&
                                          item.comment!.trim().isNotEmpty)
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color:
                                      (item.comment != null &&
                                          item.comment!.trim().isNotEmpty)
                                      ? scheme.onSurface
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                              if (preview.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: scheme.surface,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    preview,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Text(
                                'Submitted: ${_formatTimestamp(item.createdAt)}'
                                '${item.messageModel != null ? '  •  Model: ${item.messageModel}' : ''}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.width,
    required this.label,
    required this.value,
  });

  final double width;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      width: width,
      child: Card(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

({Color background, Color foreground}) _statusColors(
  ColorScheme scheme,
  String status,
) {
  return switch (status) {
    'ready' || 'completed' => (
      background: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
    ),
    'failed' => (
      background: scheme.errorContainer,
      foreground: scheme.onErrorContainer,
    ),
    'processing' || 'running' => (
      background: scheme.primaryContainer,
      foreground: scheme.onPrimaryContainer,
    ),
    _ => (
      background: scheme.surfaceContainerHighest,
      foreground: scheme.onSurface,
    ),
  };
}

String _formatTimestamp(DateTime? dt) {
  if (dt == null) {
    return 'N/A';
  }
  final local = dt.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
