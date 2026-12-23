import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/auth/auth_repository.dart';

Future<void> launchExternalSourceUrl(
  BuildContext context,
  String rawUrl,
) async {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'https' && uri.scheme != 'http')) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invalid or unsupported link scheme.')),
    );
    return;
  }
  var launched = false;
  try {
    launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // The device may have no handler for external URLs.
  }
  if (!launched && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Could not open link: $rawUrl')));
  }
}

final chunkDetailProvider = FutureProvider.autoDispose
    .family<ChunkDetail, String>((ref, chunkId) {
      ref.watch(authControllerProvider.select((s) => s.userId));
      final apiClient = ref.watch(apiClientProvider);
      return apiClient.fetchChunkDetail(chunkId);
    });

class SourceDetailScreen extends ConsumerWidget {
  const SourceDetailScreen({
    required this.chunkId,
    this.initialCitation,
    super.key,
  });

  final String chunkId;
  final CitationItem? initialCitation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncDetail = ref.watch(chunkDetailProvider(chunkId));
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          initialCitation != null
              ? 'Source [${initialCitation!.citationLabel}]'
              : 'Source Passage',
        ),
      ),
      body: asyncDetail.when(
        loading: () {
          if (initialCitation != null && initialCitation!.content != null) {
            return _SourceDetailBody(
              title: initialCitation!.documentTitle ?? 'Official Document',
              product: initialCitation!.product ?? 'Infrastructure',
              version: initialCitation!.version ?? 'unversioned',
              retrievedAt: initialCitation!.retrievedAt,
              headingPath: initialCitation!.headingPath ?? '',
              content: initialCitation!.content!,
              sourceUrl: initialCitation!.sourceUrl,
              citationLabel: initialCitation!.citationLabel,
            );
          }
          return const Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Loading source passage',
            ),
          );
        },
        error: (err, _) {
          final msg = err is ApiFailure
              ? err.message
              : 'Unable to load source passage.';
          return Padding(
            padding: const EdgeInsets.all(24),
            child: StatusBanner(
              title: 'Could not load passage',
              message: msg,
              severity: err is ApiFailure && err.kind == ApiFailureKind.offline
                  ? AppBannerSeverity.offline
                  : AppBannerSeverity.error,
              onRetry: () => ref.invalidate(chunkDetailProvider(chunkId)),
            ),
          );
        },
        data: (detail) {
          return _SourceDetailBody(
            title: detail.documentTitle,
            product: detail.product,
            version: detail.version,
            retrievedAt: detail.retrievedAt,
            headingPath: detail.headingPath,
            content: detail.content,
            sourceUrl: detail.sourceUrl,
            citationLabel: initialCitation?.citationLabel,
            scheme: scheme,
          );
        },
      ),
    );
  }
}

class _SourceDetailBody extends StatelessWidget {
  const _SourceDetailBody({
    required this.title,
    required this.product,
    required this.version,
    required this.headingPath,
    required this.content,
    this.retrievedAt,
    this.sourceUrl,
    this.citationLabel,
    this.scheme,
  });

  final String title;
  final String product;
  final String version;
  final String? retrievedAt;
  final String headingPath;
  final String content;
  final String? sourceUrl;
  final String? citationLabel;
  final ColorScheme? scheme;

  String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) {
      return 'Unknown date';
    }
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) {
      return iso;
    }
    return '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = scheme ?? Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (citationLabel != null)
                          Chip(
                            label: Text('[$citationLabel]'),
                            labelStyle: TextStyle(
                              color: colors.onPrimaryContainer,
                              fontWeight: FontWeight.w700,
                            ),
                            backgroundColor: colors.primaryContainer,
                          ),
                        Chip(label: Text(product)),
                        Chip(label: Text('Version: $version')),
                        Chip(
                          label: Text('Indexed: ${_formatDate(retrievedAt)}'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (headingPath.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Section: $headingPath',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const Divider(height: 28),
                    SelectableText(
                      content,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyLarge?.copyWith(height: 1.5),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        if (sourceUrl != null && sourceUrl!.isNotEmpty)
                          FilledButton.icon(
                            onPressed: () =>
                                launchExternalSourceUrl(context, sourceUrl!),
                            icon: const Icon(Icons.open_in_new_rounded),
                            label: const Text('Open official source'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: content),
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Source passage copied'),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.copy_rounded),
                          label: const Text('Copy passage'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
