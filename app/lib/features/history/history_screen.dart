import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/chat/chat_controller.dart';
import 'package:infra_assist/features/history/history_controller.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    WidgetRef ref,
    ConversationSummary conv,
  ) async {
    final newTitle = await showDialog<String>(
      context: context,
      builder: (_) => _RenameConversationDialog(initialTitle: conv.title),
    );

    if (!context.mounted || newTitle == null || newTitle == conv.title) {
      return;
    }

    try {
      await ref
          .read(historyControllerProvider.notifier)
          .renameConversation(conversationId: conv.id, title: newTitle);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Conversation renamed')));
      }
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Rename failed: $err')));
      }
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    ConversationSummary conv,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete conversation?'),
          content: Text(
            'Remove "${conv.title}" and all its messages? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (!context.mounted || confirmed != true) {
      return;
    }

    try {
      await ref
          .read(historyControllerProvider.notifier)
          .deleteConversation(conv.id);
      if (!context.mounted) return;
      if (ref.read(chatControllerProvider).conversationId == conv.id) {
        ref.read(chatControllerProvider.notifier).startNewConversation();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Conversation deleted')));
      }
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Delete failed: $err')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(historyControllerProvider);
    final query = _search.text.trim().toLowerCase();
    final matches = state.conversations
        .where(
          (c) => [
            c.title,
            c.productFilter,
            c.versionFilter,
          ].any((field) => field?.toLowerCase().contains(query) ?? false),
        )
        .toList();

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Conversation History',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh history',
                    onPressed:
                        state.isLoading || state.busyConversationId != null
                        ? null
                        : () => ref
                              .read(historyControllerProvider.notifier)
                              .loadConversations(),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (state.conversations.isNotEmpty) ...[
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Search loaded conversations',
                    hintText: 'Title, product or version',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(_search.clear),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (state.failure != null) ...[
                StatusBanner(
                  title: state.failure!.kind == ApiFailureKind.offline
                      ? 'Offline'
                      : state.failure!.kind == ApiFailureKind.serverWakingUp
                      ? 'Server is waking up'
                      : 'Could not load history',
                  message: state.failure!.message,
                  severity: state.failure!.kind == ApiFailureKind.offline
                      ? AppBannerSeverity.offline
                      : state.failure!.kind == ApiFailureKind.serverWakingUp
                      ? AppBannerSeverity.warning
                      : AppBannerSeverity.error,
                  onRetry: () => ref
                      .read(historyControllerProvider.notifier)
                      .loadConversations(),
                ),
                const SizedBox(height: 12),
              ],
              Expanded(
                child: state.isLoading && state.conversations.isEmpty
                    ? const Center(
                        child: CircularProgressIndicator(
                          semanticsLabel: 'Loading conversation history',
                        ),
                      )
                    : state.conversations.isEmpty
                    ? _EmptyHistoryView(
                        onStartChat: () {
                          ref
                              .read(chatControllerProvider.notifier)
                              .startNewConversation();
                          context.go('/chat');
                        },
                      )
                    : RefreshIndicator(
                        onRefresh: () => ref
                            .read(historyControllerProvider.notifier)
                            .loadConversations(),
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: matches.length + 1,
                          itemBuilder: (context, index) {
                            if (index == matches.length) {
                              return Column(
                                children: [
                                  if (matches.isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.all(20),
                                      child: Text(
                                        'No matches in the conversations shown.',
                                      ),
                                    ),
                                  if (state.hasMore)
                                    OutlinedButton(
                                      onPressed:
                                          state.isLoading ||
                                              state.busyConversationId != null
                                          ? null
                                          : () => ref
                                                .read(
                                                  historyControllerProvider
                                                      .notifier,
                                                )
                                                .loadConversations(
                                                  append: true,
                                                ),
                                      child: Text(
                                        state.isLoading
                                            ? 'Loading…'
                                            : 'Load older conversations',
                                      ),
                                    ),
                                ],
                              );
                            }
                            final conv = matches[index];
                            final busy =
                                state.busyConversationId != null ||
                                state.isLoading;
                            return Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: ListTile(
                                enabled: !busy,
                                leading: MediaQuery.sizeOf(context).width < 520
                                    ? null
                                    : const Icon(Icons.forum_outlined),
                                title: Text(
                                  conv.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Wrap(
                                  spacing: 8,
                                  children: [
                                    Text(
                                      'Updated ${_formatDate(conv.updatedAt)}',
                                    ),
                                    if (conv.productFilter != null) ...[
                                      const ExcludeSemantics(child: Text('•')),
                                      Text(conv.productFilter!),
                                    ],
                                    if (conv.versionFilter != null) ...[
                                      const ExcludeSemantics(child: Text('•')),
                                      Text(conv.versionFilter!),
                                    ],
                                  ],
                                ),
                                onTap: () {
                                  context.go(
                                    Uri(
                                      path: '/chat',
                                      queryParameters: {
                                        'conversationId': conv.id,
                                      },
                                    ).toString(),
                                  );
                                },
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Rename ${conv.title}',
                                      onPressed: busy
                                          ? null
                                          : () => _showRenameDialog(
                                              context,
                                              ref,
                                              conv,
                                            ),
                                      icon: const Icon(Icons.edit_outlined),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete ${conv.title}',
                                      onPressed: busy
                                          ? null
                                          : () => _confirmDelete(
                                              context,
                                              ref,
                                              conv,
                                            ),
                                      icon: Icon(
                                        Icons.delete_outline,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.error,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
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

class _EmptyHistoryView extends StatelessWidget {
  const _EmptyHistoryView({required this.onStartChat});

  final VoidCallback onStartChat;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.history_toggle_off_rounded,
            size: 52,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: Text(
              'No saved conversations yet',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Ask a setup or troubleshooting question to start your first session.',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onStartChat,
            icon: const Icon(Icons.chat_bubble_outline_rounded),
            label: const Text('Start a chat'),
          ),
        ],
      ),
    );
  }
}

class _RenameConversationDialog extends StatefulWidget {
  const _RenameConversationDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_RenameConversationDialog> createState() =>
      _RenameConversationDialogState();
}

class _RenameConversationDialogState extends State<_RenameConversationDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final trimmed = _controller.text.trim();
    if (trimmed.isNotEmpty) {
      Navigator.of(context).pop(trimmed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename conversation'),
      content: TextField(
        controller: _controller,
        maxLength: 160,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(labelText: 'Title'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
