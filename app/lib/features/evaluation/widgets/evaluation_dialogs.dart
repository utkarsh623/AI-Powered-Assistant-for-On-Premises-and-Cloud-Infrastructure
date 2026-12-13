import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:infra_assist/core/models/evaluation_models.dart';
import 'package:infra_assist/core/widgets/status_banner.dart';
import 'package:infra_assist/features/evaluation/evaluation_controller.dart';

class CreateEvalRunDialog extends ConsumerStatefulWidget {
  const CreateEvalRunDialog({super.key});

  @override
  ConsumerState<CreateEvalRunDialog> createState() =>
      _CreateEvalRunDialogState();
}

class _CreateEvalRunDialogState extends ConsumerState<CreateEvalRunDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController(
    text: 'Thesis Run',
  );
  final TextEditingController _chunkSizeController = TextEditingController();

  String _mode = 'hybrid';
  String _split = 'test';

  @override
  void dispose() {
    _nameController.dispose();
    _chunkSizeController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final chunkText = _chunkSizeController.text.trim();
    final chunkSize = chunkText.isEmpty ? null : int.tryParse(chunkText);

    final ok = await ref
        .read(evaluationControllerProvider.notifier)
        .createAndExecuteRun(
          name: _nameController.text.trim(),
          mode: _mode,
          split: _split,
          chunkSize: chunkSize,
        );
    if (ok && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(evaluationControllerProvider);
    final running = state.isExecutingRun;

    return AlertDialog(
      title: const Text('Run Benchmark Evaluation'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _nameController,
                  enabled: !running,
                  decoration: const InputDecoration(
                    labelText: 'Run name *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Run name is required'
                      : null,
                ),
                const SizedBox(height: 12),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Evaluation mode',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _mode,
                      isExpanded: true,
                      items: [
                        for (final m in kEvalModes)
                          DropdownMenuItem<String>(value: m, child: Text(m)),
                      ],
                      onChanged: running
                          ? null
                          : (val) {
                              if (val != null) {
                                setState(() {
                                  _mode = val;
                                });
                              }
                            },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Question split',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _split,
                      isExpanded: true,
                      items: [
                        for (final s in kEvalSplits)
                          DropdownMenuItem<String>(value: s, child: Text(s)),
                      ],
                      onChanged: running
                          ? null
                          : (val) {
                              if (val != null) {
                                setState(() {
                                  _split = val;
                                });
                              }
                            },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _chunkSizeController,
                  enabled: !running,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Chunk size setting metadata (optional tokens)',
                    border: OutlineInputBorder(),
                    hintText: 'e.g. 250, 450, 750',
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return null;
                    }
                    final parsed = int.tryParse(val.trim());
                    if (parsed == null || parsed < 100 || parsed > 1500) {
                      return 'Enter an integer between 100 and 1500';
                    }
                    return null;
                  },
                ),
                if (running) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 6),
                  const Text(
                    'Running questions and verifying citations. Please wait...',
                  ),
                ],
                if (state.failure != null && !running) ...[
                  const SizedBox(height: 10),
                  StatusBanner(
                    severity: AppBannerSeverity.error,
                    message: state.failure!.message,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: running ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: running ? null : _submit,
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(running ? 'Running...' : 'Execute Run'),
        ),
      ],
    );
  }
}

class CreateEvalQuestionDialog extends ConsumerStatefulWidget {
  const CreateEvalQuestionDialog({super.key});

  @override
  ConsumerState<CreateEvalQuestionDialog> createState() =>
      _CreateEvalQuestionDialogState();
}

class _CreateEvalQuestionDialogState
    extends ConsumerState<CreateEvalQuestionDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _productController = TextEditingController(
    text: 'Windows Server',
  );
  final TextEditingController _versionController = TextEditingController(
    text: '2022',
  );
  final TextEditingController _symptomController = TextEditingController();
  final TextEditingController _questionController = TextEditingController();
  final TextEditingController _checksController = TextEditingController();
  final TextEditingController _sourceController = TextEditingController();

  String _category = 'setup';
  String _split = 'test';
  bool _isUnsupported = false;
  bool _saving = false;

  @override
  void dispose() {
    _productController.dispose();
    _versionController.dispose();
    _symptomController.dispose();
    _questionController.dispose();
    _checksController.dispose();
    _sourceController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _saving = true;
    });
    final ok = await ref
        .read(evaluationControllerProvider.notifier)
        .createQuestion(
          category: _category,
          product: _productController.text.trim(),
          version: _versionController.text.trim(),
          symptom: _symptomController.text.trim(),
          questionText: _questionController.text.trim(),
          expectedChecks: _checksController.text.trim(),
          expectedSource: _sourceController.text.trim().isEmpty
              ? null
              : _sourceController.text.trim(),
          isUnsupported: _isUnsupported,
          split: _split,
        );
    if (mounted) {
      setState(() {
        _saving = false;
      });
      if (ok) {
        Navigator.of(context).pop(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Evaluation Question'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _category,
                      isExpanded: true,
                      items: [
                        for (final c in kEvalCategories)
                          DropdownMenuItem<String>(value: c, child: Text(c)),
                      ],
                      onChanged: _saving
                          ? null
                          : (v) {
                              if (v != null) {
                                setState(() {
                                  _category = v;
                                  if (v == 'unsupported') {
                                    _isUnsupported = true;
                                  }
                                });
                              }
                            },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Split',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _split,
                      isExpanded: true,
                      items: [
                        for (final s in kEvalSplits)
                          DropdownMenuItem<String>(value: s, child: Text(s)),
                      ],
                      onChanged: _saving
                          ? null
                          : (v) {
                              if (v != null) {
                                setState(() {
                                  _split = v;
                                });
                              }
                            },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _productController,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Product *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Product is required'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _versionController,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Version',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _symptomController,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Symptom *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().length < 2)
                      ? 'Symptom is required'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _questionController,
                  enabled: !_saving,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Question text *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().length < 5)
                      ? 'Enter at least 5 characters'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _checksController,
                  enabled: !_saving,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Expected checks *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v == null || v.trim().length < 2)
                      ? 'Expected checks are required'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _sourceController,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Expected source URL or title (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _isUnsupported,
                  enabled: !_saving,
                  onChanged: (v) => setState(() => _isUnsupported = v ?? false),
                  title: const Text(
                    'Deliberately unsupported (expect refusal)',
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving...' : 'Save Question'),
        ),
      ],
    );
  }
}

class ScoreEvalResultResult {
  const ScoreEvalResultResult({
    required this.correctness,
    required this.clarity,
    this.notes,
  });

  final int correctness;
  final int clarity;
  final String? notes;
}

class ScoreEvalResultDialog extends StatefulWidget {
  const ScoreEvalResultDialog({required this.result, super.key});

  final EvalResultItem result;

  @override
  State<ScoreEvalResultDialog> createState() => _ScoreEvalResultDialogState();
}

class _ScoreEvalResultDialogState extends State<ScoreEvalResultDialog> {
  final TextEditingController _notesController = TextEditingController();
  int _correctness = 2;
  int _clarity = 2;

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Human Reviewer Score (0–2 Scale)'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.result.questionText,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Text('Correctness', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              SegmentedButton<int>(
                segments: const <ButtonSegment<int>>[
                  ButtonSegment<int>(value: 0, label: Text('0 Incorrect')),
                  ButtonSegment<int>(value: 1, label: Text('1 Partly')),
                  ButtonSegment<int>(value: 2, label: Text('2 Correct')),
                ],
                selected: <int>{_correctness},
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) {
                    setState(() => _correctness = s.first);
                  }
                },
              ),
              const SizedBox(height: 14),
              Text('Clarity', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              SegmentedButton<int>(
                segments: const <ButtonSegment<int>>[
                  ButtonSegment<int>(value: 0, label: Text('0 Incorrect')),
                  ButtonSegment<int>(value: 1, label: Text('1 Partly')),
                  ButtonSegment<int>(value: 2, label: Text('2 Correct')),
                ],
                selected: <int>{_clarity},
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) {
                    setState(() => _clarity = s.first);
                  }
                },
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _notesController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Reviewer notes (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            ScoreEvalResultResult(
              correctness: _correctness,
              clarity: _clarity,
              notes: _notesController.text.trim().isEmpty
                  ? null
                  : _notesController.text.trim(),
            ),
          ),
          child: const Text('Submit Score'),
        ),
      ],
    );
  }
}

class CsvPreviewDialog extends StatelessWidget {
  const CsvPreviewDialog({required this.title, required this.csv, super.key});

  final String title;
  final String csv;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close CSV export',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      csv,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  FilledButton.icon(
                    onPressed: () {
                      unawaited(Clipboard.setData(ClipboardData(text: csv)));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Copied CSV to clipboard'),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Copy CSV'),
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
