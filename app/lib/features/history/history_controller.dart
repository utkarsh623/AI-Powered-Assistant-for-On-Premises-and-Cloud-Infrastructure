import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

class HistoryState {
  const HistoryState({
    this.conversations = const <ConversationSummary>[],
    this.isLoading = false,
    this.failure,
    this.busyConversationId,
  });

  final List<ConversationSummary> conversations;
  final bool isLoading;
  final ApiFailure? failure;
  final String? busyConversationId;

  HistoryState copyWith({
    List<ConversationSummary>? conversations,
    bool? isLoading,
    ApiFailure? failure,
    bool clearFailure = false,
    String? busyConversationId,
    bool clearBusy = false,
  }) {
    return HistoryState(
      conversations: conversations ?? this.conversations,
      isLoading: isLoading ?? this.isLoading,
      failure: clearFailure ? null : (failure ?? this.failure),
      busyConversationId: clearBusy
          ? null
          : (busyConversationId ?? this.busyConversationId),
    );
  }
}

class HistoryController extends Notifier<HistoryState> {
  @override
  HistoryState build() {
    final auth = ref.watch(authControllerProvider);
    if (auth.isAuthenticated) {
      Future<void>.microtask(loadConversations);
      return const HistoryState(isLoading: true);
    }
    return const HistoryState();
  }

  Future<void> loadConversations() async {
    state = state.copyWith(isLoading: true, clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      final list = await apiClient.listConversations();
      state = state.copyWith(
        conversations: list,
        isLoading: false,
        clearFailure: true,
      );
    } on ApiFailure catch (err) {
      state = state.copyWith(isLoading: false, failure: err);
    } catch (_) {
      state = state.copyWith(
        isLoading: false,
        failure: const ApiFailure(
          kind: ApiFailureKind.serverError,
          message: 'Could not load conversation history.',
        ),
      );
    }
  }

  Future<void> renameConversation({
    required String conversationId,
    required String title,
  }) async {
    state = state.copyWith(
      busyConversationId: conversationId,
      clearFailure: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      final updated = await apiClient.renameConversation(
        conversationId: conversationId,
        title: title,
      );
      state = state.copyWith(
        conversations: <ConversationSummary>[
          for (final item in state.conversations)
            if (item.id == conversationId) updated else item,
        ],
        clearBusy: true,
      );
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusy: true, failure: err);
      rethrow;
    }
  }

  Future<void> deleteConversation(String conversationId) async {
    state = state.copyWith(
      busyConversationId: conversationId,
      clearFailure: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      await apiClient.deleteConversation(conversationId);
      state = state.copyWith(
        conversations: state.conversations
            .where((item) => item.id != conversationId)
            .toList(),
        clearBusy: true,
      );
    } on ApiFailure catch (err) {
      state = state.copyWith(clearBusy: true, failure: err);
      rethrow;
    }
  }
}

final historyControllerProvider =
    NotifierProvider<HistoryController, HistoryState>(HistoryController.new);
