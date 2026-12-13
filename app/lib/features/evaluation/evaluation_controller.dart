import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/evaluation_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

class EvaluationState {
  const EvaluationState({
    this.questions = const <EvalQuestionItem>[],
    this.runs = const <EvalRunItem>[],
    this.selectedRunDetails,
    this.splitFilter,
    this.categoryFilter,
    this.isLoadingQuestions = false,
    this.isLoadingRuns = false,
    this.isLoadingResults = false,
    this.isExecutingRun = false,
    this.busyResultId,
    this.lastNotice,
    this.failure,
  });

  final List<EvalQuestionItem> questions;
  final List<EvalRunItem> runs;
  final EvalRunDetails? selectedRunDetails;
  final String? splitFilter;
  final String? categoryFilter;
  final bool isLoadingQuestions;
  final bool isLoadingRuns;
  final bool isLoadingResults;
  final bool isExecutingRun;
  final String? busyResultId;
  final String? lastNotice;
  final ApiFailure? failure;

  EvaluationState copyWith({
    List<EvalQuestionItem>? questions,
    List<EvalRunItem>? runs,
    EvalRunDetails? selectedRunDetails,
    bool clearSelectedRunDetails = false,
    String? splitFilter,
    bool clearSplitFilter = false,
    String? categoryFilter,
    bool clearCategoryFilter = false,
    bool? isLoadingQuestions,
    bool? isLoadingRuns,
    bool? isLoadingResults,
    bool? isExecutingRun,
    String? busyResultId,
    bool clearBusyResultId = false,
    String? lastNotice,
    bool clearNotice = false,
    ApiFailure? failure,
    bool clearFailure = false,
  }) {
    return EvaluationState(
      questions: questions ?? this.questions,
      runs: runs ?? this.runs,
      selectedRunDetails: clearSelectedRunDetails
          ? null
          : (selectedRunDetails ?? this.selectedRunDetails),
      splitFilter: clearSplitFilter ? null : (splitFilter ?? this.splitFilter),
      categoryFilter: clearCategoryFilter
          ? null
          : (categoryFilter ?? this.categoryFilter),
      isLoadingQuestions: isLoadingQuestions ?? this.isLoadingQuestions,
      isLoadingRuns: isLoadingRuns ?? this.isLoadingRuns,
      isLoadingResults: isLoadingResults ?? this.isLoadingResults,
      isExecutingRun: isExecutingRun ?? this.isExecutingRun,
      busyResultId: clearBusyResultId
          ? null
          : (busyResultId ?? this.busyResultId),
      lastNotice: clearNotice ? null : (lastNotice ?? this.lastNotice),
      failure: clearFailure ? null : (failure ?? this.failure),
    );
  }
}

class EvaluationController extends Notifier<EvaluationState> {
  @override
  EvaluationState build() {
    final auth = ref.watch(authControllerProvider);
    if (auth.isAuthenticated && auth.isAdmin) {
      Future<void>.microtask(refreshAll);
      return const EvaluationState(
        isLoadingQuestions: true,
        isLoadingRuns: true,
      );
    }
    return const EvaluationState();
  }

  Future<void> refreshAll() async {
    await Future.wait<void>(<Future<void>>[
      loadQuestions(),
      loadRuns(selectFirstIfNone: true),
    ]);
  }

  Future<void> loadQuestions() async {
    state = state.copyWith(isLoadingQuestions: true, clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final list = await apiClient.listEvalQuestions(
        split: state.splitFilter,
        category: state.categoryFilter,
      );
      state = state.copyWith(questions: list, isLoadingQuestions: false);
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingQuestions: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingQuestions: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load evaluation benchmark questions.',
        ),
      );
    }
  }

  void setSplitFilter(String? split) {
    final normalized = (split == null || split.isEmpty) ? null : split;
    state = state.copyWith(
      splitFilter: normalized,
      clearSplitFilter: normalized == null,
    );
    unawaited(loadQuestions());
  }

  void setCategoryFilter(String? category) {
    final normalized = (category == null || category.isEmpty) ? null : category;
    state = state.copyWith(
      categoryFilter: normalized,
      clearCategoryFilter: normalized == null,
    );
    unawaited(loadQuestions());
  }

  Future<void> loadRuns({bool selectFirstIfNone = false}) async {
    state = state.copyWith(isLoadingRuns: true, clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final list = await apiClient.listEvalRuns();
      state = state.copyWith(runs: list, isLoadingRuns: false);

      final currentRunId = state.selectedRunDetails?.run.id;
      if (list.isNotEmpty && (currentRunId != null || selectFirstIfNone)) {
        final targetId =
            (currentRunId != null && list.any((r) => r.id == currentRunId))
            ? currentRunId
            : list.first.id;
        await selectRun(targetId);
      } else if (list.isEmpty) {
        state = state.copyWith(clearSelectedRunDetails: true);
      }
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingRuns: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingRuns: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load evaluation runs.',
        ),
      );
    }
  }

  Future<void> selectRun(String runId) async {
    state = state.copyWith(isLoadingResults: true, clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final details = await apiClient.fetchEvalRunResults(runId);
      state = state.copyWith(
        selectedRunDetails: details,
        isLoadingResults: false,
      );
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingResults: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingResults: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load results for selected evaluation run.',
        ),
      );
    }
  }

  Future<bool> createAndExecuteRun({
    required String name,
    required String mode,
    required String split,
    int? chunkSize,
  }) async {
    state = state.copyWith(
      isExecutingRun: true,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final details = await apiClient.createAndExecuteEvalRun(
        name: name,
        mode: mode,
        split: split,
        settingsJson: <String, dynamic>{
          'split': split,
          'chunkSize': ?chunkSize,
        },
      );
      state = state.copyWith(
        isExecutingRun: false,
        selectedRunDetails: details,
        lastNotice:
            'Completed evaluation run "${details.run.name}" (${details.results.length} results, ${details.summary.errorCount} errors).',
      );
      await loadRuns();
      return true;
    } on ApiFailure catch (err) {
      state = state.copyWith(isExecutingRun: false, failure: err);
      return false;
    } catch (_) {
      state = state.copyWith(
        isExecutingRun: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Evaluation run failed to execute.',
        ),
      );
      return false;
    }
  }

  Future<bool> createQuestion({
    required String category,
    required String product,
    required String version,
    required String symptom,
    required String questionText,
    required String expectedChecks,
    String? expectedSource,
    required bool isUnsupported,
    required String split,
  }) async {
    state = state.copyWith(clearFailure: true, clearNotice: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      await apiClient.createEvalQuestion(
        category: category,
        product: product,
        version: version,
        symptom: symptom,
        questionText: questionText,
        expectedChecks: expectedChecks,
        expectedSource: expectedSource,
        isUnsupported: isUnsupported,
        split: split,
      );
      state = state.copyWith(lastNotice: 'Added question to $split split.');
      await loadQuestions();
      return true;
    } on ApiFailure catch (err) {
      state = state.copyWith(failure: err);
      return false;
    } catch (_) {
      state = state.copyWith(
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not save evaluation question.',
        ),
      );
      return false;
    }
  }

  Future<bool> submitHumanScore({
    required String resultId,
    required int correctness,
    required int clarity,
    String? notes,
  }) async {
    state = state.copyWith(
      busyResultId: resultId,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      await apiClient.submitEvalScore(
        resultId: resultId,
        correctness: correctness,
        clarity: clarity,
        notes: notes,
      );
      final runId = state.selectedRunDetails?.run.id;
      if (runId != null) {
        await Future.wait<void>(<Future<void>>[selectRun(runId), loadRuns()]);
      }
      state = state.copyWith(
        clearBusyResultId: true,
        lastNotice:
            'Saved human review score (Correctness: $correctness, Clarity: $clarity).',
      );
      return true;
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusyResultId: true, failure: err);
      return false;
    } catch (_) {
      state = state.copyWith(
        clearBusyResultId: true,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not save human review score.',
        ),
      );
      return false;
    }
  }

  Future<void> setFailureLabel({
    required String resultId,
    String? failureLabel,
  }) async {
    state = state.copyWith(
      busyResultId: resultId,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      await apiClient.updateEvalResultFailureLabel(
        resultId: resultId,
        failureLabel: failureLabel,
      );
      final runId = state.selectedRunDetails?.run.id;
      if (runId != null) {
        await Future.wait<void>(<Future<void>>[selectRun(runId), loadRuns()]);
      }
      state = state.copyWith(
        clearBusyResultId: true,
        lastNotice: failureLabel == null
            ? 'Cleared failure taxonomy label.'
            : 'Updated failure label to ${formatFailureLabelDisplay(failureLabel)}.',
      );
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusyResultId: true, failure: err);
    } catch (_) {
      state = state.copyWith(
        clearBusyResultId: true,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not update failure label.',
        ),
      );
    }
  }

  Future<String?> fetchRunCsv(String runId) async {
    state = state.copyWith(clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      return await apiClient.exportEvalRunCsv(runId);
    } on ApiFailure catch (err) {
      state = state.copyWith(failure: err);
      return null;
    } catch (_) {
      state = state.copyWith(
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Failed to export evaluation run CSV.',
        ),
      );
      return null;
    }
  }

  Future<String?> fetchSummaryCsv() async {
    state = state.copyWith(clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      return await apiClient.exportEvalSummaryCsv();
    } on ApiFailure catch (err) {
      state = state.copyWith(failure: err);
      return null;
    } catch (_) {
      state = state.copyWith(
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Failed to export comparison summary CSV.',
        ),
      );
      return null;
    }
  }

  void clearNotice() {
    state = state.copyWith(clearNotice: true);
  }

  void clearFailure() {
    state = state.copyWith(clearFailure: true);
  }
}

final evaluationControllerProvider =
    NotifierProvider<EvaluationController, EvaluationState>(
      EvaluationController.new,
    );
