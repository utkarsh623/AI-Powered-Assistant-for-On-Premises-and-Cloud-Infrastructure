import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

class HistoryState {
  const HistoryState({
    this.conversations = const <ConversationSummary>[],
    this.isLoading = false,
    this.hasMore = false,
    this.failure,
    this.busyConversationId,
  });

  final List<ConversationSummary> conversations;
  final bool isLoading;
  final bool hasMore;
  final ApiFailure? failure;
  final String? busyConversationId;

  HistoryState copyWith({
    List<ConversationSummary>? conversations,
    bool? isLoading,
    bool? hasMore,
    ApiFailure? failure,
    bool clearFailure = false,
    String? busyConversationId,
    bool clearBusy = false,
  }) {
    return HistoryState(
      conversations: conversations ?? this.conversations,
      isLoading: isLoading ?? this.isLoading,
      hasMore: hasMore ?? this.hasMore,
      failure: clearFailure ? null : (failure ?? this.failure),
      busyConversationId: clearBusy
          ? null
          : (busyConversationId ?? this.busyConversationId),
    );
  }
}

class HistoryController extends Notifier<HistoryState> {
  int _revision = 0;
  @override
  HistoryState build() {
    final user = ref.watch(
      authControllerProvider.select(
        (s) => s.status == AuthStatus.authenticated ? s.userId : null,
      ),
    );
    ref.onDispose(() => _revision++);
    if (user != null) {
      Future<void>.microtask(() {
        if (ref.mounted) return loadConversations();
      });
      return const HistoryState(isLoading: true);
    }
    return const HistoryState();
  }

  Future<void> loadConversations({bool append = false}) async {
    final request = ++_revision;
    final previous = append
        ? state.conversations
        : const <ConversationSummary>[];
    state = state.copyWith(isLoading: true, clearFailure: true);
    final apiClient = ref.read(apiClientProvider);
    try {
      const pageSize = 30;
      final list = await apiClient.listConversations(
        limit: pageSize,
        offset: previous.length,
      );
      if (request != _revision) return;
      final items = {
        for (final conv in [...previous, ...list]) conv.id: conv,
      };
      state = state.copyWith(
        conversations: items.values.toList(),
        hasMore: list.length == pageSize && items.length > previous.length,
        isLoading: false,
        clearFailure: true,
      );
    } on ApiFailure catch (err) {
      if (request != _revision) return;
      state = state.copyWith(isLoading: false, failure: err);
    } catch (_) {
      if (request != _revision) return;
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
    final revision = _revision;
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
      if (revision != _revision) return;
      state = state.copyWith(
        conversations: <ConversationSummary>[
          for (final item in state.conversations)
            if (item.id == conversationId) updated else item,
        ],
        clearBusy: true,
      );
    } on ApiFailure catch (err) {
      if (revision != _revision) return;
      state = state.copyWith(clearBusy: true, failure: err);
      rethrow;
    }
  }

  Future<void> deleteConversation(String conversationId) async {
    final revision = _revision;
    state = state.copyWith(
      busyConversationId: conversationId,
      clearFailure: true,
    );
    final apiClient = ref.read(apiClientProvider);
    try {
      await apiClient.deleteConversation(conversationId);
      if (revision != _revision) return;
      state = state.copyWith(
        conversations: state.conversations
            .where((item) => item.id != conversationId)
            .toList(),
        clearBusy: true,
      );
    } on ApiFailure catch (err) {
      if (revision != _revision) return;
      state = state.copyWith(clearBusy: true, failure: err);
      rethrow;
    }
  }
}

final historyControllerProvider =
    NotifierProvider.autoDispose<HistoryController, HistoryState>(
      HistoryController.new,
    );
