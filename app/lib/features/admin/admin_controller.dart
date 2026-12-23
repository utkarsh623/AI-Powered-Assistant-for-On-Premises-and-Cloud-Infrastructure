import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

const List<String> kAdminDocumentStatuses = <String>[
  'pending',
  'processing',
  'ready',
  'failed',
];

const List<String> kAdminJobStatuses = <String>[
  'queued',
  'running',
  'completed',
  'failed',
];

typedef DocumentFilePicker = Future<PickedDocFile?> Function();

Future<PickedDocFile?> defaultPickDocumentFile() async {
  final picked = await FilePicker.pickFile(
    dialogTitle: 'Select PDF, HTML, or Markdown file',
    type: FileType.custom,
    allowedExtensions: const <String>['pdf', 'html', 'htm', 'md', 'markdown'],
  );
  if (picked == null) {
    return null;
  }
  final bytes = await picked.readAsBytes();
  if (bytes.isEmpty) {
    throw const ApiFailure(
      kind: ApiFailureKind.validation,
      message: 'Selected file is empty.',
    );
  }
  return PickedDocFile(
    name: picked.name,
    bytes: bytes,
    sizeBytes: bytes.length,
  );
}

final documentFilePickerProvider = Provider<DocumentFilePicker>(
  (ref) => defaultPickDocumentFile,
);

class AdminState {
  const AdminState({
    this.documents = const <AdminDocumentItem>[],
    this.jobs = const <IngestionJobItem>[],
    this.coverage,
    this.feedback = const <AdminFeedbackItem>[],
    this.statusFilter,
    this.productFilter,
    this.jobStatusFilter,
    this.feedbackRatingFilter,
    this.isLoadingDocuments = false,
    this.isLoadingJobs = false,
    this.isLoadingCoverage = false,
    this.isLoadingFeedback = false,
    this.isUploading = false,
    this.uploadProgress,
    this.busyDocumentId,
    this.busyJobId,
    this.lastNotice,
    this.failure,
  });

  final List<AdminDocumentItem> documents;
  final List<IngestionJobItem> jobs;
  final CoverageReportData? coverage;
  final List<AdminFeedbackItem> feedback;
  final String? statusFilter;
  final String? productFilter;
  final String? jobStatusFilter;
  final int? feedbackRatingFilter;
  final bool isLoadingDocuments;
  final bool isLoadingJobs;
  final bool isLoadingCoverage;
  final bool isLoadingFeedback;
  final bool isUploading;
  final double? uploadProgress;
  final String? busyDocumentId;
  final String? busyJobId;
  final String? lastNotice;
  final ApiFailure? failure;

  AdminState copyWith({
    List<AdminDocumentItem>? documents,
    List<IngestionJobItem>? jobs,
    CoverageReportData? coverage,
    bool clearCoverage = false,
    List<AdminFeedbackItem>? feedback,
    String? statusFilter,
    bool clearStatusFilter = false,
    String? productFilter,
    bool clearProductFilter = false,
    String? jobStatusFilter,
    bool clearJobStatusFilter = false,
    int? feedbackRatingFilter,
    bool clearFeedbackRatingFilter = false,
    bool? isLoadingDocuments,
    bool? isLoadingJobs,
    bool? isLoadingCoverage,
    bool? isLoadingFeedback,
    bool? isUploading,
    double? uploadProgress,
    bool clearUploadProgress = false,
    String? busyDocumentId,
    bool clearBusyDocumentId = false,
    String? busyJobId,
    bool clearBusyJobId = false,
    String? lastNotice,
    bool clearNotice = false,
    ApiFailure? failure,
    bool clearFailure = false,
  }) {
    return AdminState(
      documents: documents ?? this.documents,
      jobs: jobs ?? this.jobs,
      coverage: clearCoverage ? null : (coverage ?? this.coverage),
      feedback: feedback ?? this.feedback,
      statusFilter: clearStatusFilter
          ? null
          : (statusFilter ?? this.statusFilter),
      productFilter: clearProductFilter
          ? null
          : (productFilter ?? this.productFilter),
      jobStatusFilter: clearJobStatusFilter
          ? null
          : (jobStatusFilter ?? this.jobStatusFilter),
      feedbackRatingFilter: clearFeedbackRatingFilter
          ? null
          : (feedbackRatingFilter ?? this.feedbackRatingFilter),
      isLoadingDocuments: isLoadingDocuments ?? this.isLoadingDocuments,
      isLoadingJobs: isLoadingJobs ?? this.isLoadingJobs,
      isLoadingCoverage: isLoadingCoverage ?? this.isLoadingCoverage,
      isLoadingFeedback: isLoadingFeedback ?? this.isLoadingFeedback,
      isUploading: isUploading ?? this.isUploading,
      uploadProgress: clearUploadProgress
          ? null
          : (uploadProgress ?? this.uploadProgress),
      busyDocumentId: clearBusyDocumentId
          ? null
          : (busyDocumentId ?? this.busyDocumentId),
      busyJobId: clearBusyJobId ? null : (busyJobId ?? this.busyJobId),
      lastNotice: clearNotice ? null : (lastNotice ?? this.lastNotice),
      failure: clearFailure ? null : (failure ?? this.failure),
    );
  }
}

class AdminController extends Notifier<AdminState> {
  @override
  AdminState build() {
    final adminId = ref.watch(
      authControllerProvider.select((s) => s.isAdmin ? s.userId : null),
    );
    if (adminId != null) {
      Future<void>.microtask(refreshAll);
      return const AdminState(
        isLoadingDocuments: true,
        isLoadingJobs: true,
        isLoadingCoverage: true,
        isLoadingFeedback: true,
      );
    }
    return const AdminState();
  }

  Future<void> refreshAll() async {
    await Future.wait<void>(<Future<void>>[
      loadDocuments(),
      loadJobs(),
      loadCoverage(),
      loadFeedback(),
    ]);
  }

  Future<void> loadDocuments() async {
    state = state.copyWith(isLoadingDocuments: true, clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final docs = await apiClient.listAdminDocuments(
        status: state.statusFilter,
        product: state.productFilter,
      );
      state = state.copyWith(
        documents: docs,
        isLoadingDocuments: false,
        clearFailure: true,
      );
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingDocuments: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingDocuments: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load knowledge documents.',
        ),
      );
    }
  }

  void setStatusFilter(String? status) {
    final normalized = (status == null || status.isEmpty) ? null : status;
    state = state.copyWith(
      statusFilter: normalized,
      clearStatusFilter: normalized == null,
    );
    unawaited(loadDocuments());
  }

  void setProductFilter(String? product) {
    final normalized = (product == null || product.isEmpty) ? null : product;
    state = state.copyWith(
      productFilter: normalized,
      clearProductFilter: normalized == null,
    );
    unawaited(loadDocuments());
  }

  Future<void> loadJobs() async {
    state = state.copyWith(isLoadingJobs: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final jobs = await apiClient.listAdminIngestionJobs(
        status: state.jobStatusFilter,
      );
      state = state.copyWith(jobs: jobs, isLoadingJobs: false);
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingJobs: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingJobs: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load ingestion jobs.',
        ),
      );
    }
  }

  void setJobStatusFilter(String? status) {
    final normalized = (status == null || status.isEmpty) ? null : status;
    state = state.copyWith(
      jobStatusFilter: normalized,
      clearJobStatusFilter: normalized == null,
    );
    unawaited(loadJobs());
  }

  Future<void> loadCoverage() async {
    state = state.copyWith(isLoadingCoverage: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final report = await apiClient.fetchAdminCoverage();
      state = state.copyWith(coverage: report, isLoadingCoverage: false);
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingCoverage: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingCoverage: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load knowledge coverage report.',
        ),
      );
    }
  }

  Future<void> loadFeedback() async {
    state = state.copyWith(isLoadingFeedback: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final items = await apiClient.listAdminFeedback(
        rating: state.feedbackRatingFilter,
      );
      state = state.copyWith(feedback: items, isLoadingFeedback: false);
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingFeedback: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingFeedback: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load user feedback.',
        ),
      );
    }
  }

  void setFeedbackRatingFilter(int? rating) {
    state = state.copyWith(
      feedbackRatingFilter: rating,
      clearFeedbackRatingFilter: rating == null,
    );
    unawaited(loadFeedback());
  }

  Future<IngestionOutcome?> uploadPickedFile({
    required PickedDocFile file,
    required String product,
    required String version,
    String? title,
    String? sourceUrl,
    bool forceReindex = false,
  }) async {
    state = state.copyWith(
      isUploading: true,
      uploadProgress: 0.0,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final outcome = await apiClient.uploadAdminDocument(
        file: file,
        product: product,
        version: version,
        title: title,
        sourceUrl: sourceUrl,
        forceReindex: forceReindex,
        onSendProgress: (sent, total) {
          if (total > 0) {
            state = state.copyWith(
              uploadProgress: (sent / total).clamp(0.0, 1.0),
            );
          }
        },
      );
      state = state.copyWith(
        isUploading: false,
        clearUploadProgress: true,
        lastNotice: _formatOutcomeNotice(outcome),
      );
      await Future.wait<void>(<Future<void>>[
        loadDocuments(),
        loadJobs(),
        loadCoverage(),
      ]);
      return outcome;
    } on ApiFailure catch (err) {
      state = state.copyWith(
        isUploading: false,
        clearUploadProgress: true,
        failure: err,
      );
      unawaited(loadJobs());
      return null;
    } catch (_) {
      state = state.copyWith(
        isUploading: false,
        clearUploadProgress: true,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Upload failed before ingestion completed.',
        ),
      );
      return null;
    }
  }

  Future<IngestionOutcome?> importFromUrl({
    required String sourceUrl,
    required String product,
    required String version,
    String? title,
    bool forceReindex = false,
  }) async {
    state = state.copyWith(
      isUploading: true,
      clearUploadProgress: true,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final outcome = await apiClient.importAdminDocumentUrl(
        sourceUrl: sourceUrl,
        product: product,
        version: version,
        title: title,
        forceReindex: forceReindex,
      );
      state = state.copyWith(
        isUploading: false,
        lastNotice: _formatOutcomeNotice(outcome),
      );
      await Future.wait<void>(<Future<void>>[
        loadDocuments(),
        loadJobs(),
        loadCoverage(),
      ]);
      return outcome;
    } on ApiFailure catch (err) {
      state = state.copyWith(isUploading: false, failure: err);
      unawaited(loadJobs());
      return null;
    } catch (_) {
      state = state.copyWith(
        isUploading: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'URL import failed before ingestion completed.',
        ),
      );
      return null;
    }
  }

  Future<bool> updateDocumentMetadata({
    required String documentId,
    required String title,
    required String product,
    required String version,
    String? sourceUrl,
    required bool clearSourceUrl,
  }) async {
    state = state.copyWith(
      busyDocumentId: documentId,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final updated = await apiClient.updateAdminDocument(
        documentId: documentId,
        title: title,
        product: product,
        version: version,
        sourceUrl: sourceUrl,
        clearSourceUrl: clearSourceUrl,
      );
      final updatedList = state.documents
          .map((d) => d.id == documentId ? updated : d)
          .toList();
      state = state.copyWith(
        documents: updatedList,
        clearBusyDocumentId: true,
        lastNotice: 'Updated metadata for "${updated.title}".',
      );
      await loadCoverage();
      return true;
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusyDocumentId: true, failure: err);
      return false;
    } catch (_) {
      state = state.copyWith(
        clearBusyDocumentId: true,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not save document metadata changes.',
        ),
      );
      return false;
    }
  }

  Future<bool> deleteDocument(AdminDocumentItem doc) async {
    state = state.copyWith(
      busyDocumentId: doc.id,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      await apiClient.deleteAdminDocument(doc.id);
      state = state.copyWith(
        documents: state.documents.where((d) => d.id != doc.id).toList(),
        clearBusyDocumentId: true,
        lastNotice: 'Deleted "${doc.title}" and its indexed chunks.',
      );
      await Future.wait<void>(<Future<void>>[loadJobs(), loadCoverage()]);
      return true;
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusyDocumentId: true, failure: err);
      return false;
    } catch (_) {
      state = state.copyWith(
        clearBusyDocumentId: true,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not delete document.',
        ),
      );
      return false;
    }
  }

  Future<void> reindexDocument(AdminDocumentItem doc) async {
    state = state.copyWith(
      busyDocumentId: doc.id,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final outcome = await apiClient.reindexAdminDocument(doc.id);
      final notice = outcome != null
          ? _formatOutcomeNotice(outcome)
          : 'Queued reindex job for "${doc.title}".';
      state = state.copyWith(clearBusyDocumentId: true, lastNotice: notice);
      await Future.wait<void>(<Future<void>>[
        loadDocuments(),
        loadJobs(),
        loadCoverage(),
      ]);
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusyDocumentId: true, failure: err);
      unawaited(loadJobs());
    } catch (_) {
      state = state.copyWith(
        clearBusyDocumentId: true,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not reindex document.',
        ),
      );
    }
  }

  Future<void> resumeJob(IngestionJobItem job) async {
    state = state.copyWith(
      busyJobId: job.id,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final outcome = await apiClient.resumeAdminIngestionJob(job.id);
      state = state.copyWith(
        clearBusyJobId: true,
        lastNotice: _formatOutcomeNotice(outcome),
      );
      await Future.wait<void>(<Future<void>>[
        loadDocuments(),
        loadJobs(),
        loadCoverage(),
      ]);
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusyJobId: true, failure: err);
      unawaited(loadJobs());
    } catch (_) {
      state = state.copyWith(
        clearBusyJobId: true,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not resume ingestion job.',
        ),
      );
    }
  }

  Future<DocumentChunksResponse> loadDocumentChunks({
    required String documentId,
    int limit = 20,
    int offset = 0,
  }) async {
    final apiClient = ref.read(apiClientProvider);
    return apiClient.listAdminDocumentChunks(
      documentId: documentId,
      limit: limit,
      offset: offset,
    );
  }

  void clearNotice() {
    state = state.copyWith(clearNotice: true);
  }

  void clearFailure() {
    state = state.copyWith(clearFailure: true);
  }

  String _formatOutcomeNotice(IngestionOutcome outcome) {
    if (outcome.action == 'skipped') {
      return 'Skipped unchanged content for "${outcome.title}" (${outcome.chunkCount} chunks already indexed).';
    }
    final verb = outcome.action == 'reindexed' ? 'Reindexed' : 'Indexed';
    return '$verb "${outcome.title}" (${outcome.chunkCount} chunks, ${outcome.totalTokens} tokens).';
  }
}

final adminControllerProvider = NotifierProvider<AdminController, AdminState>(
  AdminController.new,
);
