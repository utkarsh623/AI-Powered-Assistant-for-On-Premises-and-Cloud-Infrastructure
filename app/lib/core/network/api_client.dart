import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/models/evaluation_models.dart';
import 'package:infra_assist/core/models/log_models.dart';
import 'package:infra_assist/core/network/sse_parser.dart';
import 'package:infra_assist/core/network/web_fetch_adapter.dart';

enum ApiFailureKind {
  unauthorized,
  forbidden,
  rateLimited,
  quotaExceeded,
  offline,
  serverWakingUp,
  validation,
  notFound,
  cancelled,
  serverError,
}

class ApiFailure implements Exception {
  const ApiFailure({
    required this.kind,
    required this.message,
    this.code,
    this.statusCode,
    this.retryAfterSeconds,
  });

  final ApiFailureKind kind;
  final String message;
  final String? code;
  final int? statusCode;
  final int? retryAfterSeconds;

  @override
  String toString() => 'ApiFailure($kind, code: $code, message: $message)';
}

class ConversationHistoryResult {
  const ConversationHistoryResult({
    required this.conversation,
    required this.messages,
  });

  final ConversationSummary conversation;
  final List<ChatMessageItem> messages;
}

typedef AccessTokenReader = Future<String?> Function();

/// Contract for all application data and AI API calls (via Express only).
abstract class InfraApiClient {
  Future<UserProfileBundle> fetchMe();

  Future<List<ConversationSummary>> listConversations({
    int limit = 30,
    int offset = 0,
  });

  Future<ConversationSummary> renameConversation({
    required String conversationId,
    required String title,
  });

  Future<void> deleteConversation(String conversationId);

  Future<ConversationHistoryResult> fetchConversationMessages(
    String conversationId,
  );

  Future<void> submitFeedback({
    required String messageId,
    required int rating,
    String? comment,
  });

  Future<ChunkDetail> fetchChunkDetail(String chunkId);

  Future<List<AdminDocumentItem>> listAdminDocuments({
    String? status,
    String? product,
    int limit = 50,
  });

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
  });

  Future<IngestionOutcome> importAdminDocumentUrl({
    required String sourceUrl,
    required String product,
    required String version,
    String? title,
    bool forceReindex = false,
    int? targetTokens,
    int? overlapTokens,
  });

  Future<AdminDocumentItem> updateAdminDocument({
    required String documentId,
    String? title,
    String? sourceUrl,
    bool clearSourceUrl = false,
    String? product,
    String? version,
  });

  Future<void> deleteAdminDocument(String documentId);

  Future<IngestionOutcome?> reindexAdminDocument(String documentId);

  Future<DocumentChunksResponse> listAdminDocumentChunks({
    required String documentId,
    int limit = 50,
    int offset = 0,
  });

  Future<List<IngestionJobItem>> listAdminIngestionJobs({
    String? documentId,
    String? status,
    int limit = 50,
  });

  Future<IngestionOutcome> resumeAdminIngestionJob(String jobId);

  Future<CoverageReportData> fetchAdminCoverage();

  Future<List<AdminFeedbackItem>> listAdminFeedback({
    int? rating,
    int limit = 50,
  });

  Future<List<EvalQuestionItem>> listEvalQuestions({
    String? split,
    String? category,
  });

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
  });

  Future<List<EvalRunItem>> listEvalRuns();

  Future<EvalRunDetails> createAndExecuteEvalRun({
    required String name,
    required String mode,
    String split = 'test',
    Map<String, dynamic>? settingsJson,
  });

  Future<EvalRunDetails> fetchEvalRunResults(String runId);

  Future<EvalScoreItem> submitEvalScore({
    required String resultId,
    required int correctness,
    required int clarity,
    String? notes,
  });

  Future<EvalResultItem> updateEvalResultFailureLabel({
    required String resultId,
    String? failureLabel,
  });

  Future<String> exportEvalRunCsv(String runId);

  Future<String> exportEvalSummaryCsv();

  Future<LogAnalyzeResult> uploadLogFile({
    required PickedDocFile file,
    String? productFilter,
    String? versionFilter,
  });

  Future<LogAnalyzeResult> analyzeLogText({
    required String filename,
    required String content,
    String? productFilter,
    String? versionFilter,
  });

  Future<LogTroubleshootResult> troubleshootApprovedLog({
    required String filename,
    required String approvedRedactedText,
    String? userQuestion,
    String? productFilter,
    String? versionFilter,
  });

  Stream<SseEvent> streamChat({
    required String question,
    String? conversationId,
    String? productFilter,
    String? versionFilter,
    String mode = 'rag',
    CancelToken? cancelToken,
    void Function()? onServerWakingUp,
  });
}

class DioInfraApiClient implements InfraApiClient {
  DioInfraApiClient({
    required AppConfig config,
    required AccessTokenReader readAccessToken,
    Dio? dio,
  }) : _readAccessToken = readAccessToken,
       _dio =
           dio ??
           _buildDefaultDio(
             baseUrl: _normalizeApiBase(config.apiBaseUrl),
             readAccessToken: readAccessToken,
           );

  final Dio _dio;
  final AccessTokenReader _readAccessToken;

  static String _normalizeApiBase(String rawBase) {
    final trimmed = rawBase.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/api/v1')) {
      return trimmed;
    }
    return '$trimmed/api/v1';
  }

  static Dio _buildDefaultDio({
    required String baseUrl,
    required AccessTokenReader readAccessToken,
  }) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(seconds: 60),
        headers: const <String, String>{'Accept': 'application/json'},
      ),
    );
    configurePlatformDioAdapter(dio);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final token = await readAccessToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          handler.next(options);
        },
      ),
    );
    return dio;
  }

  Future<Map<String, dynamic>> _requireJsonMap(
    Response<dynamic> response,
  ) async {
    final data = response.data;
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return data.map((k, v) => MapEntry(k.toString(), v));
    }
    if (data is String && data.isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    }
    throw const ApiFailure(
      kind: ApiFailureKind.serverError,
      message: 'Unexpected server response format.',
    );
  }

  ApiFailure _mapDioException(DioException err) {
    if (err.type == DioExceptionType.cancel) {
      return const ApiFailure(
        kind: ApiFailureKind.cancelled,
        message: 'Generation stopped.',
      );
    }

    if (err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.sendTimeout) {
      return const ApiFailure(
        kind: ApiFailureKind.serverWakingUp,
        code: 'SERVER_WAKING_UP',
        message:
            'Server is waking up (cold start on free hosting can take 20-40 seconds). Please wait briefly and try again.',
      );
    }

    if (err.type == DioExceptionType.receiveTimeout) {
      return const ApiFailure(
        kind: ApiFailureKind.serverWakingUp,
        code: 'UPSTREAM_TIMEOUT',
        message:
            'The server took too long to respond. It may be waking up or busy; please retry.',
      );
    }

    final response = err.response;
    if (response == null) {
      return const ApiFailure(
        kind: ApiFailureKind.offline,
        code: 'OFFLINE',
        message:
            'Cannot reach the InfraAssist server. Check your internet connection or API URL.',
      );
    }

    return _mapStatusAndPayload(
      statusCode: response.statusCode ?? 500,
      headers: response.headers,
      rawBody: response.data,
    );
  }

  ApiFailure _mapStatusAndPayload({
    required int statusCode,
    required Headers headers,
    required Object? rawBody,
  }) {
    String? errorCode;
    var serverMessage = 'Request failed with status $statusCode.';

    Map<String, dynamic>? bodyMap;
    if (rawBody is Map<String, dynamic>) {
      bodyMap = rawBody;
    } else if (rawBody is Map) {
      bodyMap = rawBody.map((k, v) => MapEntry(k.toString(), v));
    } else if (rawBody is String && rawBody.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(rawBody);
        if (decoded is Map<String, dynamic>) {
          bodyMap = decoded;
        }
      } catch (_) {
        // Non-JSON text body fallback
      }
    }

    final errObj = bodyMap?['error'];
    if (errObj is Map) {
      errorCode = errObj['code']?.toString();
      final msg = errObj['message']?.toString();
      if (msg != null && msg.isNotEmpty) {
        serverMessage = msg;
      }
    }

    final retryHeader = headers.value('retry-after');
    final retrySeconds = retryHeader != null ? int.tryParse(retryHeader) : null;

    if (statusCode == 401 || errorCode == 'UNAUTHORIZED') {
      return ApiFailure(
        kind: ApiFailureKind.unauthorized,
        code: errorCode ?? 'UNAUTHORIZED',
        statusCode: statusCode,
        message: 'Your session expired. Please sign in again.',
      );
    }
    if (statusCode == 403 || errorCode == 'FORBIDDEN') {
      return ApiFailure(
        kind: ApiFailureKind.forbidden,
        code: errorCode ?? 'FORBIDDEN',
        statusCode: statusCode,
        message: serverMessage,
      );
    }
    if (statusCode == 429) {
      if (errorCode == 'QUOTA_EXCEEDED') {
        return ApiFailure(
          kind: ApiFailureKind.quotaExceeded,
          code: 'QUOTA_EXCEEDED',
          statusCode: statusCode,
          retryAfterSeconds: retrySeconds,
          message: serverMessage,
        );
      }
      return ApiFailure(
        kind: ApiFailureKind.rateLimited,
        code: errorCode ?? 'RATE_LIMITED',
        statusCode: statusCode,
        retryAfterSeconds: retrySeconds,
        message: serverMessage,
      );
    }
    if (statusCode == 400 || errorCode == 'VALIDATION_ERROR') {
      return ApiFailure(
        kind: ApiFailureKind.validation,
        code: errorCode ?? 'VALIDATION_ERROR',
        statusCode: statusCode,
        message: serverMessage,
      );
    }
    if (statusCode == 404 || errorCode == 'NOT_FOUND') {
      return ApiFailure(
        kind: ApiFailureKind.notFound,
        code: errorCode ?? 'NOT_FOUND',
        statusCode: statusCode,
        message: serverMessage,
      );
    }
    if (statusCode == 502 || statusCode == 503 || statusCode == 504) {
      return ApiFailure(
        kind: ApiFailureKind.serverWakingUp,
        code: errorCode ?? 'SERVER_WAKING_UP',
        statusCode: statusCode,
        message:
            'Server is waking up or temporarily unavailable (HTTP $statusCode). Please retry in a few seconds.',
      );
    }

    return ApiFailure(
      kind: ApiFailureKind.serverError,
      code: errorCode ?? 'SERVER_ERROR',
      statusCode: statusCode,
      message: serverMessage,
    );
  }

  @override
  Future<UserProfileBundle> fetchMe() async {
    try {
      final res = await _dio.get<dynamic>('/me');
      final map = await _requireJsonMap(res);
      return UserProfileBundle.fromJson(map);
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<List<ConversationSummary>> listConversations({
    int limit = 30,
    int offset = 0,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        '/conversations',
        queryParameters: <String, dynamic>{'limit': limit, 'offset': offset},
      );
      final map = await _requireJsonMap(res);
      final rawList = (map['conversations'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(ConversationSummary.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<ConversationSummary> renameConversation({
    required String conversationId,
    required String title,
  }) async {
    try {
      final res = await _dio.patch<dynamic>(
        '/conversations/$conversationId',
        data: <String, dynamic>{'title': title},
      );
      final map = await _requireJsonMap(res);
      final conv = map['conversation'];
      if (conv is Map<String, dynamic>) {
        return ConversationSummary.fromJson(conv);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Conversation response missing payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    try {
      await _dio.delete<dynamic>('/conversations/$conversationId');
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<ConversationHistoryResult> fetchConversationMessages(
    String conversationId,
  ) async {
    try {
      final res = await _dio.get<dynamic>(
        '/conversations/$conversationId/messages',
      );
      final map = await _requireJsonMap(res);
      final convMap = map['conversation'] as Map<String, dynamic>?;
      if (convMap == null) {
        throw const ApiFailure(
          kind: ApiFailureKind.notFound,
          message: 'Conversation not found.',
        );
      }
      final rawMsgs = (map['messages'] as List<dynamic>?) ?? const [];
      final messages = rawMsgs
          .whereType<Map<String, dynamic>>()
          .map(ChatMessageItem.fromHistoryJson)
          .toList();
      return ConversationHistoryResult(
        conversation: ConversationSummary.fromJson(convMap),
        messages: messages,
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<void> submitFeedback({
    required String messageId,
    required int rating,
    String? comment,
  }) async {
    try {
      await _dio.post<dynamic>(
        '/messages/$messageId/feedback',
        data: <String, dynamic>{
          'rating': rating,
          if (comment != null && comment.trim().isNotEmpty)
            'comment': comment.trim(),
        },
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<ChunkDetail> fetchChunkDetail(String chunkId) async {
    try {
      final res = await _dio.get<dynamic>('/chunks/$chunkId');
      final map = await _requireJsonMap(res);
      final rawChunk = map['chunk'] as Map<String, dynamic>?;
      if (rawChunk == null) {
        throw const ApiFailure(
          kind: ApiFailureKind.notFound,
          message: 'Source passage not found.',
        );
      }
      return ChunkDetail.fromJson(rawChunk);
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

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
    final body = <String, dynamic>{
      'question': question,
      'mode': mode,
      if (conversationId != null && conversationId.isNotEmpty)
        'conversationId': conversationId,
      if (productFilter != null && productFilter.isNotEmpty)
        'productFilter': productFilter,
      if (versionFilter != null && versionFilter.isNotEmpty)
        'versionFilter': versionFilter,
    };

    final token = await _readAccessToken();
    Timer? wakeUpTimer;
    if (onServerWakingUp != null) {
      wakeUpTimer = Timer(const Duration(seconds: 3), onServerWakingUp);
    }

    Response<ResponseBody> response;
    try {
      response = await _dio.post<ResponseBody>(
        '/chat',
        data: body,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (status) => status != null && status < 600,
          headers: <String, dynamic>{
            'Accept': 'text/event-stream',
            'Content-Type': 'application/json',
            if (token != null && token.isNotEmpty)
              'Authorization': 'Bearer $token',
          },
        ),
      );
    } on DioException catch (e) {
      wakeUpTimer?.cancel();
      throw _mapDioException(e);
    }

    wakeUpTimer?.cancel();
    final statusCode = response.statusCode ?? 500;
    final responseBody = response.data;

    if (statusCode >= 400) {
      var errorText = '';
      if (responseBody != null) {
        errorText = await utf8.decodeStream(responseBody.stream);
      }
      throw _mapStatusAndPayload(
        statusCode: statusCode,
        headers: response.headers,
        rawBody: errorText,
      );
    }

    if (responseBody == null) {
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Empty stream returned by server.',
      );
    }

    try {
      await for (final evt in SseStreamParser.transform(responseBody.stream)) {
        yield evt;
      }
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<List<AdminDocumentItem>> listAdminDocuments({
    String? status,
    String? product,
    int limit = 50,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        '/admin/documents',
        queryParameters: <String, dynamic>{
          'limit': limit,
          if (status != null && status.isNotEmpty) 'status': status,
          if (product != null && product.isNotEmpty) 'product': product,
        },
      );
      final map = await _requireJsonMap(res);
      final rawList = (map['documents'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(AdminDocumentItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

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
  }) async {
    try {
      final fields = <String, dynamic>{
        'file': MultipartFile.fromBytes(file.bytes, filename: file.name),
        'product': product.trim(),
        'version': version.trim().isEmpty ? 'unversioned' : version.trim(),
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (sourceUrl != null && sourceUrl.trim().isNotEmpty)
          'sourceUrl': sourceUrl.trim(),
        if (forceReindex) 'forceReindex': 'true',
        if (targetTokens != null) 'targetTokens': targetTokens.toString(),
        if (overlapTokens != null) 'overlapTokens': overlapTokens.toString(),
      };
      final formData = FormData.fromMap(fields);
      final res = await _dio.post<dynamic>(
        '/admin/documents/upload',
        data: formData,
        onSendProgress: onSendProgress,
        options: Options(
          sendTimeout: const Duration(minutes: 2),
          receiveTimeout: const Duration(minutes: 5),
        ),
      );
      final map = await _requireJsonMap(res);
      final raw = map['ingestion'];
      if (raw is Map<String, dynamic>) {
        return IngestionOutcome.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Upload response missing ingestion summary.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<IngestionOutcome> importAdminDocumentUrl({
    required String sourceUrl,
    required String product,
    required String version,
    String? title,
    bool forceReindex = false,
    int? targetTokens,
    int? overlapTokens,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        '/admin/documents/import-url',
        data: <String, dynamic>{
          'sourceUrl': sourceUrl.trim(),
          'product': product.trim(),
          'version': version.trim().isEmpty ? 'unversioned' : version.trim(),
          if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
          'forceReindex': forceReindex,
          'targetTokens': ?targetTokens,
          'overlapTokens': ?overlapTokens,
        },
        options: Options(receiveTimeout: const Duration(minutes: 5)),
      );
      final map = await _requireJsonMap(res);
      final raw = map['ingestion'];
      if (raw is Map<String, dynamic>) {
        return IngestionOutcome.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'URL import response missing ingestion summary.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<AdminDocumentItem> updateAdminDocument({
    required String documentId,
    String? title,
    String? sourceUrl,
    bool clearSourceUrl = false,
    String? product,
    String? version,
  }) async {
    try {
      final payload = <String, dynamic>{
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (clearSourceUrl)
          'sourceUrl': null
        else if (sourceUrl != null && sourceUrl.trim().isNotEmpty)
          'sourceUrl': sourceUrl.trim(),
        if (product != null && product.trim().isNotEmpty)
          'product': product.trim(),
        if (version != null && version.trim().isNotEmpty)
          'version': version.trim(),
      };
      final res = await _dio.patch<dynamic>(
        '/admin/documents/$documentId',
        data: payload,
      );
      final map = await _requireJsonMap(res);
      final raw = map['document'];
      if (raw is Map<String, dynamic>) {
        return AdminDocumentItem.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Document update response missing document payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<void> deleteAdminDocument(String documentId) async {
    try {
      await _dio.delete<dynamic>('/admin/documents/$documentId');
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<IngestionOutcome?> reindexAdminDocument(String documentId) async {
    try {
      final res = await _dio.post<dynamic>(
        '/admin/documents/$documentId/reindex',
        options: Options(receiveTimeout: const Duration(minutes: 5)),
      );
      final map = await _requireJsonMap(res);
      final raw = map['ingestion'];
      if (raw is Map<String, dynamic>) {
        return IngestionOutcome.fromJson(raw);
      }
      return null;
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<DocumentChunksResponse> listAdminDocumentChunks({
    required String documentId,
    int limit = 50,
    int offset = 0,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        '/admin/documents/$documentId/chunks',
        queryParameters: <String, dynamic>{'limit': limit, 'offset': offset},
      );
      final map = await _requireJsonMap(res);
      return DocumentChunksResponse.fromJson(map);
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<List<IngestionJobItem>> listAdminIngestionJobs({
    String? documentId,
    String? status,
    int limit = 50,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        '/admin/ingestion-jobs',
        queryParameters: <String, dynamic>{
          'limit': limit,
          if (documentId != null && documentId.isNotEmpty)
            'documentId': documentId,
          if (status != null && status.isNotEmpty) 'status': status,
        },
      );
      final map = await _requireJsonMap(res);
      final rawList = (map['jobs'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(IngestionJobItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<IngestionOutcome> resumeAdminIngestionJob(String jobId) async {
    try {
      final res = await _dio.post<dynamic>(
        '/admin/ingestion-jobs/$jobId/resume',
        options: Options(receiveTimeout: const Duration(minutes: 5)),
      );
      final map = await _requireJsonMap(res);
      final raw = map['ingestion'];
      if (raw is Map<String, dynamic>) {
        return IngestionOutcome.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Resume job response missing ingestion summary.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<CoverageReportData> fetchAdminCoverage() async {
    try {
      final res = await _dio.get<dynamic>('/admin/coverage');
      final map = await _requireJsonMap(res);
      final raw = map['coverage'];
      if (raw is Map<String, dynamic>) {
        return CoverageReportData.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Coverage response missing payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<List<AdminFeedbackItem>> listAdminFeedback({
    int? rating,
    int limit = 50,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        '/admin/feedback',
        queryParameters: <String, dynamic>{'limit': limit, 'rating': ?rating},
      );
      final map = await _requireJsonMap(res);
      final rawList = (map['feedback'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(AdminFeedbackItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<List<EvalQuestionItem>> listEvalQuestions({
    String? split,
    String? category,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        '/admin/evaluation/questions',
        queryParameters: <String, dynamic>{
          'split': ?split,
          'category': ?category,
        },
      );
      final map = await _requireJsonMap(res);
      final rawList = (map['questions'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(EvalQuestionItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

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
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        '/admin/evaluation/questions',
        data: <String, dynamic>{
          'category': category,
          'product': product.trim(),
          'version': version.trim().isEmpty ? 'unversioned' : version.trim(),
          'symptom': symptom.trim(),
          'questionText': questionText.trim(),
          'expectedChecks': expectedChecks.trim(),
          if (expectedSource != null && expectedSource.trim().isNotEmpty)
            'expectedSource': expectedSource.trim(),
          'isUnsupported': isUnsupported,
          'split': split,
        },
      );
      final map = await _requireJsonMap(res);
      final raw = map['question'];
      if (raw is Map<String, dynamic>) {
        return EvalQuestionItem.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Question creation response missing payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<List<EvalRunItem>> listEvalRuns() async {
    try {
      final res = await _dio.get<dynamic>('/admin/evaluation/runs');
      final map = await _requireJsonMap(res);
      final rawList = (map['runs'] as List<dynamic>?) ?? const [];
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(EvalRunItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<EvalRunDetails> createAndExecuteEvalRun({
    required String name,
    required String mode,
    String split = 'test',
    Map<String, dynamic>? settingsJson,
  }) async {
    try {
      final mergedSettings = <String, dynamic>{
        'split': split,
        ...?settingsJson,
      };
      final createRes = await _dio.post<dynamic>(
        '/admin/evaluation/runs',
        data: <String, dynamic>{
          'name': name.trim(),
          'mode': mode,
          'settingsJson': mergedSettings,
        },
      );
      final createMap = await _requireJsonMap(createRes);
      final rawCreatedRun = createMap['run'];
      if (rawCreatedRun is! Map<String, dynamic>) {
        throw const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Evaluation run creation missing run payload.',
        );
      }
      final createdRun = EvalRunItem.fromJson(rawCreatedRun);
      final execRes = await _dio.post<dynamic>(
        '/admin/evaluation/runs/${createdRun.id}/execute',
        options: Options(receiveTimeout: const Duration(minutes: 10)),
      );
      final execMap = await _requireJsonMap(execRes);
      return _parseEvalRunDetails(execMap);
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<EvalRunDetails> fetchEvalRunResults(String runId) async {
    try {
      final res = await _dio.get<dynamic>(
        '/admin/evaluation/runs/$runId/results',
      );
      final map = await _requireJsonMap(res);
      return _parseEvalRunDetails(map);
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  EvalRunDetails _parseEvalRunDetails(Map<String, dynamic> map) {
    final rawRun = map['run'];
    final rawSummary = map['summary'];
    if (rawRun is! Map<String, dynamic>) {
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Evaluation run response missing run payload.',
      );
    }
    final rawResults = (map['results'] as List<dynamic>?) ?? const [];
    final results = rawResults
        .whereType<Map<String, dynamic>>()
        .map(EvalResultItem.fromJson)
        .toList();
    final summary = rawSummary is Map<String, dynamic>
        ? EvalRunSummary.fromJson(rawSummary)
        : rawRun['summary'] is Map<String, dynamic>
        ? EvalRunSummary.fromJson(rawRun['summary'] as Map<String, dynamic>)
        : const EvalRunSummary(
            totalQuestions: 0,
            supportableQuestions: 0,
            unsupportedQuestions: 0,
            errorCount: 0,
            hitAtKCount: 0,
            refusalTotal: 0,
            refusalCorrectCount: 0,
            humanScores: EvalScoreGroup(count: 0, scoredResultsCount: 0),
            aiJudgeScores: EvalScoreGroup(count: 0, scoredResultsCount: 0),
            failureBreakdown: <String, int>{},
          );
    return EvalRunDetails(
      run: EvalRunItem.fromJson(rawRun).copyWith(summary: summary),
      results: results,
      summary: summary,
    );
  }

  @override
  Future<EvalScoreItem> submitEvalScore({
    required String resultId,
    required int correctness,
    required int clarity,
    String? notes,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        '/admin/evaluation/results/$resultId/scores',
        data: <String, dynamic>{
          'correctness': correctness,
          'clarity': clarity,
          if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        },
      );
      final map = await _requireJsonMap(res);
      final raw = map['score'];
      if (raw is Map<String, dynamic>) {
        return EvalScoreItem.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Score submission response missing score payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<EvalResultItem> updateEvalResultFailureLabel({
    required String resultId,
    String? failureLabel,
  }) async {
    try {
      final res = await _dio.patch<dynamic>(
        '/admin/evaluation/results/$resultId',
        data: <String, dynamic>{'failureLabel': failureLabel},
      );
      final map = await _requireJsonMap(res);
      final raw = map['result'];
      if (raw is Map<String, dynamic>) {
        final normalized = Map<String, dynamic>.from(raw);
        return EvalResultItem.fromJson(normalized);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Failure label update response missing payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<String> exportEvalRunCsv(String runId) async {
    try {
      final res = await _dio.get<String>(
        '/admin/evaluation/runs/$runId/export',
        options: Options(responseType: ResponseType.plain),
      );
      return res.data ?? '';
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<String> exportEvalSummaryCsv() async {
    try {
      final res = await _dio.get<String>(
        '/admin/evaluation/runs/export-summary',
        options: Options(responseType: ResponseType.plain),
      );
      return res.data ?? '';
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<LogAnalyzeResult> uploadLogFile({
    required PickedDocFile file,
    String? productFilter,
    String? versionFilter,
  }) async {
    try {
      final formData = FormData.fromMap(<String, dynamic>{
        'file': MultipartFile.fromBytes(file.bytes, filename: file.name),
        if (productFilter != null && productFilter.trim().isNotEmpty)
          'productFilter': productFilter.trim(),
        if (versionFilter != null && versionFilter.trim().isNotEmpty)
          'versionFilter': versionFilter.trim(),
      });
      final res = await _dio.post<dynamic>('/logs/upload', data: formData);
      final map = await _requireJsonMap(res);
      final raw = map['analysis'];
      if (raw is Map<String, dynamic>) {
        return LogAnalyzeResult.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Log upload response missing redacted analysis payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<LogAnalyzeResult> analyzeLogText({
    required String filename,
    required String content,
    String? productFilter,
    String? versionFilter,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        '/logs/analyze',
        data: <String, dynamic>{
          'filename': filename.trim(),
          'content': content,
          if (productFilter != null && productFilter.trim().isNotEmpty)
            'productFilter': productFilter.trim(),
          if (versionFilter != null && versionFilter.trim().isNotEmpty)
            'versionFilter': versionFilter.trim(),
        },
      );
      final map = await _requireJsonMap(res);
      final raw = map['analysis'];
      if (raw is Map<String, dynamic>) {
        return LogAnalyzeResult.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Log analysis response missing redacted payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }

  @override
  Future<LogTroubleshootResult> troubleshootApprovedLog({
    required String filename,
    required String approvedRedactedText,
    String? userQuestion,
    String? productFilter,
    String? versionFilter,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        '/logs/troubleshoot',
        data: <String, dynamic>{
          'filename': filename.trim(),
          'approvedRedactedText': approvedRedactedText,
          if (userQuestion != null && userQuestion.trim().isNotEmpty)
            'userQuestion': userQuestion.trim(),
          if (productFilter != null && productFilter.trim().isNotEmpty)
            'productFilter': productFilter.trim(),
          if (versionFilter != null && versionFilter.trim().isNotEmpty)
            'versionFilter': versionFilter.trim(),
        },
        options: Options(receiveTimeout: const Duration(minutes: 2)),
      );
      final map = await _requireJsonMap(res);
      final raw = map['troubleshooting'];
      if (raw is Map<String, dynamic>) {
        return LogTroubleshootResult.fromJson(raw);
      }
      throw const ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Log troubleshooting response missing payload.',
      );
    } on DioException catch (e) {
      throw _mapDioException(e);
    }
  }
}
