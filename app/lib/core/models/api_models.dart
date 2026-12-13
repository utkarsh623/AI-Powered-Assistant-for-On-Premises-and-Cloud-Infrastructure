class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.name,
    required this.role,
  });

  final String id;
  final String email;
  final String name;
  final String role;

  bool get isAdmin => role == 'admin';

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: (json['id'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'User',
      role: (json['role'] as String?) ?? 'user',
    );
  }
}

class QuotaStatus {
  const QuotaStatus({
    required this.dailyLimit,
    required this.usedToday,
    required this.remainingToday,
  });

  final int dailyLimit;
  final int usedToday;
  final int remainingToday;

  factory QuotaStatus.fromJson(Map<String, dynamic> json) {
    return QuotaStatus(
      dailyLimit: (json['dailyLimit'] as num?)?.toInt() ?? 0,
      usedToday: (json['usedToday'] as num?)?.toInt() ?? 0,
      remainingToday: (json['remainingToday'] as num?)?.toInt() ?? 0,
    );
  }
}

class UserProfileBundle {
  const UserProfileBundle({required this.user, required this.quota});

  final UserProfile user;
  final QuotaStatus quota;

  factory UserProfileBundle.fromJson(Map<String, dynamic> json) {
    return UserProfileBundle(
      user: UserProfile.fromJson(
        (json['user'] as Map<String, dynamic>?) ?? const <String, dynamic>{},
      ),
      quota: QuotaStatus.fromJson(
        (json['quota'] as Map<String, dynamic>?) ?? const <String, dynamic>{},
      ),
    );
  }
}

class ConversationSummary {
  const ConversationSummary({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.productFilter,
    this.versionFilter,
  });

  final String id;
  final String title;
  final String? productFilter;
  final String? versionFilter;
  final DateTime createdAt;
  final DateTime updatedAt;

  ConversationSummary copyWith({String? title, DateTime? updatedAt}) {
    return ConversationSummary(
      id: id,
      title: title ?? this.title,
      productFilter: productFilter,
      versionFilter: versionFilter,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory ConversationSummary.fromJson(Map<String, dynamic> json) {
    return ConversationSummary(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Conversation',
      productFilter: json['product_filter'] as String?,
      versionFilter: json['version_filter'] as String?,
      createdAt:
          DateTime.tryParse((json['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt:
          DateTime.tryParse((json['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

class VersionWarningItem {
  const VersionWarningItem({
    required this.kind,
    required this.product,
    required this.message,
  });

  final String kind;
  final String product;
  final String message;

  factory VersionWarningItem.fromJson(Map<String, dynamic> json) {
    return VersionWarningItem(
      kind: (json['kind'] as String?) ?? 'version_warning',
      product: (json['product'] as String?) ?? '',
      message: (json['message'] as String?) ?? '',
    );
  }
}

class CitationItem {
  const CitationItem({
    required this.citationLabel,
    required this.chunkId,
    this.documentId,
    this.documentTitle,
    this.sourceUrl,
    this.product,
    this.version,
    this.headingPath,
    this.retrievedAt,
    this.content,
    this.rank = 1,
    this.score,
  });

  final String citationLabel;
  final String chunkId;
  final String? documentId;
  final String? documentTitle;
  final String? sourceUrl;
  final String? product;
  final String? version;
  final String? headingPath;
  final String? retrievedAt;
  final String? content;
  final int rank;
  final double? score;

  CitationItem mergeDetail(ChunkDetail detail) {
    return CitationItem(
      citationLabel: citationLabel,
      chunkId: chunkId,
      documentId: detail.documentId,
      documentTitle: detail.documentTitle,
      sourceUrl: detail.sourceUrl,
      product: detail.product,
      version: detail.version,
      headingPath: detail.headingPath,
      retrievedAt: detail.retrievedAt,
      content: detail.content,
      rank: rank,
      score: score,
    );
  }

  factory CitationItem.fromSseJson(Map<String, dynamic> json) {
    return CitationItem(
      citationLabel:
          (json['citationLabel'] as String?) ??
          (json['label'] as String?) ??
          'S1',
      chunkId: (json['chunkId'] as String?) ?? '',
      documentId: json['documentId'] as String?,
      documentTitle: json['documentTitle'] as String?,
      sourceUrl: json['sourceUrl'] as String?,
      product: json['product'] as String?,
      version: json['version'] as String?,
      headingPath: json['headingPath'] as String?,
      retrievedAt: json['retrievedAt'] as String?,
      content: json['content'] as String?,
      rank: (json['rank'] as num?)?.toInt() ?? 1,
      score: (json['score'] as num?)?.toDouble(),
    );
  }

  factory CitationItem.fromHistoryJson(Map<String, dynamic> json) {
    return CitationItem(
      citationLabel: (json['citation_label'] as String?) ?? 'S1',
      chunkId: (json['chunk_id'] as String?) ?? '',
      rank: (json['rank'] as num?)?.toInt() ?? 1,
      score: (json['score'] as num?)?.toDouble(),
    );
  }
}

class ChunkDetail {
  const ChunkDetail({
    required this.id,
    required this.documentId,
    required this.documentTitle,
    required this.product,
    required this.version,
    required this.headingPath,
    required this.content,
    required this.tokenCount,
    this.sourceUrl,
    this.docType,
    this.retrievedAt,
  });

  final String id;
  final String documentId;
  final String documentTitle;
  final String? sourceUrl;
  final String product;
  final String version;
  final String? docType;
  final String? retrievedAt;
  final String headingPath;
  final String content;
  final int tokenCount;

  factory ChunkDetail.fromJson(Map<String, dynamic> json) {
    final doc = json['documents'] as Map<String, dynamic>?;
    return ChunkDetail(
      id: (json['id'] as String?) ?? '',
      documentId: (json['document_id'] as String?) ?? '',
      documentTitle: (doc?['title'] as String?) ?? 'Official Document',
      sourceUrl: doc?['source_url'] as String?,
      product: (doc?['product'] as String?) ?? 'Infrastructure',
      version: (doc?['version'] as String?) ?? 'unversioned',
      docType: doc?['doc_type'] as String?,
      retrievedAt: doc?['retrieved_at'] as String?,
      headingPath: (json['heading_path'] as String?) ?? '',
      content: (json['content'] as String?) ?? '',
      tokenCount: (json['token_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class ChatMessageItem {
  const ChatMessageItem({
    required this.id,
    required this.role,
    required this.content,
    this.mode = 'rag',
    this.status = 'answered',
    this.latencyMs,
    this.model,
    this.citationsVerified = true,
    this.invalidCitationsRemoved = const <String>[],
    this.citations = const <CitationItem>[],
    this.versionWarnings = const <VersionWarningItem>[],
    this.evidenceScore,
    this.isStreaming = false,
    this.errorMessage,
    this.userFeedbackRating,
    this.userFeedbackComment,
    this.createdAt,
  });

  final String id;
  final String role;
  final String content;
  final String mode;
  final String status;
  final int? latencyMs;
  final String? model;
  final bool citationsVerified;
  final List<String> invalidCitationsRemoved;
  final List<CitationItem> citations;
  final List<VersionWarningItem> versionWarnings;
  final double? evidenceScore;
  final bool isStreaming;
  final String? errorMessage;
  final int? userFeedbackRating;
  final String? userFeedbackComment;
  final DateTime? createdAt;

  ChatMessageItem copyWith({
    String? id,
    String? content,
    String? status,
    int? latencyMs,
    String? model,
    bool? citationsVerified,
    List<String>? invalidCitationsRemoved,
    List<CitationItem>? citations,
    List<VersionWarningItem>? versionWarnings,
    double? evidenceScore,
    bool? isStreaming,
    String? errorMessage,
    int? userFeedbackRating,
    String? userFeedbackComment,
  }) {
    return ChatMessageItem(
      id: id ?? this.id,
      role: role,
      content: content ?? this.content,
      mode: mode,
      status: status ?? this.status,
      latencyMs: latencyMs ?? this.latencyMs,
      model: model ?? this.model,
      citationsVerified: citationsVerified ?? this.citationsVerified,
      invalidCitationsRemoved:
          invalidCitationsRemoved ?? this.invalidCitationsRemoved,
      citations: citations ?? this.citations,
      versionWarnings: versionWarnings ?? this.versionWarnings,
      evidenceScore: evidenceScore ?? this.evidenceScore,
      isStreaming: isStreaming ?? this.isStreaming,
      errorMessage: errorMessage ?? this.errorMessage,
      userFeedbackRating: userFeedbackRating ?? this.userFeedbackRating,
      userFeedbackComment: userFeedbackComment ?? this.userFeedbackComment,
      createdAt: createdAt,
    );
  }

  factory ChatMessageItem.fromHistoryJson(Map<String, dynamic> json) {
    final rawCitations =
        (json['message_citations'] as List<dynamic>?) ?? const [];
    final parsedCitations =
        rawCitations
            .whereType<Map<String, dynamic>>()
            .map(CitationItem.fromHistoryJson)
            .toList()
          ..sort((a, b) => a.rank.compareTo(b.rank));

    return ChatMessageItem(
      id: (json['id'] as String?) ?? '',
      role: (json['role'] as String?) ?? 'assistant',
      mode: (json['mode'] as String?) ?? 'rag',
      status: (json['status'] as String?) ?? 'answered',
      content: (json['content'] as String?) ?? '',
      latencyMs: (json['latency_ms'] as num?)?.toInt(),
      model: json['model'] as String?,
      citationsVerified: (json['citations_verified'] as bool?) ?? true,
      citations: parsedCitations,
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
    );
  }
}
