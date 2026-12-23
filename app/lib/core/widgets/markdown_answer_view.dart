import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

class MarkdownAnswerView extends StatelessWidget {
  const MarkdownAnswerView({
    required this.markdown,
    required this.onTapLink,
    super.key,
  });

  final String markdown;
  final void Function(String url) onTapLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final styleSheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      h2: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
        color: scheme.primary,
      ),
      p: theme.textTheme.bodyMedium?.copyWith(height: 1.48),
      listBullet: theme.textTheme.bodyMedium?.copyWith(height: 1.48),
      a: TextStyle(
        color: scheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: scheme.primary,
      ),
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: (theme.textTheme.bodyMedium?.fontSize ?? 14) * 0.92,
        backgroundColor: scheme.surfaceContainerHighest,
        color: scheme.onSurface,
      ),
      blockquoteDecoration: BoxDecoration(
        color: scheme.tertiaryContainer.withValues(alpha: 0.45),
        border: Border(left: BorderSide(color: scheme.tertiary, width: 3)),
        borderRadius: BorderRadius.circular(6),
      ),
      blockquotePadding: const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 8,
      ),
    );

    final headerBuilder = _SemanticHeadingBuilder(styleSheet);

    return SelectionArea(
      child: MarkdownBody(
        data: markdown,
        selectable: false,
        styleSheet: styleSheet,
        extensionSet: md.ExtensionSet.gitHubFlavored,
        onTapLink: (text, href, title) {
          if (href != null && href.isNotEmpty) {
            onTapLink(href);
          }
        },
        builders: <String, MarkdownElementBuilder>{
          'h1': headerBuilder,
          'h2': headerBuilder,
          'h3': headerBuilder,
          'h4': headerBuilder,
          'h5': headerBuilder,
          'h6': headerBuilder,
          'pre': _CopyableCodeElementBuilder(),
        },
      ),
    );
  }
}

class _SemanticHeadingBuilder extends MarkdownElementBuilder {
  _SemanticHeadingBuilder(this.styleSheet);

  final MarkdownStyleSheet styleSheet;

  @override
  Widget? visitText(md.Text text, TextStyle? preferredStyle) {
    return Semantics(
      header: true,
      child: Text(text.text, style: preferredStyle ?? styleSheet.h2),
    );
  }
}

class _CopyableCodeElementBuilder extends MarkdownElementBuilder {
  String _extractLanguage(md.Element preElement) {
    final directClass = preElement.attributes['class'];
    if (directClass != null && directClass.startsWith('language-')) {
      return directClass.substring('language-'.length);
    }
    final children = preElement.children;
    if (children != null) {
      for (final node in children) {
        if (node is md.Element && node.tag == 'code') {
          final codeClass = node.attributes['class'];
          if (codeClass != null && codeClass.startsWith('language-')) {
            return codeClass.substring('language-'.length);
          }
        }
      }
    }
    return 'command';
  }

  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    final codeText = element.textContent.trimRight();
    final language = _extractLanguage(element);
    return _CopyableCodeBlock(code: codeText, language: language);
  }
}

class _CopyableCodeBlock extends StatefulWidget {
  const _CopyableCodeBlock({required this.code, required this.language});

  final String code;
  final String language;

  @override
  State<_CopyableCodeBlock> createState() => _CopyableCodeBlockState();
}

class _CopyableCodeBlockState extends State<_CopyableCodeBlock> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyCode() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.code));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Clipboard unavailable. Select the command to copy it.',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Command copied to clipboard'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(10),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  widget.language,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextButton.icon(
                  onPressed: _copyCode,
                  icon: Icon(
                    _copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 16,
                  ),
                  label: Text(_copied ? 'Copied' : 'Copy command'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              widget.code,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize:
                    (Theme.of(context).textTheme.bodyMedium?.fontSize ?? 14) *
                    0.93,
                color: scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
