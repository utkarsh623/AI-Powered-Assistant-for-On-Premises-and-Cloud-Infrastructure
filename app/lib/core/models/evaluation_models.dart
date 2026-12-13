const List<String> kEvalModes = <String>[
  'keyword',
  'semantic',
  'hybrid',
  'llm_only',
];

const List<String> kEvalCategories = <String>[
  'setup',
  'troubleshooting',
  'error_message',
  'unsupported',
];

const List<String> kEvalSplits = <String>['test', 'tuning'];

const List<String> kEvalFailureLabels = <String>[
  'missing_source',
  'irrelevant_retrieval',
  'ambiguous_query',
  'outdated_document',
  'unsupported_inference',
  'unclear_instructions',
];

String formatFailureLabelDisplay(String label) {
  return switch (label) {
    'missing_source' => 'Missing source',
    'irrelevant_retrieval' => 'Irrelevant retrieval',
    'ambiguous_query' => 'Ambiguous query',
    'outdated_document' => 'Outdated document',
    'unsupported_inference' => 'Unsupported inference',
    'unclear_instructions' => 'Unclear instructions',
    _ => label,
  };
}

class EvalQuestionItem {
  const EvalQuestionItem({
    required this.id,
    required this.category,
    required this.product,
    required this.version,
    required this.symptom,
    required this.questionText,
    required this.expectedChecks,
    required this.isUnsupported,
    required this.split,
    this.expectedSource,
    this.createdAt,
  });

  final String id;
  final String category;
  final String product;
  final String version;
  final String symptom;
  final String questionText;
  final String expectedChecks;
  final String? expectedSource;
  final bool isUnsupported;
  final String split;
  final DateTime? createdAt;

  factory EvalQuestionItem.fromJson(Map<String, dynamic> json) {
    return EvalQuestionItem(
      id: (json['id'] as String?) ?? '',
      category: (json['category'] as String?) ?? 'troubleshooting',
      product: (json['product'] as String?) ?? '',
      version: (json['version'] as String?) ?? 'unversioned',
      symptom: (json['symptom'] as String?) ?? '',
      questionText: (json['question_text'] as String?) ?? '',
      expectedChecks: (json['expected_checks'] as String?) ?? '',
      expectedSource: json['expected_source'] as String?,
      isUnsupported: (json['is_unsupported'] as bool?) ?? false,
      split: (json['split'] as String?) ?? 'test',
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
    );
  }
}

class EvalScoreGroup {
  const EvalScoreGroup({
    required this.count,
    required this.scoredResultsCount,
    this.avgCorrectness,
    this.avgClarity,
  });

  final int count;
  final int scoredResultsCount;
  final double? avgCorrectness;
  final double? avgClarity;

  factory EvalScoreGroup.fromJson(Map<String, dynamic> json) {
    return EvalScoreGroup(
      count:
          (json['reviewCount'] as num?)?.toInt() ??
          (json['scoreCount'] as num?)?.toInt() ??
          0,
      scoredResultsCount: (json['scoredResultsCount'] as num?)?.toInt() ?? 0,
      avgCorrectness: (json['avgCorrectness'] as num?)?.toDouble(),
      avgClarity: (json['avgClarity'] as num?)?.toDouble(),
    );
  }
}

class EvalRunSummary {
  const EvalRunSummary({
    required this.totalQuestions,
    required this.supportableQuestions,
    required this.unsupportedQuestions,
    required this.errorCount,
    required this.hitAtKCount,
    required this.refusalTotal,
    required this.refusalCorrectCount,
    required this.humanScores,
    required this.aiJudgeScores,
    required this.failureBreakdown,
    this.hitRateAtK,
    this.mrr,
    this.meanCitationSupportRate,
    this.correctRefusalRate,
    this.medianLatencyMs,
    this.p95LatencyMs,
  });

  final int totalQuestions;
  final int supportableQuestions;
  final int unsupportedQuestions;
  final int errorCount;
  final int hitAtKCount;
  final double? hitRateAtK;
  final double? mrr;
  final double? meanCitationSupportRate;
  final int refusalTotal;
  final int refusalCorrectCount;
  final double? correctRefusalRate;
  final int? medianLatencyMs;
  final int? p95LatencyMs;
  final EvalScoreGroup humanScores;
  final EvalScoreGroup aiJudgeScores;
  final Map<String, int> failureBreakdown;

  factory EvalRunSummary.fromJson(Map<String, dynamic> json) {
    final rawHuman =
        (json['humanScores'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};
    final rawAi =
        (json['aiJudgeScores'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};
    final rawFailures =
        (json['failureBreakdown'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};

    return EvalRunSummary(
      totalQuestions: (json['totalQuestions'] as num?)?.toInt() ?? 0,
      supportableQuestions:
          (json['supportableQuestions'] as num?)?.toInt() ?? 0,
      unsupportedQuestions:
          (json['unsupportedQuestions'] as num?)?.toInt() ?? 0,
      errorCount: (json['errorCount'] as num?)?.toInt() ?? 0,
      hitAtKCount: (json['hitAtKCount'] as num?)?.toInt() ?? 0,
      hitRateAtK: (json['hitRateAtK'] as num?)?.toDouble(),
      mrr: (json['mrr'] as num?)?.toDouble(),
      meanCitationSupportRate: (json['meanCitationSupportRate'] as num?)
          ?.toDouble(),
      refusalTotal: (json['refusalTotal'] as num?)?.toInt() ?? 0,
      refusalCorrectCount: (json['refusalCorrectCount'] as num?)?.toInt() ?? 0,
      correctRefusalRate: (json['correctRefusalRate'] as num?)?.toDouble(),
      medianLatencyMs: (json['medianLatencyMs'] as num?)?.toInt(),
      p95LatencyMs: (json['p95LatencyMs'] as num?)?.toInt(),
      humanScores: EvalScoreGroup.fromJson(rawHuman),
      aiJudgeScores: EvalScoreGroup.fromJson(rawAi),
      failureBreakdown: rawFailures.map(
        (key, value) => MapEntry(key, (value as num?)?.toInt() ?? 0),
      ),
    );
  }
}

class EvalRunItem {
  const EvalRunItem({
    required this.id,
    required this.name,
    required this.mode,
    required this.chatModel,
    required this.status,
    required this.settingsJson,
    this.embedModel,
    this.createdAt,
    this.completedAt,
    this.summary,
  });

  final String id;
  final String name;
  final String mode;
  final String chatModel;
  final String? embedModel;
  final Map<String, dynamic> settingsJson;
  final String status;
  final DateTime? createdAt;
  final DateTime? completedAt;
  final EvalRunSummary? summary;

  String get split => (settingsJson['split'] as String?) ?? 'test';
  int? get chunkSize => (settingsJson['chunkSize'] as num?)?.toInt();

  EvalRunItem copyWith({
    String? status,
    DateTime? completedAt,
    EvalRunSummary? summary,
  }) {
    return EvalRunItem(
      id: id,
      name: name,
      mode: mode,
      chatModel: chatModel,
      embedModel: embedModel,
      settingsJson: settingsJson,
      status: status ?? this.status,
      createdAt: createdAt,
      completedAt: completedAt ?? this.completedAt,
      summary: summary ?? this.summary,
    );
  }

  factory EvalRunItem.fromJson(Map<String, dynamic> json) {
    final rawSettings =
        (json['settings_json'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};
    final rawSummary = json['summary'] as Map<String, dynamic>?;
    return EvalRunItem(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Evaluation Run',
      mode: (json['mode'] as String?) ?? 'hybrid',
      chatModel: (json['chat_model'] as String?) ?? '',
      embedModel: json['embed_model'] as String?,
      settingsJson: rawSettings,
      status: (json['status'] as String?) ?? 'running',
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
      completedAt: DateTime.tryParse((json['completed_at'] as String?) ?? ''),
      summary: rawSummary != null ? EvalRunSummary.fromJson(rawSummary) : null,
    );
  }
}

class EvalScoreItem {
  const EvalScoreItem({
    required this.id,
    required this.reviewerId,
    required this.correctness,
    required this.clarity,
    required this.isAiJudge,
    this.notes,
    this.createdAt,
  });

  final String id;
  final String reviewerId;
  final int correctness;
  final int clarity;
  final String? notes;
  final bool isAiJudge;
  final DateTime? createdAt;

  factory EvalScoreItem.fromJson(Map<String, dynamic> json) {
    return EvalScoreItem(
      id: (json['id'] as String?) ?? '',
      reviewerId: (json['reviewer_id'] as String?) ?? '',
      correctness: (json['correctness'] as num?)?.toInt() ?? 0,
      clarity: (json['clarity'] as num?)?.toInt() ?? 0,
      notes: json['notes'] as String?,
      isAiJudge: (json['is_ai_judge'] as bool?) ?? false,
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
    );
  }
}

class EvalResultItem {
  const EvalResultItem({
    required this.id,
    required this.runId,
    required this.questionId,
    required this.answer,
    required this.status,
    required this.retrievedChunkIds,
    required this.latencyMs,
    required this.category,
    required this.product,
    required this.version,
    required this.questionText,
    required this.isUnsupported,
    required this.split,
    required this.scores,
    this.hitAtK,
    this.mrr,
    this.citationSupportRate,
    this.refusalCorrect,
    this.failureLabel,
  });

  final String id;
  final String runId;
  final String questionId;
  final String answer;
  final String status;
  final List<String> retrievedChunkIds;
  final int latencyMs;
  final bool? hitAtK;
  final double? mrr;
  final double? citationSupportRate;
  final bool? refusalCorrect;
  final String? failureLabel;
  final String category;
  final String product;
  final String version;
  final String questionText;
  final bool isUnsupported;
  final String split;
  final List<EvalScoreItem> scores;

  List<EvalScoreItem> get humanScores =>
      scores.where((s) => !s.isAiJudge).toList();

  List<EvalScoreItem> get aiJudgeScores =>
      scores.where((s) => s.isAiJudge).toList();

  EvalResultItem copyWith({
    String? failureLabel,
    bool clearFailureLabel = false,
    List<EvalScoreItem>? scores,
  }) {
    return EvalResultItem(
      id: id,
      runId: runId,
      questionId: questionId,
      answer: answer,
      status: status,
      retrievedChunkIds: retrievedChunkIds,
      latencyMs: latencyMs,
      hitAtK: hitAtK,
      mrr: mrr,
      citationSupportRate: citationSupportRate,
      refusalCorrect: refusalCorrect,
      failureLabel: clearFailureLabel
          ? null
          : (failureLabel ?? this.failureLabel),
      category: category,
      product: product,
      version: version,
      questionText: questionText,
      isUnsupported: isUnsupported,
      split: split,
      scores: scores ?? this.scores,
    );
  }

  factory EvalResultItem.fromJson(Map<String, dynamic> json) {
    final rawQuestion = json['eval_questions'];
    Map<String, dynamic>? qMap;
    if (rawQuestion is Map<String, dynamic>) {
      qMap = rawQuestion;
    } else if (rawQuestion is List &&
        rawQuestion.isNotEmpty &&
        rawQuestion.first is Map<String, dynamic>) {
      qMap = rawQuestion.first as Map<String, dynamic>;
    }

    final rawChunks =
        (json['retrieved_chunk_ids'] as List<dynamic>?) ?? const [];
    final rawScores = (json['eval_scores'] as List<dynamic>?) ?? const [];

    return EvalResultItem(
      id: (json['id'] as String?) ?? '',
      runId: (json['run_id'] as String?) ?? '',
      questionId: (json['question_id'] as String?) ?? '',
      answer: (json['answer'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'error',
      retrievedChunkIds: rawChunks.map((e) => e.toString()).toList(),
      latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
      hitAtK: json['hit_at_k'] as bool?,
      mrr: (json['mrr'] as num?)?.toDouble(),
      citationSupportRate: (json['citation_support_rate'] as num?)?.toDouble(),
      refusalCorrect: json['refusal_correct'] as bool?,
      failureLabel: json['failure_label'] as String?,
      category: (qMap?['category'] as String?) ?? 'troubleshooting',
      product: (qMap?['product'] as String?) ?? '',
      version: (qMap?['version'] as String?) ?? 'unversioned',
      questionText: (qMap?['question_text'] as String?) ?? '',
      isUnsupported: (qMap?['is_unsupported'] as bool?) ?? false,
      split: (qMap?['split'] as String?) ?? 'test',
      scores: rawScores
          .whereType<Map<String, dynamic>>()
          .map(EvalScoreItem.fromJson)
          .toList(),
    );
  }
}

class EvalRunDetails {
  const EvalRunDetails({
    required this.run,
    required this.results,
    required this.summary,
  });

  final EvalRunItem run;
  final List<EvalResultItem> results;
  final EvalRunSummary summary;
}
