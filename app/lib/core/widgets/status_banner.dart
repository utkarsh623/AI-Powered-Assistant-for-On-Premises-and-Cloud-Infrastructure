import 'package:flutter/material.dart';

enum AppBannerSeverity { info, warning, error, offline }

class StatusBanner extends StatelessWidget {
  const StatusBanner({
    required this.message,
    this.title,
    this.severity = AppBannerSeverity.info,
    this.isLiveRegion = true,
    this.onRetry,
    this.onDismiss,
    super.key,
  });

  final String? title;
  final String message;
  final AppBannerSeverity severity;
  final bool isLiveRegion;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (
      Color bg,
      Color fg,
      IconData icon,
      String semanticSeverity,
    ) = switch (severity) {
      AppBannerSeverity.info => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
        Icons.info_outline,
        'Information',
      ),
      AppBannerSeverity.warning => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
        Icons.hourglass_top_rounded,
        'Warning',
      ),
      AppBannerSeverity.error => (
        scheme.errorContainer,
        scheme.onErrorContainer,
        Icons.error_outline,
        'Error',
      ),
      AppBannerSeverity.offline => (
        scheme.surfaceContainerHighest,
        scheme.onSurface,
        Icons.wifi_off_rounded,
        'Offline notice',
      ),
    };

    final hasActions = onRetry != null || onDismiss != null;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final stackActions = constraints.maxWidth < 420 && hasActions;
            final textBlock = Semantics(
              container: true,
              liveRegion: isLiveRegion,
              label: title != null && title!.isNotEmpty
                  ? null
                  : '$semanticSeverity: $message',
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null && title!.isNotEmpty) ...[
                      Text(
                        title!,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      message,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(color: fg),
                    ),
                  ],
                ),
              ),
            );

            final actionRow = Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (onRetry != null)
                  TextButton(
                    onPressed: onRetry,
                    child: Text(
                      'Retry',
                      style: TextStyle(color: fg, fontWeight: FontWeight.w700),
                    ),
                  ),
                if (onDismiss != null)
                  IconButton(
                    onPressed: onDismiss,
                    tooltip: 'Dismiss notice',
                    icon: Icon(Icons.close, size: 18, color: fg),
                  ),
              ],
            );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: fg, size: 20),
                    const SizedBox(width: 12),
                    Expanded(child: textBlock),
                    if (!stackActions && hasActions) actionRow,
                  ],
                ),
                if (stackActions) ...[
                  const SizedBox(height: 4),
                  Align(alignment: Alignment.centerRight, child: actionRow),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
