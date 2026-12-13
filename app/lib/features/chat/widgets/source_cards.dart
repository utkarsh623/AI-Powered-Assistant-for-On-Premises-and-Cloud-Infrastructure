import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:infra_assist/core/models/api_models.dart';
import 'package:infra_assist/features/sources/source_detail_screen.dart';

class SourceCardsList extends StatelessWidget {
  const SourceCardsList({required this.citations, super.key});

  final List<CitationItem> citations;

  @override
  Widget build(BuildContext context) {
    if (citations.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Semantics(
          header: true,
          child: Text(
            'Cited Sources (${citations.length})',
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 8),
        for (final citation in citations)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SourceCardItem(citation: citation),
          ),
      ],
    );
  }
}

class _SourceCardItem extends ConsumerStatefulWidget {
  const _SourceCardItem({required this.citation});

  final CitationItem citation;

  @override
  ConsumerState<_SourceCardItem> createState() => _SourceCardItemState();
}

class _SourceCardItemState extends ConsumerState<_SourceCardItem> {
  bool _expanded = false;

  String _formatDate(String? rawIso) {
    if (rawIso == null || rawIso.isEmpty) {
      return 'Date unknown';
    }
    final parsed = DateTime.tryParse(rawIso);
    if (parsed == null) {
      return rawIso;
    }
    return '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final baseCitation = widget.citation;

    // Fetch chunk metadata/passage on demand if loaded from saved conversation history
    final needsRemoteDetail =
        baseCitation.chunkId.isNotEmpty &&
        (baseCitation.content == null || baseCitation.documentTitle == null);
    final detailAsync = needsRemoteDetail && _expanded
        ? ref.watch(chunkDetailProvider(baseCitation.chunkId))
        : null;

    final effective =
        detailAsync?.maybeWhen(
          data: baseCitation.mergeDetail,
          orElse: () => baseCitation,
        ) ??
        baseCitation;

    final title =
        effective.documentTitle ?? 'Source [${effective.citationLabel}]';
    final version = effective.version ?? 'unversioned';
    final dateText = _formatDate(effective.retrievedAt);
    final url = effective.sourceUrl;

    return Card(
      color: scheme.surfaceContainerLowest,
      child: ExpansionTile(
        key: Key('source_card_${effective.citationLabel}_${effective.chunkId}'),
        initiallyExpanded: _expanded,
        onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
        tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: CircleAvatar(
          radius: 15,
          backgroundColor: scheme.primaryContainer,
          foregroundColor: scheme.onPrimaryContainer,
          child: Text(
            effective.citationLabel,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        title: Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        subtitle: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (effective.product != null) Text(effective.product!),
            Semantics(
              label: 'Version $version',
              child: ExcludeSemantics(child: Text('v$version')),
            ),
            Text(dateText),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        children: [
          if (detailAsync != null && detailAsync.isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(
                semanticsLabel: 'Loading cited passage details',
              ),
            )
          else if (effective.content != null && effective.content!.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                effective.content!,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(height: 1.45),
              ),
            )
          else
            Text(
              'Tap "Inspect passage" to load passage details.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (url != null && url.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => launchExternalSourceUrl(context, url),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Official link'),
                ),
              if (effective.chunkId.isNotEmpty)
                TextButton.icon(
                  onPressed: () => context.push(
                    '/sources/${effective.chunkId}',
                    extra: effective,
                  ),
                  icon: const Icon(Icons.article_outlined, size: 16),
                  label: Text('Inspect passage ${effective.citationLabel}'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
