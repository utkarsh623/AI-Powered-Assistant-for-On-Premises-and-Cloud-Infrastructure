import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/admin_models.dart';
import 'package:infra_assist/core/network/api_client.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/admin/admin_controller.dart';
import 'package:infra_assist/features/chat/chat_controller.dart';

class EditDocumentResult {
  const EditDocumentResult({
    required this.title,
    required this.product,
    required this.version,
    required this.sourceUrl,
    required this.clearSourceUrl,
  });

  final String title;
  final String product;
  final String version;
  final String? sourceUrl;
  final bool clearSourceUrl;
}

bool _isValidOptionalHttpUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    return true;
  }
  final uri = Uri.tryParse(trimmed);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

String _formatBytes(int bytes) {
  if (bytes < 1024) {
    return '$bytes B';
  }
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

class UploadDocumentDialog extends ConsumerStatefulWidget {
  const UploadDocumentDialog({super.key});

  @override
  ConsumerState<UploadDocumentDialog> createState() =>
      _UploadDocumentDialogState();
}

class _UploadDocumentDialogState extends ConsumerState<UploadDocumentDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _productController = TextEditingController(
    text: 'Windows Server',
  );
  final TextEditingController _versionController = TextEditingController(
    text: '2022',
  );
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _sourceUrlController = TextEditingController();

  PickedDocFile? _pickedFile;
  bool _forceReindex = false;
  String? _localError;

  @override
  void dispose() {
    _productController.dispose();
    _versionController.dispose();
    _titleController.dispose();
    _sourceUrlController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    setState(() {
      _localError = null;
    });
    try {
      final picked = await ref.read(documentFilePickerProvider)();
      if (!mounted || picked == null) {
        return;
      }
      setState(() {
        _pickedFile = picked;
      });
    } on ApiFailure catch (err) {
      if (mounted) {
        setState(() {
          _localError = err.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _localError = 'Could not read the selected file.';
        });
      }
    }
  }

  Future<void> _submit() async {
    setState(() {
      _localError = null;
    });
    if (_pickedFile == null) {
      setState(() {
        _localError = 'Choose a PDF, HTML, or Markdown file first.';
      });
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final outcome = await ref
        .read(adminControllerProvider.notifier)
        .uploadPickedFile(
          file: _pickedFile!,
          product: _productController.text.trim(),
          version: _versionController.text.trim().isEmpty
              ? 'unversioned'
              : _versionController.text.trim(),
          title: _titleController.text.trim().isEmpty
              ? null
              : _titleController.text.trim(),
          sourceUrl: _sourceUrlController.text.trim().isEmpty
              ? null
              : _sourceUrlController.text.trim(),
          forceReindex: _forceReindex,
        );

    if (outcome != null && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final adminState = ref.watch(adminControllerProvider);
    final isUploading = adminState.isUploading;
    final progress = adminState.uploadProgress;
    final activeError = _localError ?? adminState.failure?.message;
    final theme = Theme.of(context);

    return AlertDialog(
      title: const Text('Upload Knowledge Document'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Supported formats: PDF, HTML, and Markdown. Files are checked by content, chunked by heading, and embedded.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: isUploading ? null : _pickFile,
                  icon: const Icon(Icons.upload_file_rounded),
                  label: Text(
                    _pickedFile == null
                        ? 'Choose PDF, HTML, or Markdown file'
                        : 'Change file (${_pickedFile!.name})',
                  ),
                ),
                if (_pickedFile != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Selected: ${_pickedFile!.name} (${_formatBytes(_pickedFile!.sizeBytes)})',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text('Product presets', style: theme.textTheme.labelMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in kProductFilterOptions)
                      ActionChip(
                        label: Text(preset),
                        onPressed: isUploading
                            ? null
                            : () => _productController.text = preset,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _productController,
                  enabled: !isUploading,
                  decoration: const InputDecoration(
                    labelText: 'Product *',
                    border: OutlineInputBorder(),
                    hintText: 'e.g. Windows Server, Azure, Citrix',
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Product is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _versionController,
                  enabled: !isUploading,
                  decoration: const InputDecoration(
                    labelText: 'Version',
                    border: OutlineInputBorder(),
                    hintText: 'e.g. 2022, 2402 LTSR, current, unversioned',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _titleController,
                  enabled: !isUploading,
                  decoration: const InputDecoration(
                    labelText: 'Custom title (optional)',
                    border: OutlineInputBorder(),
                    hintText: 'Leave blank to use extracted document title',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _sourceUrlController,
                  enabled: !isUploading,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Official source URL (optional)',
                    border: OutlineInputBorder(),
                    hintText: 'https://learn.microsoft.com/...',
                  ),
                  validator: (val) {
                    if (val != null && !_isValidOptionalHttpUrl(val)) {
                      return 'Enter a valid http:// or https:// URL';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _forceReindex,
                  enabled: !isUploading,
                  onChanged: (checked) {
                    setState(() {
                      _forceReindex = checked ?? false;
                    });
                  },
                  title: const Text('Force reindex if content hash matches'),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
                if (isUploading) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LinearProgressIndicator(
                          value: progress != null && progress < 1.0
                              ? progress
                              : null,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          progress != null && progress < 1.0
                              ? 'Uploading file (${(progress * 100).round()}%)...'
                              : 'File uploaded. Extracting, chunking & generating embeddings...',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
                if (activeError != null && !isUploading) ...[
                  const SizedBox(height: 10),
                  StatusBanner(
                    severity: AppBannerSeverity.error,
                    message: activeError,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: isUploading
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: isUploading ? null : _submit,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: Text(isUploading ? 'Indexing...' : 'Upload & Index'),
        ),
      ],
    );
  }
}

class ImportUrlDialog extends ConsumerStatefulWidget {
  const ImportUrlDialog({super.key});

  @override
  ConsumerState<ImportUrlDialog> createState() => _ImportUrlDialogState();
}

class _ImportUrlDialogState extends ConsumerState<ImportUrlDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _sourceUrlController = TextEditingController();
  final TextEditingController _productController = TextEditingController(
    text: 'Windows Server',
  );
  final TextEditingController _versionController = TextEditingController(
    text: '2022',
  );
  final TextEditingController _titleController = TextEditingController();

  bool _forceReindex = false;

  @override
  void dispose() {
    _sourceUrlController.dispose();
    _productController.dispose();
    _versionController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final outcome = await ref
        .read(adminControllerProvider.notifier)
        .importFromUrl(
          sourceUrl: _sourceUrlController.text.trim(),
          product: _productController.text.trim(),
          version: _versionController.text.trim().isEmpty
              ? 'unversioned'
              : _versionController.text.trim(),
          title: _titleController.text.trim().isEmpty
              ? null
              : _titleController.text.trim(),
          forceReindex: _forceReindex,
        );

    if (outcome != null && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final adminState = ref.watch(adminControllerProvider);
    final isUploading = adminState.isUploading;
    final theme = Theme.of(context);

    return AlertDialog(
      title: const Text('Import Official Documentation URL'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Only allow-listed official documentation domains (such as Microsoft Learn, Citrix Docs, or RFC Editor) are permitted.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _sourceUrlController,
                  enabled: !isUploading,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Documentation URL *',
                    border: OutlineInputBorder(),
                    hintText: 'https://learn.microsoft.com/en-us/...',
                  ),
                  validator: (val) {
                    if (val == null ||
                        val.trim().isEmpty ||
                        !_isValidOptionalHttpUrl(val)) {
                      return 'Enter a valid http:// or https:// URL';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in kProductFilterOptions)
                      ActionChip(
                        label: Text(preset),
                        onPressed: isUploading
                            ? null
                            : () => _productController.text = preset,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _productController,
                  enabled: !isUploading,
                  decoration: const InputDecoration(
                    labelText: 'Product *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Product is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _versionController,
                  enabled: !isUploading,
                  decoration: const InputDecoration(
                    labelText: 'Version',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _titleController,
                  enabled: !isUploading,
                  decoration: const InputDecoration(
                    labelText: 'Custom title (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _forceReindex,
                  enabled: !isUploading,
                  onChanged: (checked) {
                    setState(() {
                      _forceReindex = checked ?? false;
                    });
                  },
                  title: const Text('Force reindex if content hash matches'),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
                if (isUploading) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const LinearProgressIndicator(),
                        const SizedBox(height: 6),
                        Text(
                          'Downloading page, extracting clean Markdown, chunking & indexing...',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
                if (adminState.failure != null && !isUploading) ...[
                  const SizedBox(height: 10),
                  StatusBanner(
                    severity: AppBannerSeverity.error,
                    message: adminState.failure!.message,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: isUploading
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: isUploading ? null : _submit,
          icon: const Icon(Icons.link_rounded),
          label: Text(isUploading ? 'Importing...' : 'Import & Index'),
        ),
      ],
    );
  }
}

class EditDocumentMetadataDialog extends StatefulWidget {
  const EditDocumentMetadataDialog({required this.document, super.key});

  final AdminDocumentItem document;

  @override
  State<EditDocumentMetadataDialog> createState() =>
      _EditDocumentMetadataDialogState();
}

class _EditDocumentMetadataDialogState
    extends State<EditDocumentMetadataDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _productController;
  late final TextEditingController _versionController;
  late final TextEditingController _sourceUrlController;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.document.title);
    _productController = TextEditingController(text: widget.document.product);
    _versionController = TextEditingController(text: widget.document.version);
    _sourceUrlController = TextEditingController(
      text: widget.document.sourceUrl ?? '',
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _productController.dispose();
    _versionController.dispose();
    _sourceUrlController.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final trimmedUrl = _sourceUrlController.text.trim();
    final clearUrl = widget.document.sourceUrl != null && trimmedUrl.isEmpty;

    Navigator.of(context).pop(
      EditDocumentResult(
        title: _titleController.text.trim(),
        product: _productController.text.trim(),
        version: _versionController.text.trim().isEmpty
            ? 'unversioned'
            : _versionController.text.trim(),
        sourceUrl: trimmedUrl.isEmpty ? null : trimmedUrl,
        clearSourceUrl: clearUrl,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit Document Metadata'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _titleController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Title *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Title is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _productController,
                  decoration: const InputDecoration(
                    labelText: 'Product *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Product is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _versionController,
                  decoration: const InputDecoration(
                    labelText: 'Version *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Version is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _sourceUrlController,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Source URL (optional)',
                    border: OutlineInputBorder(),
                    hintText: 'Leave blank to remove URL',
                  ),
                  validator: (val) {
                    if (val != null && !_isValidOptionalHttpUrl(val)) {
                      return 'Enter a valid http:// or https:// URL';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save changes')),
      ],
    );
  }
}

class ChunkPreviewDialog extends ConsumerStatefulWidget {
  const ChunkPreviewDialog({required this.document, super.key});

  final AdminDocumentItem document;

  @override
  ConsumerState<ChunkPreviewDialog> createState() => _ChunkPreviewDialogState();
}

class _ChunkPreviewDialogState extends ConsumerState<ChunkPreviewDialog> {
  static const int _pageSize = 20;

  bool _loading = true;
  String? _error;
  DocumentChunksResponse? _response;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_loadPage);
  }

  Future<void> _loadPage() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(adminControllerProvider.notifier)
          .loadDocumentChunks(
            documentId: widget.document.id,
            limit: _pageSize,
            offset: _offset,
          );
      if (mounted) {
        setState(() {
          _response = res;
          _loading = false;
        });
      }
    } on ApiFailure catch (err) {
      if (mounted) {
        setState(() {
          _error = err.message;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not load chunks for this document.';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chunks = _response?.chunks ?? const <DocumentChunkPreview>[];

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 660),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _response?.documentTitle ?? widget.document.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(widget.document.product),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text('v: ${widget.document.version}'),
                            ),
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(widget.document.status),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close chunk preview',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Center(
                        child: StatusBanner(
                          severity: AppBannerSeverity.error,
                          message: _error!,
                          onRetry: _loadPage,
                        ),
                      )
                    : chunks.isEmpty
                    ? Center(
                        child: Text(
                          _offset == 0
                              ? 'No indexed chunks exist for this document yet.'
                              : 'No more chunks on this page.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: chunks.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final chunk = chunks[index];
                          return Card(
                            elevation: 0,
                            color: scheme.surfaceContainerLow,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        'Chunk #${chunk.position + 1}',
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          '${chunk.tokenCount} tokens',
                                        ),
                                      ),
                                      if (chunk.headingPath.isNotEmpty)
                                        Text(
                                          chunk.headingPath,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: scheme.primary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  SelectableText(
                                    chunk.content,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    chunks.isEmpty
                        ? 'Page offset $_offset'
                        : 'Showing chunks ${_offset + 1}–${_offset + chunks.length}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: !_loading && _offset > 0
                            ? () {
                                setState(() {
                                  _offset = (_offset - _pageSize).clamp(
                                    0,
                                    _offset,
                                  );
                                });
                                unawaited(_loadPage());
                              }
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                        label: const Text('Previous'),
                      ),
                      OutlinedButton.icon(
                        onPressed: !_loading && chunks.length == _pageSize
                            ? () {
                                setState(() {
                                  _offset += _pageSize;
                                });
                                unawaited(_loadPage());
                              }
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                        label: const Text('Next'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
