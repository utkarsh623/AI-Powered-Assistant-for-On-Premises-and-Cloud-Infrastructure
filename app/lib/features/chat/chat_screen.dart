import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/widgets/markdown_answer_view.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';
import 'package:infra_assist/features/chat/chat_controller.dart';
import 'package:infra_assist/features/chat/widgets/feedback_bar.dart';
import 'package:infra_assist/features/chat/widgets/source_cards.dart';
import 'package:infra_assist/features/sources/source_detail_screen.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({this.initialConversationId, super.key});

  final String? initialConversationId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final TextEditingController _questionController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _composerFocus = FocusNode();
  String? _loadedConversationParam;
  bool? _filtersExpandedOverride;

  @override
  void initState() {
    super.initState();
    _syncConversationRoute();
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialConversationId != widget.initialConversationId) {
      _syncConversationRoute();
    }
  }

  void _syncConversationRoute() {
    final targetId = widget.initialConversationId;
    if (targetId == null) _loadedConversationParam = null;
    if (targetId != null &&
        targetId.isNotEmpty &&
        targetId != _loadedConversationParam) {
      _loadedConversationParam = targetId;
      Future<void>.microtask(() {
        if (mounted && widget.initialConversationId == targetId) {
          unawaited(
            ref
                .read(chatControllerProvider.notifier)
                .loadConversation(targetId),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _questionController.dispose();
    _scrollController.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  Future<void> _sendFromInput() async {
    final text = _questionController.text.trim();
    final chat = ref.read(chatControllerProvider);
    if (text.isEmpty || chat.isStreaming || chat.isLoadingConversation) {
      return;
    }
    if (text.length < 2 || text.length > 4000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter between 2 and 4,000 characters.')),
      );
      return;
    }
    _questionController.clear();
    await ref.read(chatControllerProvider.notifier).sendQuestion(text);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        unawaited(
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(chatControllerProvider);
    ref.listen(chatControllerProvider.select((s) => s.messages.length), (
      old,
      count,
    ) {
      // Move to the newly asked question once, then leave the reader in control.
      if (count > (old ?? 0) && ref.read(chatControllerProvider).isStreaming) {
        _scrollToBottom();
      }
    });
    final authState = ref.watch(authControllerProvider);
    final quota = authState.profileBundle?.quota;
    final isAdmin = authState.isAdmin;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactHeader =
            constraints.maxWidth < 540 ||
            constraints.maxHeight < 620 ||
            textScale > 1.3;
        final filtersExpanded = _filtersExpandedOverride ?? !compactHeader;

        return Column(
          children: [
            FocusTraversalGroup(
              child: _FilterAndQuotaBar(
                productFilter: chatState.productFilter,
                versionFilter: chatState.versionFilter,
                mode: chatState.mode,
                isAdmin: isAdmin,
                quota: quota,
                isStreaming:
                    chatState.isStreaming || chatState.isLoadingConversation,
                compactHeader: compactHeader,
                expanded: filtersExpanded,
                maxPanelHeight: constraints.maxHeight * 0.42,
                onToggleExpanded: () => setState(() {
                  _filtersExpandedOverride = !filtersExpanded;
                }),
                onProductChanged: (val) => ref
                    .read(chatControllerProvider.notifier)
                    .setProductFilter(val),
                onVersionChanged: (val) => ref
                    .read(chatControllerProvider.notifier)
                    .setVersionFilter(val),
                onModeChanged: (val) =>
                    ref.read(chatControllerProvider.notifier).setMode(val),
                onNewChat: () {
                  _questionController.clear();
                  ref
                      .read(chatControllerProvider.notifier)
                      .startNewConversation();
                  if (widget.initialConversationId != null) context.go('/chat');
                },
              ),
            ),
            if (chatState.isServerWakingUp || chatState.activeFailure != null)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * .3,
                ),
                child: SingleChildScrollView(
                  child: chatState.isServerWakingUp
                      ? const Padding(
                          padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: StatusBanner(
                            title: 'Server is waking up',
                            message:
                                'Connecting to InfraAssist. The first request may take up to a minute.',
                            severity: AppBannerSeverity.warning,
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: _FailureBanner(
                            failure: chatState.activeFailure!,
                            canRetry:
                                chatState.lastQuestion != null &&
                                !chatState.isStreaming,
                            onRetry: () => ref
                                .read(chatControllerProvider.notifier)
                                .retryLastQuestion(),
                            onDismiss: () => ref
                                .read(chatControllerProvider.notifier)
                                .clearBanner(),
                          ),
                        ),
                ),
              ),
            Expanded(
              child: FocusTraversalGroup(
                child: chatState.isLoadingConversation
                    ? const Center(
                        child: CircularProgressIndicator(
                          semanticsLabel: 'Loading conversation messages',
                        ),
                      )
                    : chatState.messages.isEmpty
                    ? _ExampleQuestionsView(
                        grounded: chatState.mode == 'rag',
                        onSelectExample: (example) {
                          final controller = ref.read(
                            chatControllerProvider.notifier,
                          );
                          controller.setProductFilter(example.product);
                          controller.setVersionFilter(example.version);
                          unawaited(controller.sendQuestion(example.question));
                        },
                      )
                    : Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 920),
                          child: ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                            itemCount: chatState.messages.length,
                            itemBuilder: (context, index) {
                              final msg = chatState.messages[index];
                              if (msg.role == 'user') {
                                return _UserMessageBubble(message: msg);
                              }
                              return _AssistantMessageCard(
                                message: msg,
                                onRetry:
                                    index == chatState.messages.length - 1 &&
                                        chatState.lastQuestion != null &&
                                        !chatState.isStreaming
                                    ? () => ref
                                          .read(chatControllerProvider.notifier)
                                          .retryLastQuestion()
                                    : null,
                                onSubmitFeedback: (rating, comment) => ref
                                    .read(chatControllerProvider.notifier)
                                    .submitFeedback(
                                      messageId: msg.id,
                                      rating: rating,
                                      comment: comment,
                                    ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
            ),
            FocusTraversalGroup(
              child: _ComposerBar(
                controller: _questionController,
                focusNode: _composerFocus,
                isStreaming: chatState.isStreaming,
                isLoading: chatState.isLoadingConversation,
                onSend: _sendFromInput,
                onStop: () =>
                    ref.read(chatControllerProvider.notifier).stopStreaming(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FilterAndQuotaBar extends StatefulWidget {
  const _FilterAndQuotaBar({
    required this.productFilter,
    required this.versionFilter,
    required this.mode,
    required this.isAdmin,
    required this.quota,
    required this.isStreaming,
    required this.compactHeader,
    required this.expanded,
    required this.maxPanelHeight,
    required this.onToggleExpanded,
    required this.onProductChanged,
    required this.onVersionChanged,
    required this.onModeChanged,
    required this.onNewChat,
  });

  final String? productFilter;
  final String? versionFilter;
  final String mode;
  final bool isAdmin;
  final QuotaStatus? quota;
  final bool isStreaming;
  final bool compactHeader;
  final bool expanded;
  final double maxPanelHeight;
  final VoidCallback onToggleExpanded;
  final void Function(String? product) onProductChanged;
  final void Function(String? version) onVersionChanged;
  final void Function(String mode) onModeChanged;
  final VoidCallback onNewChat;

  @override
  State<_FilterAndQuotaBar> createState() => _FilterAndQuotaBarState();
}

class _FilterAndQuotaBarState extends State<_FilterAndQuotaBar> {
  final FocusNode _productFocus = FocusNode();
  final FocusNode _versionFocus = FocusNode();

  @override
  void dispose() {
    _productFocus.dispose();
    _versionFocus.dispose();
    super.dispose();
  }

  Widget _buildControlsBody(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: 165,
            maxWidth: 260,
            minHeight: 48,
          ),
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Product',
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                focusNode: _productFocus,
                value: widget.productFilter ?? '',
                isExpanded: true,
                itemHeight: 48,
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem(
                    value: '',
                    child: Text('All products'),
                  ),
                  for (final p in {
                    ...kProductFilterOptions,
                    if (widget.productFilter?.isNotEmpty == true)
                      widget.productFilter!,
                  })
                    DropdownMenuItem(value: p, child: Text(p)),
                ],
                onChanged: widget.isStreaming
                    ? null
                    : (val) => widget.onProductChanged(
                        val == null || val.isEmpty ? null : val,
                      ),
              ),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: 165,
            maxWidth: 240,
            minHeight: 48,
          ),
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Version',
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                focusNode: _versionFocus,
                value: widget.versionFilter ?? '',
                isExpanded: true,
                itemHeight: 48,
                items: <DropdownMenuItem<String>>[
                  const DropdownMenuItem(
                    value: '',
                    child: Text('All versions'),
                  ),
                  for (final v in {
                    ...kVersionFilterOptions,
                    if (widget.versionFilter?.isNotEmpty == true)
                      widget.versionFilter!,
                  })
                    DropdownMenuItem(value: v, child: Text(v)),
                ],
                onChanged: widget.isStreaming
                    ? null
                    : (val) => widget.onVersionChanged(
                        val == null || val.isEmpty ? null : val,
                      ),
              ),
            ),
          ),
        ),
        if (widget.isAdmin)
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const <ButtonSegment<String>>[
              ButtonSegment(value: 'rag', label: Text('Grounded RAG')),
              ButtonSegment(value: 'llm_only', label: Text('LLM-only')),
            ],
            selected: <String>{widget.mode},
            onSelectionChanged: widget.isStreaming
                ? null
                : (selected) {
                    if (selected.isNotEmpty) {
                      widget.onModeChanged(selected.first);
                    }
                  },
          ),
        if (widget.quota != null)
          Semantics(
            label:
                '${widget.quota!.remainingToday} of ${widget.quota!.dailyLimit} daily questions remaining',
            child: ExcludeSemantics(
              child: Chip(
                avatar: const Icon(Icons.bolt_rounded, size: 16),
                label: Text(
                  '${widget.quota!.remainingToday}/${widget.quota!.dailyLimit} left today',
                ),
              ),
            ),
          ),
        if (!widget.compactHeader)
          OutlinedButton.icon(
            onPressed: widget.onNewChat,
            icon: const Icon(Icons.add_comment_outlined, size: 18),
            label: const Text('New chat'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.compactHeader)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: widget.onToggleExpanded,
                    icon: Icon(
                      widget.expanded
                          ? Icons.expand_less_rounded
                          : Icons.tune_rounded,
                    ),
                    label: Text(widget.expanded ? 'Hide filters' : 'Filters'),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.onNewChat,
                    icon: const Icon(Icons.add_comment_outlined, size: 18),
                    label: const Text('New chat'),
                  ),
                ],
              ),
            if (widget.expanded)
              Padding(
                padding: EdgeInsets.only(top: widget.compactHeader ? 8 : 0),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: widget.maxPanelHeight),
                  child: SingleChildScrollView(
                    child: _buildControlsBody(context),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FailureBanner extends StatelessWidget {
  const _FailureBanner({
    required this.failure,
    required this.canRetry,
    required this.onRetry,
    required this.onDismiss,
  });

  final ApiFailure failure;
  final bool canRetry;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final (String title, AppBannerSeverity severity) = switch (failure.kind) {
      ApiFailureKind.offline => (
        'You appear to be offline',
        AppBannerSeverity.offline,
      ),
      ApiFailureKind.serverWakingUp => (
        'Server is waking up',
        AppBannerSeverity.warning,
      ),
      ApiFailureKind.rateLimited => (
        'Too many requests',
        AppBannerSeverity.warning,
      ),
      ApiFailureKind.quotaExceeded => (
        'Daily question limit reached',
        AppBannerSeverity.warning,
      ),
      _ => ('Request error', AppBannerSeverity.error),
    };

    final retryHint = failure.retryAfterSeconds != null
        ? ' (${failure.retryAfterSeconds}s cooldown)'
        : '';

    return StatusBanner(
      title: title,
      message: '${failure.message}$retryHint',
      severity: severity,
      onRetry: canRetry ? onRetry : null,
      onDismiss: onDismiss,
    );
  }
}

class _ExampleQuestionsView extends StatelessWidget {
  const _ExampleQuestionsView({
    required this.onSelectExample,
    required this.grounded,
  });
  final bool grounded;

  final void Function(DemoExampleQuestion example) onSelectExample;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.menu_book_rounded, size: 44, color: scheme.primary),
              const SizedBox(height: 12),
              Semantics(
                header: true,
                child: Text(
                  'Ask an infrastructure question',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                grounded
                    ? 'Describe the symptom and include the product, version or error code for more precise checks.'
                    : 'Comparison mode is on. Answers use the model alone and do not include verified documentation.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Semantics(
                header: true,
                child: Text(
                  'Try a sample question',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 10),
              for (final example in kDemoExampleQuestions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => onSelectExample(example),
                      child: MergeSemantics(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        Text(
                                          example.label,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelLarge
                                              ?.copyWith(
                                                color: scheme.primary,
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                        Text(
                                          '${example.product} ${example.version}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(example.question),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              const ExcludeSemantics(
                                child: Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UserMessageBubble extends StatelessWidget {
  const _UserMessageBubble({required this.message});

  final ChatMessageItem message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14, left: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: SelectableText(
          message.content,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(color: scheme.onPrimaryContainer),
        ),
      ),
    );
  }
}

class _AssistantMessageCard extends StatelessWidget {
  const _AssistantMessageCard({
    required this.message,
    required this.onRetry,
    required this.onSubmitFeedback,
  });

  final ChatMessageItem message;
  final VoidCallback? onRetry;
  final Future<void> Function(int rating, String? comment) onSubmitFeedback;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final statusBadge = _buildStatusBadge(context, scheme);

    return Card(
      margin: const EdgeInsets.only(bottom: 18),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.assistant_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        message.mode == 'llm_only'
                            ? 'InfraAssist (LLM-only baseline)'
                            : 'InfraAssist',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                statusBadge,
                if (!message.citationsVerified)
                  Chip(
                    avatar: Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: scheme.error,
                    ),
                    label: const Text('Citations flagged'),
                  ),
                if (message.latencyMs != null)
                  Text(
                    '${message.latencyMs} ms',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (message.isStreaming && message.content.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: 'Retrieving approved documentation',
                      ),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text('Retrieving approved documentation...'),
                    ),
                  ],
                ),
              )
            else if (message.isStreaming ||
                message.status == 'error' ||
                message.status == 'stopped') ...[
              // Keep unfinished commands and links inert until the final frame.
              Text(
                message.content,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(height: 1.48),
              ),
              if (message.isStreaming) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(
                  semanticsLabel: 'Streaming answer in progress',
                ),
              ],
            ] else
              MarkdownAnswerView(
                markdown: message.content,
                onTapLink: (url) => launchExternalSourceUrl(context, url),
              ),
            if (message.versionWarnings.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final w in message.versionWarnings)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: StatusBanner(
                    title: 'Version notice (${w.product})',
                    message: w.message,
                    severity: AppBannerSeverity.warning,
                    isLiveRegion: false,
                  ),
                ),
            ],
            SourceCardsList(citations: message.citations),
            if (!message.isStreaming) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (message.status != 'error' &&
                      message.status != 'stopped' &&
                      !message.id.startsWith('local-'))
                    FeedbackBar(
                      messageId: message.id,
                      currentRating: message.userFeedbackRating,
                      onSubmitFeedback: onSubmitFeedback,
                    ),
                  if (message.content.isNotEmpty &&
                      message.status != 'error' &&
                      message.status != 'stopped')
                    TextButton.icon(
                      icon: const Icon(Icons.copy_all_outlined, size: 18),
                      label: const Text('Copy answer'),
                      onPressed: () async {
                        try {
                          await Clipboard.setData(
                            ClipboardData(text: message.content),
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Answer copied')),
                            );
                          }
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not copy. Select the answer text to copy it.',
                                ),
                              ),
                            );
                          }
                        }
                      },
                    ),
                  if (onRetry != null)
                    OutlinedButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBadge(BuildContext context, ColorScheme scheme) {
    final (String label, Color bg, Color fg) = switch (message.status) {
      'answered' => (
        'Answered',
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      'needs_more_info' => (
        'Needs more info',
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      'insufficient_evidence' => (
        'Insufficient evidence',
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      'error' => ('Error', scheme.errorContainer, scheme.onErrorContainer),
      'stopped' => (
        'Stopped',
        scheme.surfaceContainerHighest,
        scheme.onSurface,
      ),
      _ => ('Streaming...', scheme.surfaceContainerHighest, scheme.onSurface),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ComposerBar extends StatelessWidget {
  const _ComposerBar({
    required this.controller,
    required this.focusNode,
    required this.isLoading,
    required this.isStreaming,
    required this.onSend,
    required this.onStop,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isLoading;
  final bool isStreaming;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: true,
                  ): () {
                    if (!isStreaming) {
                      onSend();
                    }
                  },
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    meta: true,
                  ): () {
                    if (!isStreaming) {
                      onSend();
                    }
                  },
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        minLines: 1,
                        maxLines: 4,
                        readOnly: isLoading,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) {
                          if (!isStreaming) {
                            onSend();
                          }
                        },
                        decoration: const InputDecoration(
                          labelText: 'Ask a question',
                          hintText:
                              'Symptom, product, version, or error code (Ctrl/Cmd+Enter)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (isStreaming)
                      FilledButton.tonalIcon(
                        onPressed: onStop,
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: const Text('Stop'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: isLoading ? null : onSend,
                        icon: const Icon(Icons.send_rounded),
                        label: const Text('Ask'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
