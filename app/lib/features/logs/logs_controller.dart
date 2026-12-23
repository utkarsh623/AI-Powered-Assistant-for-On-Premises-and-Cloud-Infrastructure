import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/models/log_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

const int kMaxLogFileBytes = 256 * 1024;

class SyntheticLogPreset {
  const SyntheticLogPreset({
    required this.label,
    required this.filename,
    required this.product,
    required this.version,
    required this.content,
  });

  final String label;
  final String filename;
  final String product;
  final String version;
  final String content;
}

const List<SyntheticLogPreset> kSyntheticLogPresets = <SyntheticLogPreset>[
  SyntheticLogPreset(
    label: 'Synthetic WinRM & DNS 1014 Log',
    filename: 'synthetic-winrm-dns.log',
    product: 'Windows Server',
    version: '2022',
    content:
        '''2026-12-13T10:14:02Z INFO Starting WinRM diagnostic on HostName=SRV-APP-01
2026-12-13T10:14:04Z WARN Binding check against https://svc_user:SyntheticPass99!@dc01.corp.example.com:5986 from 10.24.18.42
2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events name resolution timed out for ddc01.lab.internal (192.168.55.101)
2026-12-13T10:14:06Z ERROR WinRM client failed with error 0x80090322 using Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJkZW1vIn0.fakeSig99
2026-12-13T10:14:07Z INFO Alert contact: ops-team@synthetic-lab.example.org''',
  ),
  SyntheticLogPreset(
    label: 'Synthetic Citrix VDA 1022 Log',
    filename: 'synthetic-citrix-vda.txt',
    product: 'Citrix',
    version: '2402 LTSR',
    content:
        '''2026-12-13T11:02:10Z INFO Citrix WorkstationAgent startup on ComputerName=VDA-TEST-04
2026-12-13T11:02:12Z WARN Delivery Controller probe DDC=ddc02.citrix.local (172.16.12.20) failed TCP port 80 check
2026-12-13T11:02:14Z ERROR EventID=1022 Citrix Desktop Service failed registration; ListOfDDCs and ListOfSIDs mismatch (0xA8B)
2026-12-13T11:02:15Z INFO Diagnostics token=ghp_SyntheticDemoToken1234567890abcd''',
  ),
];

typedef LogFilePicker = Future<PickedDocFile?> Function();

Future<PickedDocFile?> defaultPickLogFile() async {
  final picked = await FilePicker.pickFile(
    dialogTitle: 'Select synthetic .log or .txt file (max 256 KB)',
    type: FileType.custom,
    allowedExtensions: const <String>['log', 'txt'],
  );
  if (picked == null) {
    return null;
  }
  final bytes = await picked.readAsBytes();
  if (bytes.isEmpty) {
    throw const ApiFailure(
      kind: ApiFailureKind.validation,
      message: 'Selected log file is empty.',
    );
  }
  if (bytes.length > kMaxLogFileBytes) {
    throw const ApiFailure(
      kind: ApiFailureKind.validation,
      message:
          'Log file exceeds 256 KB cap. Select a smaller synthetic excerpt.',
    );
  }
  return PickedDocFile(
    name: picked.name,
    bytes: bytes,
    sizeBytes: bytes.length,
  );
}

final logFilePickerProvider = Provider<LogFilePicker>(
  (ref) => defaultPickLogFile,
);

class LogsState {
  const LogsState({
    this.filename = 'synthetic.log',
    this.productFilter,
    this.versionFilter,
    this.isRedacting = false,
    this.isTroubleshooting = false,
    this.analysis,
    this.troubleshootResult,
    this.lastNotice,
    this.failure,
  });

  final String filename;
  final String? productFilter;
  final String? versionFilter;
  final bool isRedacting;
  final bool isTroubleshooting;
  final LogAnalyzeResult? analysis;
  final LogTroubleshootResult? troubleshootResult;
  final String? lastNotice;
  final ApiFailure? failure;

  LogsState copyWith({
    String? filename,
    String? productFilter,
    bool clearProductFilter = false,
    String? versionFilter,
    bool clearVersionFilter = false,
    bool? isRedacting,
    bool? isTroubleshooting,
    LogAnalyzeResult? analysis,
    bool clearAnalysis = false,
    LogTroubleshootResult? troubleshootResult,
    bool clearTroubleshootResult = false,
    String? lastNotice,
    bool clearNotice = false,
    ApiFailure? failure,
    bool clearFailure = false,
  }) {
    return LogsState(
      filename: filename ?? this.filename,
      productFilter: clearProductFilter
          ? null
          : (productFilter ?? this.productFilter),
      versionFilter: clearVersionFilter
          ? null
          : (versionFilter ?? this.versionFilter),
      isRedacting: isRedacting ?? this.isRedacting,
      isTroubleshooting: isTroubleshooting ?? this.isTroubleshooting,
      analysis: clearAnalysis ? null : (analysis ?? this.analysis),
      troubleshootResult: clearTroubleshootResult
          ? null
          : (troubleshootResult ?? this.troubleshootResult),
      lastNotice: clearNotice ? null : (lastNotice ?? this.lastNotice),
      failure: clearFailure ? null : (failure ?? this.failure),
    );
  }
}

class LogsController extends Notifier<LogsState> {
  @override
  LogsState build() {
    ref.watch(authControllerProvider.select((s) => (s.userId, s.status)));
    return const LogsState();
  }

  void setProductFilter(String? product) {
    final normalized = (product == null || product.isEmpty) ? null : product;
    state = state.copyWith(
      productFilter: normalized,
      clearProductFilter: normalized == null,
    );
  }

  void setVersionFilter(String? version) {
    final normalized = (version == null || version.isEmpty) ? null : version;
    state = state.copyWith(
      versionFilter: normalized,
      clearVersionFilter: normalized == null,
    );
  }

  Future<bool> pickAndRedactFile() async {
    final scope = ref;
    state = state.copyWith(clearFailure: true, clearNotice: true);
    try {
      final picked = await ref.read(logFilePickerProvider)();
      if (!scope.mounted || picked == null) {
        return false;
      }
      state = state.copyWith(
        isRedacting: true,
        filename: picked.name,
        clearAnalysis: true,
        clearTroubleshootResult: true,
      );
      final apiClient = ref.read(apiClientProvider);
      final result = await apiClient.uploadLogFile(
        file: picked,
        productFilter: state.productFilter,
        versionFilter: state.versionFilter,
      );
      if (!scope.mounted) return false;
      state = state.copyWith(
        isRedacting: false,
        analysis: result,
        lastNotice:
            'Redacted ${result.redactionCount} sensitive item(s) on the server. Review the preview before AI analysis.',
      );
      return true;
    } on ApiFailure catch (err) {
      if (!scope.mounted) return false;
      state = state.copyWith(isRedacting: false, failure: err);
      return false;
    } catch (_) {
      if (!scope.mounted) return false;
      state = state.copyWith(
        isRedacting: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not upload or redact log file.',
        ),
      );
      return false;
    }
  }

  Future<bool> analyzePastedText({
    required String filename,
    required String content,
  }) async {
    final scope = ref;
    final safeName = filename.trim().isEmpty
        ? 'synthetic.log'
        : filename.trim();
    state = state.copyWith(
      isRedacting: true,
      filename: safeName,
      clearAnalysis: true,
      clearFailure: true,
      clearNotice: true,
      clearTroubleshootResult: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final result = await apiClient.analyzeLogText(
        filename: safeName,
        content: content,
        productFilter: state.productFilter,
        versionFilter: state.versionFilter,
      );
      if (!scope.mounted) return false;
      state = state.copyWith(
        isRedacting: false,
        analysis: result,
        lastNotice:
            'Redacted ${result.redactionCount} sensitive item(s) on the server. Review the preview before AI analysis.',
      );
      return true;
    } on ApiFailure catch (err) {
      if (!scope.mounted) return false;
      state = state.copyWith(isRedacting: false, failure: err);
      return false;
    } catch (_) {
      if (!scope.mounted) return false;
      state = state.copyWith(
        isRedacting: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not redact log snippet.',
        ),
      );
      return false;
    }
  }

  Future<bool> troubleshootApproved({
    required String approvedRedactedText,
    String? userQuestion,
  }) async {
    final scope = ref;
    final filename = state.analysis?.filename ?? state.filename;
    state = state.copyWith(
      isTroubleshooting: true,
      clearTroubleshootResult: true,
      clearFailure: true,
      clearNotice: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final res = await apiClient.troubleshootApprovedLog(
        filename: filename,
        approvedRedactedText: approvedRedactedText,
        userQuestion: userQuestion,
        productFilter: state.productFilter,
        versionFilter: state.versionFilter,
      );
      if (!scope.mounted) return false;
      unawaited(ref.read(authControllerProvider.notifier).refreshProfile());
      state = state.copyWith(
        isTroubleshooting: false,
        troubleshootResult: res,
        lastNotice:
            'Generated grounded answer from approved redacted log (${res.citations.length} verified citation(s)).',
      );
      return true;
    } on ApiFailure catch (err) {
      if (!scope.mounted) return false;
      state = state.copyWith(isTroubleshooting: false, failure: err);
      return false;
    } catch (_) {
      if (!scope.mounted) return false;
      state = state.copyWith(
        isTroubleshooting: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not generate grounded troubleshooting answer.',
        ),
      );
      return false;
    }
  }

  void discardDraft() {
    state = state.copyWith(
      clearAnalysis: true,
      clearTroubleshootResult: true,
      clearNotice: true,
      clearFailure: true,
    );
  }

  void clearNotice() {
    state = state.copyWith(clearNotice: true);
  }

  void clearFailure() {
    state = state.copyWith(clearFailure: true);
  }
}

final logsControllerProvider =
    NotifierProvider.autoDispose<LogsController, LogsState>(LogsController.new);
