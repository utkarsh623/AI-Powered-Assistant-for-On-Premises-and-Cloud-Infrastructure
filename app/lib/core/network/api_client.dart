import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:infra_assist/core/config/app_config.dart';
import 'package:infra_assist/core/models/api_models.dart';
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
}
