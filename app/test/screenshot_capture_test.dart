import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/models/evaluation_models.dart';
import 'package:infra_assist/core/models/log_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/network/sse_parser.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/logs/logs_controller.dart';
import 'package:infra_assist/main.dart';

const bool _kCaptureScreenshots = bool.fromEnvironment('CAPTURE_SCREENSHOTS');

class _UiPreviewAuthRepository implements AuthRepository {
  _UiPreviewAuthRepository({bool signedIn = true}) : _signedIn = signedIn;

  final _controller = StreamController<AuthEventNotice>.broadcast();
  final bool _signedIn;

  @override
  Stream<AuthEventNotice> get authEvents => _controller.stream;

  @override
  bool get hasCurrentSession => _signedIn;

  @override
  String? get currentUserId => _signedIn ? 'admin-demo-1' : null;

  @override
  String? get currentUserEmail =>
      _signedIn ? 'upkar.admin@iitp.example.com' : null;

  @override
  Future<String?> getAccessToken() async => _signedIn ? 'demo-jwt-token' : null;

  @override
  Future<void> signInWithPassword({
    required String email,
    required String password,
  }) async {}

  @override
  Future<void> resendConfirmation({required String email}) async {}

  @override
  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  }) async => true;

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<void> updatePassword({required String newPassword}) async {}

  @override
  Future<void> signOut() async {
    _controller.add(const AuthEventNotice(kind: AuthEventKind.signedOut));
  }

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _UiPreviewApiClient implements InfraApiClient {
  @override
  Future<UserProfileBundle> fetchMe() async {
    return const UserProfileBundle(
      user: UserProfile(
        id: 'admin-demo-1',
        email: 'upkar.admin@iitp.example.com',
        name: 'Upkar Chaudhary',
        role: 'admin',
      ),
      quota: QuotaStatus(dailyLimit: 50, usedToday: 4, remainingToday: 46),
    );
  }

  @override
  Future<List<ConversationSummary>> listConversations({
    int limit = 30,
    int offset = 0,
  }) async => <ConversationSummary>[
    ConversationSummary(
      id: 'conv-1',
      title: 'DNS Client Event ID 1014 Timeouts',
      productFilter: 'Windows Server',
      versionFilter: '2022',
      createdAt: DateTime(2026, 12, 13, 10),
      updatedAt: DateTime(2026, 12, 13, 10, 15),
    ),
  ];

  @override
  Future<ConversationSummary> renameConversation({
    required String conversationId,
    required String title,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteConversation(String conversationId) async {}

  @override
  Future<ConversationHistoryResult> fetchConversationMessages(
    String conversationId,
  ) => throw UnimplementedError();

  @override
  Future<ChunkDetail> fetchChunkDetail(String chunkId) async => ChunkDetail(
    id: chunkId,
    documentId: 'doc-2',
    documentTitle: 'DNS Client Resolution Timeouts',
    sourceUrl:
        'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-client-resolution-timeouts',
    product: 'Windows Server',
    version: '2022',
    headingPath: 'Troubleshooting > Event ID 1014 Checks',
    content:
        'Event ID 1014 indicates that no response arrived from configured DNS servers within timeout intervals. Run ipconfig /all and Resolve-DnsName -Server against UDP/TCP port 53.',
    tokenCount: 38,
    retrievedAt: '2026-12-13T10:00:00Z',
  );

  @override
  Future<void> submitFeedback({
    required String messageId,
    required int rating,
    String? comment,
  }) async {}

  @override
  Stream<SseEvent> streamChat({
    required String question,
    String? conversationId,
    String? productFilter,
    String? versionFilter,
    String mode = 'rag',
    CancelToken? cancelToken,
    void Function()? onServerWakingUp,
  }) async* {
    yield const SseEvent(
      event: 'meta',
      data: <String, dynamic>{
        'conversationId': 'conv-1',
        'userMessageId': 'msg-u1',
      },
    );

    const answer = '''## Summary
DNS Client Events **Event ID 1014** occurs when name resolution times out across configured DNS servers [S1].

## Possible causes
- **Observed signal:** Timeout waiting on configured DNS resolver IP(s) [S1].
- **Suspected cause:** Unreachable upstream DNS forwarder, blocked UDP/TCP port 53 firewall traffic, or stale NIC DNS server IP [S1].

## Checks in order
1. Inspect active resolver IP addresses on each network adapter [S1]:
```powershell
ipconfig /all
```
2. Query your configured DNS server directly over TCP and UDP port 53 [S1]:
```powershell
Resolve-DnsName learn.microsoft.com -Server 10.0.0.10 -TcpOnly
```

## Cautions
- Before modifying live DNS forwarders or firewall rules on production hosts, review changes with a qualified engineer [S1].

## Sources
- [S1] DNS Client Resolution Timeouts (Windows Server 2022)''';

    yield const SseEvent(
      event: 'token',
      data: <String, dynamic>{'text': answer},
    );

    final citations = <Map<String, dynamic>>[
      <String, dynamic>{
        'citationLabel': 'S1',
        'chunkId': 'chunk-dns-1014',
        'documentId': 'doc-2',
        'documentTitle': 'DNS Client Resolution Timeouts',
        'sourceUrl':
            'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-client-resolution-timeouts',
        'product': 'Windows Server',
        'version': '2022',
        'headingPath': 'Troubleshooting > Event ID 1014 Checks',
        'retrievedAt': '2026-12-13T10:00:00Z',
        'content':
            'Event ID 1014 logs when no response is received within DNS resolver timeouts; verify UDP/TCP 53 connectivity with Resolve-DnsName -Server.',
        'rank': 1,
        'score': 0.93,
      },
    ];

    yield SseEvent(
      event: 'citations',
      data: <String, dynamic>{
        'messageId': 'msg-a1',
        'citations': citations,
        'citationsVerified': true,
        'invalidCitationsRemoved': const <String>[],
        'versionWarnings': const <Map<String, dynamic>>[],
      },
    );

    yield SseEvent(
      event: 'done',
      data: <String, dynamic>{
        'messageId': 'msg-a1',
        'conversationId': 'conv-1',
        'mode': mode,
        'status': 'answered',
        'model': 'gemini-3.8-flash',
        'latencyMs': 410,
        'citationsVerified': true,
        'content': answer,
        'citations': citations,
        'versionWarnings': const <Map<String, dynamic>>[],
      },
    );
  }

  @override
  Future<List<AdminDocumentItem>> listAdminDocuments({
    String? status,
    String? product,
    int limit = 50,
  }) async => <AdminDocumentItem>[
    AdminDocumentItem(
      id: 'doc-1',
      title: 'DNS Client Resolution Timeouts',
      sourceUrl:
          'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-client-resolution-timeouts',
      product: 'Windows Server',
      version: '2022',
      docType: 'html',
      status: 'ready',
      contentHash: '9f8a1b2c3d4e5f60718293a4b5c6d7e8',
      updatedAt: DateTime(2026, 12, 13, 10),
    ),
    AdminDocumentItem(
      id: 'doc-2',
      title: 'Error 0x80090322 Connecting via WinRM',
      sourceUrl:
          'https://learn.microsoft.com/en-us/troubleshoot/windows-server/system-management-components/error-0x80090322-when-connecting-powershell-to-remote-server-via-winrm',
      product: 'Windows Server',
      version: '2022',
      docType: 'html',
      status: 'ready',
      contentHash: '1a2b3c4d5e6f708192a3b4c5d6e7f809',
      updatedAt: DateTime(2026, 12, 13, 10, 5),
    ),
    AdminDocumentItem(
      id: 'doc-3',
      title: 'Citrix VDA Registration (2402 LTSR)',
      sourceUrl:
          'https://docs.citrix.com/us/en/citrix-virtual-apps-desktops/2402-ltsr/manage-deployment/vda-registration.html',
      product: 'Citrix',
      version: '2402 LTSR',
      docType: 'html',
      status: 'ready',
      contentHash: '3c4d5e6f708192a3b4c5d6e7f8091a2b',
      updatedAt: DateTime(2026, 12, 13, 10, 10),
    ),
    AdminDocumentItem(
      id: 'doc-4',
      title: 'IP Flow Verify Overview (Azure Network Watcher)',
      sourceUrl:
          'https://learn.microsoft.com/en-us/azure/network-watcher/ip-flow-verify-overview',
      product: 'Azure',
      version: 'current',
      docType: 'html',
      status: 'ready',
      contentHash: '4d5e6f708192a3b4c5d6e7f8091a2b3c',
      updatedAt: DateTime(2026, 12, 13, 10, 15),
    ),
  ];

  @override
  Future<IngestionOutcome> uploadAdminDocument({
    required PickedDocFile file,
    required String product,
    required String version,
    String? title,
    String? sourceUrl,
    bool forceReindex = false,
    int? targetTokens,
    int? overlapTokens,
    void Function(int sentBytes, int totalBytes)? onSendProgress,
  }) => throw UnimplementedError();

  @override
  Future<IngestionOutcome> importAdminDocumentUrl({
    required String sourceUrl,
    required String product,
    required String version,
    String? title,
    bool forceReindex = false,
    int? targetTokens,
    int? overlapTokens,
  }) => throw UnimplementedError();

  @override
  Future<AdminDocumentItem> updateAdminDocument({
    required String documentId,
    String? title,
    String? sourceUrl,
    bool clearSourceUrl = false,
    String? product,
    String? version,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteAdminDocument(String documentId) async {}

  @override
  Future<IngestionOutcome?> reindexAdminDocument(String documentId) async =>
      null;

  @override
  Future<DocumentChunksResponse> listAdminDocumentChunks({
    required String documentId,
    int limit = 50,
    int offset = 0,
  }) => throw UnimplementedError();

  @override
  Future<List<IngestionJobItem>> listAdminIngestionJobs({
    String? documentId,
    String? status,
    int limit = 50,
  }) async => <IngestionJobItem>[
    IngestionJobItem(
      id: 'job-1',
      documentId: 'doc-1',
      status: 'completed',
      stage: 'completed',
      processedChunks: 12,
      totalChunks: 12,
      createdAt: DateTime(2026, 12, 13, 10),
    ),
  ];

  @override
  Future<IngestionOutcome> resumeAdminIngestionJob(String jobId) =>
      throw UnimplementedError();

  @override
  Future<CoverageReportData> fetchAdminCoverage() async =>
      const CoverageReportData(
        totals: CoverageTotals(
          documents: 20,
          readyDocuments: 20,
          pendingDocuments: 0,
          failedDocuments: 0,
          chunks: 148,
          totalTokens: 54200,
        ),
        byDocType: <String, int>{'html': 20},
        byProduct: <CoverageBucketItem>[
          CoverageBucketItem(
            product: 'Windows Server',
            version: '2022',
            documentCount: 11,
            readyCount: 11,
            chunkCount: 82,
            tokenCount: 31000,
          ),
          CoverageBucketItem(
            product: 'Azure',
            version: 'current',
            documentCount: 5,
            readyCount: 5,
            chunkCount: 34,
            tokenCount: 12400,
          ),
          CoverageBucketItem(
            product: 'Citrix',
            version: '2402 LTSR',
            documentCount: 3,
            readyCount: 3,
            chunkCount: 24,
            tokenCount: 8100,
          ),
          CoverageBucketItem(
            product: 'Networking',
            version: 'Windows',
            documentCount: 1,
            readyCount: 1,
            chunkCount: 8,
            tokenCount: 2700,
          ),
        ],
        scenarioChecks: <CoverageScenarioItem>[
          CoverageScenarioItem(
            scenario: 'DNS Resolution Failure',
            matchedProducts: <String>['Windows Server', 'Azure'],
            readyDocuments: 6,
            readyChunks: 44,
            covered: true,
          ),
          CoverageScenarioItem(
            scenario: 'Unreachable Service Endpoint',
            matchedProducts: <String>['Windows Server', 'Azure', 'Networking'],
            readyDocuments: 8,
            readyChunks: 58,
            covered: true,
          ),
          CoverageScenarioItem(
            scenario: 'Certificate Warning',
            matchedProducts: <String>['Windows Server'],
            readyDocuments: 2,
            readyChunks: 16,
            covered: true,
          ),
          CoverageScenarioItem(
            scenario: 'VDA Registration Failure',
            matchedProducts: <String>['Citrix', 'Virtualization'],
            readyDocuments: 4,
            readyChunks: 30,
            covered: true,
          ),
        ],
      );

  @override
  Future<List<AdminFeedbackItem>> listAdminFeedback({
    int? rating,
    int limit = 50,
  }) async => const <AdminFeedbackItem>[];

  @override
  Future<List<EvalQuestionItem>> listEvalQuestions({
    String? split,
    String? category,
  }) async => const <EvalQuestionItem>[];

  @override
  Future<EvalQuestionItem> createEvalQuestion({
    required String category,
    required String product,
    required String version,
    required String symptom,
    required String questionText,
    required String expectedChecks,
    String? expectedSource,
    required bool isUnsupported,
    String split = 'test',
  }) => throw UnimplementedError();

  @override
  Future<List<EvalRunItem>> listEvalRuns() async => <EvalRunItem>[
    EvalRunItem(
      id: 'run-preview-hybrid',
      name: 'Sample UI Preview: Hybrid RAG',
      mode: 'hybrid',
      chatModel: 'gemini-3.8-flash',
      embedModel: 'gemini-embedding-2',
      settingsJson: const <String, dynamic>{'split': 'test', 'chunkSize': 450},
      status: 'completed',
      createdAt: DateTime(2026, 12, 13, 12),
      completedAt: DateTime(2026, 12, 13, 12, 2),
      summary: const EvalRunSummary(
        totalQuestions: 30,
        supportableQuestions: 25,
        unsupportedQuestions: 5,
        errorCount: 0,
        hitAtKCount: 23,
        hitRateAtK: 0.92,
        mrr: 0.86,
        meanCitationSupportRate: 0.94,
        refusalTotal: 5,
        refusalCorrectCount: 5,
        correctRefusalRate: 1.0,
        medianLatencyMs: 920,
        p95LatencyMs: 1840,
        humanScores: EvalScoreGroup(
          count: 10,
          scoredResultsCount: 5,
          avgCorrectness: 1.8,
          avgClarity: 1.9,
        ),
        aiJudgeScores: EvalScoreGroup(
          count: 5,
          scoredResultsCount: 5,
          avgCorrectness: 1.7,
          avgClarity: 1.8,
        ),
        failureBreakdown: <String, int>{},
      ),
    ),
    EvalRunItem(
      id: 'run-preview-keyword',
      name: 'Sample UI Preview: Keyword',
      mode: 'keyword',
      chatModel: 'gemini-3.8-flash',
      settingsJson: const <String, dynamic>{'split': 'test'},
      status: 'completed',
      createdAt: DateTime(2026, 12, 13, 11),
      completedAt: DateTime(2026, 12, 13, 11, 2),
      summary: const EvalRunSummary(
        totalQuestions: 30,
        supportableQuestions: 25,
        unsupportedQuestions: 5,
        errorCount: 0,
        hitAtKCount: 16,
        hitRateAtK: 0.64,
        mrr: 0.58,
        meanCitationSupportRate: 0.72,
        refusalTotal: 5,
        refusalCorrectCount: 4,
        correctRefusalRate: 0.8,
        medianLatencyMs: 610,
        p95LatencyMs: 1320,
        humanScores: EvalScoreGroup(
          count: 10,
          scoredResultsCount: 5,
          avgCorrectness: 1.2,
          avgClarity: 1.4,
        ),
        aiJudgeScores: EvalScoreGroup(count: 0, scoredResultsCount: 0),
        failureBreakdown: <String, int>{'irrelevant_retrieval': 3},
      ),
    ),
  ];

  @override
  Future<EvalRunDetails> createAndExecuteEvalRun({
    required String name,
    required String mode,
    String split = 'test',
    Map<String, dynamic>? settingsJson,
  }) => throw UnimplementedError();

  @override
  Future<EvalRunDetails> fetchEvalRunResults(String runId) async =>
      EvalRunDetails(
        run: (await listEvalRuns()).first,
        results: const <EvalResultItem>[],
        summary: (await listEvalRuns()).first.summary!,
      );

  @override
  Future<EvalScoreItem> submitEvalScore({
    required String resultId,
    required int correctness,
    required int clarity,
    String? notes,
  }) => throw UnimplementedError();

  @override
  Future<EvalResultItem> updateEvalResultFailureLabel({
    required String resultId,
    String? failureLabel,
  }) => throw UnimplementedError();

  @override
  Future<String> exportEvalRunCsv(String runId) async => '';

  @override
  Future<String> exportEvalSummaryCsv() async => '';

  @override
  Future<LogAnalyzeResult> uploadLogFile({
    required PickedDocFile file,
    String? productFilter,
    String? versionFilter,
  }) => throw UnimplementedError();

  @override
  Future<LogAnalyzeResult> analyzeLogText({
    required String filename,
    required String content,
    String? productFilter,
    String? versionFilter,
  }) async => const LogAnalyzeResult(
    filename: 'synthetic-winrm-dns.log',
    redactedText:
        '2026-12-13T10:14:02Z INFO Starting WinRM diagnostic on HostName=[REDACTED_HOST]\n'
        '2026-12-13T10:14:04Z WARN Binding check https://[REDACTED_USER]:[REDACTED_PASSWORD]@[REDACTED_HOST]:5986 from [REDACTED_IP]\n'
        '2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events name resolution timed out for [REDACTED_HOST] ([REDACTED_IP])\n'
        '2026-12-13T10:14:06Z ERROR WinRM failed 0x80090322 using Authorization: Bearer [REDACTED_TOKEN]\n'
        '2026-12-13T10:14:07Z INFO Alert contact: [REDACTED_EMAIL]',
    extractedSignals: ExtractedLogSignals(
      timestamps: <String>['2026-12-13T10:14:04Z', '2026-12-13T10:14:05Z'],
      levels: <String>['INFO', 'WARN', 'ERROR'],
      errorCodes: <String>['0x80090322'],
      eventIds: <String>['1014'],
      nearbyLines: <String>[
        'L3: 2026-12-13T10:14:05Z ERROR Event ID 1014 DNS Client Events name resolution timed out for [REDACTED_HOST] ([REDACTED_IP])',
      ],
      totalLines: 5,
    ),
    redactionCount: 8,
    redactionBreakdown: LogRedactionBreakdown(
      passwords: 1,
      keysAndTokens: 1,
      emails: 1,
      ips: 2,
      hostnames: 3,
    ),
    suggestedQuery: 'Event ID 1014 WinRM 0x80090322 DNS timeout',
    rawDeleted: true,
    externalCallMade: false,
  );

  @override
  Future<LogTroubleshootResult> troubleshootApprovedLog({
    required String filename,
    required String approvedRedactedText,
    String? userQuestion,
    String? productFilter,
    String? versionFilter,
  }) async => const LogTroubleshootResult(
    filename: 'synthetic-winrm-dns.log',
    sanitizedLogUsed: 'approved',
    status: 'answered',
    answer:
        '## Summary\nApproved log signals highlight DNS Client Events **Event ID 1014** and WinRM Kerberos SPN error **0x80090322** [S1].\n\n## Sources\n- [S1] DNS Client Resolution Timeouts',
    citations: <CitationItem>[
      CitationItem(
        citationLabel: 'S1',
        chunkId: 'chunk-dns-1014',
        documentId: 'doc-1',
        documentTitle: 'DNS Client Resolution Timeouts',
        sourceUrl:
            'https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-client-resolution-timeouts',
        product: 'Windows Server',
        version: '2022',
        headingPath: 'Checks',
        retrievedAt: '2026-12-13T10:00:00Z',
        content: 'Verify port 53 DNS reachability and HTTP/WSMAN SPNs.',
        rank: 1,
        score: 0.92,
      ),
    ],
    citationsVerified: true,
    extractedSignals: ExtractedLogSignals(
      timestamps: <String>['2026-12-13T10:14:05Z'],
      levels: <String>['ERROR'],
      errorCodes: <String>['0x80090322'],
      eventIds: <String>['1014'],
      nearbyLines: <String>[],
      totalLines: 5,
    ),
    additionalRedactionCount: 0,
    rawDeleted: true,
    externalCallMade: true,
  );
}

Future<void> _loadSdkMaterialFonts() async {
  final dartExe = File(Platform.resolvedExecutable);
  // flutter/bin/cache/dart-sdk/bin/dart.exe -> flutter/bin/cache/artifacts/material_fonts
  final cacheDir = dartExe.parent.parent.parent.parent;
  final fontsDir = Directory(
    '${cacheDir.path}${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts',
  );
  if (!fontsDir.existsSync()) {
    return;
  }

  Future<void> loadFont(String family, List<String> files) async {
    final loader = FontLoader(family);
    var added = false;
    for (final fileName in files) {
      final f = File('${fontsDir.path}${Platform.pathSeparator}$fileName');
      if (f.existsSync()) {
        final bytes = await f.readAsBytes();
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
        added = true;
      }
    }
    if (added) {
      await loader.load();
    }
  }

  await loadFont('Roboto', <String>[
    'roboto-regular.ttf',
    'roboto-medium.ttf',
    'roboto-bold.ttf',
  ]);
  await loadFont('MaterialIcons', <String>['materialicons-regular.otf']);

  final winConsolas = File(r'C:\Windows\Fonts\consola.ttf');
  if (winConsolas.existsSync()) {
    final monoLoader = FontLoader('monospace');
    final bytes = await winConsolas.readAsBytes();
    monoLoader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await monoLoader.load();
  } else {
    await loadFont('monospace', <String>['robotocondensed-regular.ttf']);
  }
}

Future<void> _saveRepaintBoundaryPng(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename,
) async {
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final ui.Image image = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) {
      return;
    }
    final outDir = Directory('../docs/screenshots');
    outDir.createSync(recursive: true);
    final outFile = File('${outDir.path}/$filename');
    await outFile.writeAsBytes(byteData.buffer.asUint8List());
  });
}

void main() {
  final config = AppConfig.fromValues(
    supabaseUrl: 'https://example.supabase.co',
    supabasePublishableKey: 'sb_publishable_test_key',
    apiBaseUrl: 'http://localhost:8080',
  );

  testWidgets(
    'renders primary application screens cleanly and optionally captures documentation screenshots',
    (WidgetTester tester) async {
      if (_kCaptureScreenshots) {
        await tester.runAsync(_loadSdkMaterialFonts);
      }

      await tester.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1. Login screen
      final loginAuth = _UiPreviewAuthRepository(signedIn: false);
      final apiClient = _UiPreviewApiClient();
      addTearDown(loginAuth.dispose);

      var boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: ProviderScope(
            overrides: [
              appConfigProvider.overrideWithValue(config),
              authRepositoryProvider.overrideWithValue(loginAuth),
              apiClientProvider.overrideWithValue(apiClient),
            ],
            child: const InfraAssistApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sign in to InfraAssist'), findsOneWidget);
      if (_kCaptureScreenshots) {
        await _saveRepaintBoundaryPng(tester, boundaryKey, '01-login.png');
      }

      // 2. Signed-in Chat -> Cited Answer & Expanded Source Card
      final adminAuth = _UiPreviewAuthRepository(signedIn: true);
      addTearDown(adminAuth.dispose);
      boundaryKey = GlobalKey();

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: ProviderScope(
            overrides: [
              appConfigProvider.overrideWithValue(config),
              authRepositoryProvider.overrideWithValue(adminAuth),
              apiClientProvider.overrideWithValue(apiClient),
            ],
            child: const InfraAssistApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('DNS Resolution Failure'));
      await tester.pumpAndSettle();
      expect(find.text('Answered'), findsOneWidget);
      if (_kCaptureScreenshots) {
        await _saveRepaintBoundaryPng(
          tester,
          boundaryKey,
          '02-chat-cited-answer.png',
        );
      }

      // 3. Admin Knowledge Base & Scenario Coverage Screen
      await tester.tap(find.text('Sources (Admin)'));
      await tester.pumpAndSettle();
      expect(find.text('Admin Knowledge Sources'), findsOneWidget);
      if (_kCaptureScreenshots) {
        await _saveRepaintBoundaryPng(
          tester,
          boundaryKey,
          '03-admin-knowledge-base.png',
        );
      }

      // 4. Evaluation Dashboard (fl_chart + Human vs AI Score Separation)
      await tester.tap(find.text('Evaluation'));
      await tester.pumpAndSettle();
      expect(find.text('Thesis Evaluation Dashboard'), findsOneWidget);
      expect(find.byType(BarChart), findsNWidgets(2));
      if (_kCaptureScreenshots) {
        await _saveRepaintBoundaryPng(
          tester,
          boundaryKey,
          '04-evaluation-dashboard.png',
        );
      }

      // 5. Log Analysis Two-Stage Redaction & Grounded Troubleshooting Screen
      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kSyntheticLogPresets.first.label));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.text('Redact & Extract Signals (Local Only)'),
      );
      await tester.tap(find.text('Redact & Extract Signals (Local Only)'));
      await tester.pumpAndSettle();
      expect(find.text('0 external AI calls made'), findsOneWidget);
      await tester.ensureVisible(find.text('Approve & Troubleshoot with RAG'));
      await tester.pumpAndSettle();
      if (_kCaptureScreenshots) {
        await _saveRepaintBoundaryPng(
          tester,
          boundaryKey,
          '05-log-redaction-approval.png',
        );
      }
    },
  );
}
