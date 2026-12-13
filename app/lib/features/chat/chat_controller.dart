import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/network/sse_parser.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

class DemoExampleQuestion {
  const DemoExampleQuestion({
    required this.label,
    required this.product,
    required this.version,
    required this.question,
  });

  final String label;
  final String product;
  final String version;
  final String question;
}

const List<DemoExampleQuestion> kDemoExampleQuestions = <DemoExampleQuestion>[
  DemoExampleQuestion(
    label: 'DNS Resolution Failure',
    product: 'Windows Server',
    version: '2022',
    question:
        'How do I troubleshoot DNS client resolution timeouts on Windows Server 2022?',
  ),
  DemoExampleQuestion(
    label: 'Unreachable Service Endpoint',
    product: 'Windows Server',
    version: '2022',
    question:
        'PowerShell remote connection via WinRM fails with error 0x80090322',
  ),
  DemoExampleQuestion(
    label: 'Certificate Warning (WinRM HTTPS)',
    product: 'Windows Server',
    version: '2022',
    question:
        'How do I configure WinRM for HTTPS on port 5986 with a Server Authentication certificate?',
  ),
  DemoExampleQuestion(
    label: 'Citrix VDA Registration Failure',
    product: 'Citrix',
    version: '2402 LTSR',
    question:
        'Citrix VDA fails to register with Delivery Controller check ListOfDDCs and ListOfSIDs',
  ),
];

const List<String> kProductFilterOptions = <String>[
  'Windows Server',
  'Azure',
  'Citrix',
  'Networking',
  'Virtualization',
];

const List<String> kVersionFilterOptions = <String>[
  '2025',
  '2022',
  '2019',
  'current',
  '2402 LTSR',
  '2203 LTSR',
];

class ChatState {
  const ChatState({
    this.conversationId,
    this.conversationTitle,
    this.messages = const <ChatMessageItem>[],
    this.isStreaming = false,
    this.isLoadingConversation = false,
    this.isServerWakingUp = false,
    this.productFilter,
    this.versionFilter,
    this.mode = 'rag',
    this.lastQuestion,
    this.activeFailure,
  });

  final String? conversationId;
  final String? conversationTitle;
  final List<ChatMessageItem> messages;
  final bool isStreaming;
  final bool isLoadingConversation;
  final bool isServerWakingUp;
  final String? productFilter;
  final String? versionFilter;
  final String mode;
  final String? lastQuestion;
  final ApiFailure? activeFailure;

  ChatState copyWith({
    String? conversationId,
    bool clearConversationId = false,
    String? conversationTitle,
    bool clearConversationTitle = false,
    List<ChatMessageItem>? messages,
    bool? isStreaming,
    bool? isLoadingConversation,
    bool? isServerWakingUp,
    String? productFilter,
    bool clearProductFilter = false,
    String? versionFilter,
    bool clearVersionFilter = false,
    String? mode,
    String? lastQuestion,
    ApiFailure? activeFailure,
    bool clearFailure = false,
  }) {
    return ChatState(
      conversationId: clearConversationId
          ? null
          : (conversationId ?? this.conversationId),
      conversationTitle: clearConversationTitle
          ? null
          : (conversationTitle ?? this.conversationTitle),
      messages: messages ?? this.messages,
      isStreaming: isStreaming ?? this.isStreaming,
      isLoadingConversation:
          isLoadingConversation ?? this.isLoadingConversation,
      isServerWakingUp: isServerWakingUp ?? this.isServerWakingUp,
      productFilter: clearProductFilter
          ? null
          : (productFilter ?? this.productFilter),
      versionFilter: clearVersionFilter
          ? null
          : (versionFilter ?? this.versionFilter),
      mode: mode ?? this.mode,
      lastQuestion: lastQuestion ?? this.lastQuestion,
      activeFailure: clearFailure
          ? null
          : (activeFailure ?? this.activeFailure),
    );
  }
}

class ChatController extends Notifier<ChatState> {
  CancelToken? _cancelToken;
  int _localCounter = 0;

  @override
  ChatState build() {
    ref.onDispose(() {
      _cancelToken?.cancel('Provider disposed');
    });
    return const ChatState();
  }

  void setProductFilter(String? value) {
    state = value == null || value.isEmpty
        ? state.copyWith(clearProductFilter: true)
        : state.copyWith(productFilter: value);
  }

  void setVersionFilter(String? value) {
    state = value == null || value.isEmpty
        ? state.copyWith(clearVersionFilter: true)
        : state.copyWith(versionFilter: value);
  }

  void setMode(String mode) {
    if (mode != 'rag' && mode != 'llm_only') {
      return;
    }
    state = state.copyWith(mode: mode);
  }

  void clearBanner() {
    state = state.copyWith(clearFailure: true, isServerWakingUp: false);
  }

  void startNewConversation() {
    _cancelToken?.cancel('Started new conversation');
    _cancelToken = null;
    state = ChatState(
      productFilter: state.productFilter,
      versionFilter: state.versionFilter,
      mode: state.mode,
    );
  }

  Future<void> loadConversation(String conversationId) async {
    _cancelToken?.cancel('Loaded another conversation');
    _cancelToken = null;
    state = state.copyWith(
      conversationId: conversationId,
      isLoadingConversation: true,
      isStreaming: false,
      clearFailure: true,
      isServerWakingUp: false,
    );

    final apiClient = ref.read(apiClientProvider);
    try {
      final result = await apiClient.fetchConversationMessages(conversationId);
      state = state.copyWith(
        conversationId: result.conversation.id,
        conversationTitle: result.conversation.title,
        productFilter: result.conversation.productFilter,
        versionFilter: result.conversation.versionFilter,
        messages: result.messages,
        isLoadingConversation: false,
        clearFailure: true,
      );
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoadingConversation: false, activeFailure: err);
    } catch (_) {
      state = state.copyWith(
        isLoadingConversation: false,
        activeFailure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Failed to load conversation history.',
        ),
      );
    }
  }

  Future<void> sendQuestion(String rawQuestion) async {
    final question = rawQuestion.trim();
    if (question.isEmpty || state.isStreaming) {
      return;
    }

    _localCounter += 1;
    final userMsgId = 'local-user-$_localCounter';
    final assistantMsgId = 'local-assistant-$_localCounter';

    final userMessage = ChatMessageItem(
      id: userMsgId,
      role: 'user',
      content: question,
      mode: state.mode,
    );
    final placeholderAssistant = ChatMessageItem(
      id: assistantMsgId,
      role: 'assistant',
      content: '',
      mode: state.mode,
      status: 'pending',
      isStreaming: true,
    );

    final cancelToken = CancelToken();
    _cancelToken = cancelToken;

    state = state.copyWith(
      messages: <ChatMessageItem>[
        ...state.messages,
        userMessage,
        placeholderAssistant,
      ],
      isStreaming: true,
      isServerWakingUp: false,
      lastQuestion: question,
      clearFailure: true,
    );

    final apiClient = ref.read(apiClientProvider);
    try {
      final stream = apiClient.streamChat(
        question: question,
        conversationId: state.conversationId,
        productFilter: state.productFilter,
        versionFilter: state.versionFilter,
        mode: state.mode,
        cancelToken: cancelToken,
        onServerWakingUp: () {
          if (state.isStreaming) {
            state = state.copyWith(isServerWakingUp: true);
          }
        },
      );

      await for (final evt in stream) {
        _applySseEvent(evt, assistantMsgId);
      }

      // Ensure streaming indicator clears if connection ended without explicit done frame.
      _updateAssistantMessage(assistantMsgId, (msg) {
        return msg.isStreaming ? msg.copyWith(isStreaming: false) : msg;
      });
      state = state.copyWith(isStreaming: false, isServerWakingUp: false);
      unawaited(ref.read(authControllerProvider.notifier).refreshProfile());
    } on ApiFailure catch (err) {
      if (err.kind == ApiFailureKind.cancelled) {
        _updateAssistantMessage(assistantMsgId, (msg) {
          final text = msg.content.trim().isEmpty
              ? '_Generation stopped by user._'
              : '${msg.content}\n\n_Generation stopped by user._';
          return msg.copyWith(
            isStreaming: false,
            status: 'error',
            content: text,
          );
        });
        state = state.copyWith(isStreaming: false, isServerWakingUp: false);
        return;
      }

      _updateAssistantMessage(assistantMsgId, (msg) {
        return msg.copyWith(
          isStreaming: false,
          status: 'error',
          errorMessage: err.message,
          content: msg.content.isEmpty ? err.message : msg.content,
        );
      });
      state = state.copyWith(
        isStreaming: false,
        isServerWakingUp: false,
        activeFailure: err,
      );
    } catch (_) {
      const fallback = ApiFailure(
        kind: ApiFailureKind.serverError,
        message: 'Unexpected error while streaming answer.',
      );
      _updateAssistantMessage(assistantMsgId, (msg) {
        return msg.copyWith(
          isStreaming: false,
          status: 'error',
          errorMessage: fallback.message,
          content: msg.content.isEmpty ? fallback.message : msg.content,
        );
      });
      state = state.copyWith(
        isStreaming: false,
        isServerWakingUp: false,
        activeFailure: fallback,
      );
    } finally {
      if (identical(_cancelToken, cancelToken)) {
        _cancelToken = null;
      }
    }
  }

  void _applySseEvent(SseEvent evt, String placeholderAssistantId) {
    state = state.copyWith(isServerWakingUp: false);
    final data = evt.data;

    switch (evt.event) {
      case 'meta':
        final convId = data['conversationId'] as String?;
        if (convId != null && convId.isNotEmpty) {
          state = state.copyWith(conversationId: convId);
        }

      case 'token':
        final delta = (data['text'] as String?) ?? '';
        if (delta.isNotEmpty) {
          _updateAssistantMessage(
            placeholderAssistantId,
            (msg) => msg.copyWith(content: '${msg.content}$delta'),
          );
        }

      case 'citations':
        final rawCitations = (data['citations'] as List<dynamic>?) ?? const [];
        final citations = rawCitations
            .whereType<Map<String, dynamic>>()
            .map(CitationItem.fromSseJson)
            .toList();
        final rawWarnings =
            (data['versionWarnings'] as List<dynamic>?) ?? const [];
        final warnings = rawWarnings
            .whereType<Map<String, dynamic>>()
            .map(VersionWarningItem.fromJson)
            .toList();
        final corrected = data['correctedContent'] as String?;
        final invalid =
            ((data['invalidCitationsRemoved'] as List<dynamic>?) ?? const [])
                .map((e) => e.toString())
                .toList();

        _updateAssistantMessage(placeholderAssistantId, (msg) {
          return msg.copyWith(
            id: (data['messageId'] as String?) ?? msg.id,
            content: corrected ?? msg.content,
            citations: citations,
            versionWarnings: warnings,
            citationsVerified: (data['citationsVerified'] as bool?) ?? true,
            invalidCitationsRemoved: invalid,
            evidenceScore: (data['evidenceScore'] as num?)?.toDouble(),
          );
        });

      case 'done':
        final rawCitations = (data['citations'] as List<dynamic>?) ?? const [];
        final citations = rawCitations
            .whereType<Map<String, dynamic>>()
            .map(CitationItem.fromSseJson)
            .toList();
        final rawWarnings =
            (data['versionWarnings'] as List<dynamic>?) ?? const [];
        final warnings = rawWarnings
            .whereType<Map<String, dynamic>>()
            .map(VersionWarningItem.fromJson)
            .toList();
        final finalContent = data['content'] as String?;
        final invalid =
            ((data['invalidCitationsRemoved'] as List<dynamic>?) ?? const [])
                .map((e) => e.toString())
                .toList();

        _updateAssistantMessage(placeholderAssistantId, (msg) {
          return msg.copyWith(
            id: (data['messageId'] as String?) ?? msg.id,
            status: (data['status'] as String?) ?? 'answered',
            model: data['model'] as String?,
            latencyMs: (data['latencyMs'] as num?)?.toInt(),
            citationsVerified:
                (data['citationsVerified'] as bool?) ?? msg.citationsVerified,
            invalidCitationsRemoved: invalid,
            content: (finalContent != null && finalContent.isNotEmpty)
                ? finalContent
                : msg.content,
            citations: citations.isNotEmpty ? citations : msg.citations,
            versionWarnings: warnings.isNotEmpty
                ? warnings
                : msg.versionWarnings,
            isStreaming: false,
          );
        });

      case 'error':
        final errMsg =
            (data['message'] as String?) ?? 'Error generating response.';
        final code = data['code'] as String?;
        final kind = code == 'UPSTREAM_TIMEOUT'
            ? ApiFailureKind.serverWakingUp
            : code == 'LLM_QUOTA_EXCEEDED'
            ? ApiFailureKind.quotaExceeded
            : ApiFailureKind.serverError;
        _updateAssistantMessage(placeholderAssistantId, (msg) {
          return msg.copyWith(
            id: (data['messageId'] as String?) ?? msg.id,
            status: 'error',
            errorMessage: errMsg,
            content: msg.content.isEmpty ? errMsg : '${msg.content}\n\n$errMsg',
            isStreaming: false,
          );
        });
        state = state.copyWith(
          activeFailure: ApiFailure(kind: kind, code: code, message: errMsg),
        );
    }
  }

  void _updateAssistantMessage(
    String targetId,
    ChatMessageItem Function(ChatMessageItem current) updater,
  ) {
    final updated = <ChatMessageItem>[
      for (final msg in state.messages)
        if (msg.id == targetId || (msg.isStreaming && msg.role == 'assistant'))
          updater(msg)
        else
          msg,
    ];
    state = state.copyWith(messages: updated);
  }

  void stopStreaming() {
    _cancelToken?.cancel('Stopped by user');
  }

  Future<void> retryLastQuestion() async {
    final last = state.lastQuestion;
    if (last == null || last.isEmpty || state.isStreaming) {
      return;
    }
    await sendQuestion(last);
  }

  Future<void> submitFeedback({
    required String messageId,
    required int rating,
    String? comment,
  }) async {
    final apiClient = ref.read(apiClientProvider);
    await apiClient.submitFeedback(
      messageId: messageId,
      rating: rating,
      comment: comment,
    );
    state = state.copyWith(
      messages: <ChatMessageItem>[
        for (final msg in state.messages)
          if (msg.id == messageId)
            msg.copyWith(
              userFeedbackRating: rating,
              userFeedbackComment: comment,
            )
          else
            msg,
      ],
    );
  }
}

final chatControllerProvider = NotifierProvider<ChatController, ChatState>(
  ChatController.new,
);
