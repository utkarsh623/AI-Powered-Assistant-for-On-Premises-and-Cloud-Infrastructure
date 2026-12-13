import 'dart:typed_data';

class PickedDocFile {
  const PickedDocFile({
    required this.name,
    required this.bytes,
    required this.sizeBytes,
  });

  final String name;
  final Uint8List bytes;
  final int sizeBytes;
}

class AdminDocumentItem {
  const AdminDocumentItem({
    required this.id,
    required this.title,
    required this.product,
    required this.version,
    required this.docType,
    required this.status,
    required this.contentHash,
    this.sourceUrl,
    this.storagePath,
    this.retrievedAt,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final String? sourceUrl;
  final String product;
  final String version;
  final String docType;
  final String status;
  final String contentHash;
  final String? storagePath;
  final DateTime? retrievedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  AdminDocumentItem copyWith({
    String? title,
    String? sourceUrl,
    bool clearSourceUrl = false,
    String? product,
    String? version,
    String? status,
  }) {
    return AdminDocumentItem(
      id: id,
      title: title ?? this.title,
      sourceUrl: clearSourceUrl ? null : (sourceUrl ?? this.sourceUrl),
      product: product ?? this.product,
      version: version ?? this.version,
      docType: docType,
      status: status ?? this.status,
      contentHash: contentHash,
      storagePath: storagePath,
      retrievedAt: retrievedAt,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  factory AdminDocumentItem.fromJson(Map<String, dynamic> json) {
    return AdminDocumentItem(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Untitled Document',
      sourceUrl: json['source_url'] as String?,
      product: (json['product'] as String?) ?? 'Infrastructure',
      version: (json['version'] as String?) ?? 'unversioned',
      docType: (json['doc_type'] as String?) ?? 'html',
      status: (json['status'] as String?) ?? 'pending',
      contentHash: (json['content_hash'] as String?) ?? '',
      storagePath: json['storage_path'] as String?,
      retrievedAt: DateTime.tryParse((json['retrieved_at'] as String?) ?? ''),
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
      updatedAt: DateTime.tryParse((json['updated_at'] as String?) ?? ''),
    );
  }
}

class IngestionOutcome {
  const IngestionOutcome({
    required this.action,
    required this.documentId,
    required this.title,
    required this.docType,
    required this.chunkCount,
    required this.totalTokens,
    this.jobId,
  });

  final String action;
  final String documentId;
  final String? jobId;
  final String title;
  final String docType;
  final int chunkCount;
  final int totalTokens;

  factory IngestionOutcome.fromJson(Map<String, dynamic> json) {
    return IngestionOutcome(
      action: (json['action'] as String?) ?? 'indexed',
      documentId: (json['documentId'] as String?) ?? '',
      jobId: json['jobId'] as String?,
      title: (json['title'] as String?) ?? 'Document',
      docType: (json['docType'] as String?) ?? 'html',
      chunkCount: (json['chunkCount'] as num?)?.toInt() ?? 0,
      totalTokens: (json['totalTokens'] as num?)?.toInt() ?? 0,
    );
  }
}

class DocumentChunkPreview {
  const DocumentChunkPreview({
    required this.id,
    required this.documentId,
    required this.position,
    required this.headingPath,
    required this.content,
    required this.tokenCount,
  });

  final String id;
  final String documentId;
  final int position;
  final String headingPath;
  final String content;
  final int tokenCount;

  factory DocumentChunkPreview.fromJson(Map<String, dynamic> json) {
    return DocumentChunkPreview(
      id: (json['id'] as String?) ?? '',
      documentId: (json['document_id'] as String?) ?? '',
      position: (json['position'] as num?)?.toInt() ?? 0,
      headingPath: (json['heading_path'] as String?) ?? '',
      content: (json['content'] as String?) ?? '',
      tokenCount: (json['token_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class DocumentChunksResponse {
  const DocumentChunksResponse({
    required this.documentTitle,
    required this.product,
    required this.version,
    required this.status,
    required this.chunks,
  });

  final String documentTitle;
  final String product;
  final String version;
  final String status;
  final List<DocumentChunkPreview> chunks;

  factory DocumentChunksResponse.fromJson(Map<String, dynamic> json) {
    final doc = json['document'] as Map<String, dynamic>?;
    final rawChunks = (json['chunks'] as List<dynamic>?) ?? const [];
    return DocumentChunksResponse(
      documentTitle: (doc?['title'] as String?) ?? 'Document Chunks',
      product: (doc?['product'] as String?) ?? '',
      version: (doc?['version'] as String?) ?? '',
      status: (doc?['status'] as String?) ?? '',
      chunks: rawChunks
          .whereType<Map<String, dynamic>>()
          .map(DocumentChunkPreview.fromJson)
          .toList(),
    );
  }
}

class IngestionJobItem {
  const IngestionJobItem({
    required this.id,
    required this.documentId,
    required this.status,
    required this.stage,
    required this.processedChunks,
    this.totalChunks,
    this.errorMessage,
    this.createdAt,
    this.completedAt,
  });

  final String id;
  final String documentId;
  final String status;
  final String stage;
  final int processedChunks;
  final int? totalChunks;
  final String? errorMessage;
  final DateTime? createdAt;
  final DateTime? completedAt;

  factory IngestionJobItem.fromJson(Map<String, dynamic> json) {
    return IngestionJobItem(
      id: (json['id'] as String?) ?? '',
      documentId: (json['document_id'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'queued',
      stage: (json['stage'] as String?) ?? 'queued',
      processedChunks: (json['processed_chunks'] as num?)?.toInt() ?? 0,
      totalChunks: (json['total_chunks'] as num?)?.toInt(),
      errorMessage: json['error_message'] as String?,
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
      completedAt: DateTime.tryParse((json['completed_at'] as String?) ?? ''),
    );
  }
}

class CoverageTotals {
  const CoverageTotals({
    required this.documents,
    required this.readyDocuments,
    required this.pendingDocuments,
    required this.failedDocuments,
    required this.chunks,
    required this.totalTokens,
  });

  final int documents;
  final int readyDocuments;
  final int pendingDocuments;
  final int failedDocuments;
  final int chunks;
  final int totalTokens;

  factory CoverageTotals.fromJson(Map<String, dynamic> json) {
    return CoverageTotals(
      documents: (json['documents'] as num?)?.toInt() ?? 0,
      readyDocuments: (json['readyDocuments'] as num?)?.toInt() ?? 0,
      pendingDocuments: (json['pendingDocuments'] as num?)?.toInt() ?? 0,
      failedDocuments: (json['failedDocuments'] as num?)?.toInt() ?? 0,
      chunks: (json['chunks'] as num?)?.toInt() ?? 0,
      totalTokens: (json['totalTokens'] as num?)?.toInt() ?? 0,
    );
  }
}

class CoverageBucketItem {
  const CoverageBucketItem({
    required this.product,
    required this.version,
    required this.documentCount,
    required this.readyCount,
    required this.chunkCount,
    required this.tokenCount,
  });

  final String product;
  final String version;
  final int documentCount;
  final int readyCount;
  final int chunkCount;
  final int tokenCount;

  factory CoverageBucketItem.fromJson(Map<String, dynamic> json) {
    return CoverageBucketItem(
      product: (json['product'] as String?) ?? '',
      version: (json['version'] as String?) ?? 'unversioned',
      documentCount: (json['documentCount'] as num?)?.toInt() ?? 0,
      readyCount: (json['readyCount'] as num?)?.toInt() ?? 0,
      chunkCount: (json['chunkCount'] as num?)?.toInt() ?? 0,
      tokenCount: (json['tokenCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class CoverageScenarioItem {
  const CoverageScenarioItem({
    required this.scenario,
    required this.matchedProducts,
    required this.readyDocuments,
    required this.readyChunks,
    required this.covered,
  });

  final String scenario;
  final List<String> matchedProducts;
  final int readyDocuments;
  final int readyChunks;
  final bool covered;

  factory CoverageScenarioItem.fromJson(Map<String, dynamic> json) {
    return CoverageScenarioItem(
      scenario: (json['scenario'] as String?) ?? '',
      matchedProducts: ((json['matchedProducts'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      readyDocuments: (json['readyDocuments'] as num?)?.toInt() ?? 0,
      readyChunks: (json['readyChunks'] as num?)?.toInt() ?? 0,
      covered: (json['covered'] as bool?) ?? false,
    );
  }
}

class CoverageReportData {
  const CoverageReportData({
    required this.totals,
    required this.byDocType,
    required this.byProduct,
    required this.scenarioChecks,
  });

  final CoverageTotals totals;
  final Map<String, int> byDocType;
  final List<CoverageBucketItem> byProduct;
  final List<CoverageScenarioItem> scenarioChecks;

  factory CoverageReportData.fromJson(Map<String, dynamic> json) {
    final rawTotals =
        (json['totals'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final rawDocTypes =
        (json['byDocType'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};
    final rawBuckets = (json['byProduct'] as List<dynamic>?) ?? const [];
    final rawScenarios = (json['scenarioChecks'] as List<dynamic>?) ?? const [];

    return CoverageReportData(
      totals: CoverageTotals.fromJson(rawTotals),
      byDocType: rawDocTypes.map(
        (key, value) => MapEntry(key, (value as num?)?.toInt() ?? 0),
      ),
      byProduct: rawBuckets
          .whereType<Map<String, dynamic>>()
          .map(CoverageBucketItem.fromJson)
          .toList(),
      scenarioChecks: rawScenarios
          .whereType<Map<String, dynamic>>()
          .map(CoverageScenarioItem.fromJson)
          .toList(),
    );
  }
}

class AdminFeedbackItem {
  const AdminFeedbackItem({
    required this.id,
    required this.messageId,
    required this.userId,
    required this.rating,
    this.comment,
    this.messageContent,
    this.messageMode,
    this.messageStatus,
    this.messageModel,
    this.citationsVerified,
    this.createdAt,
  });

  final String id;
  final String messageId;
  final String userId;
  final int rating;
  final String? comment;
  final String? messageContent;
  final String? messageMode;
  final String? messageStatus;
  final String? messageModel;
  final bool? citationsVerified;
  final DateTime? createdAt;

  factory AdminFeedbackItem.fromJson(Map<String, dynamic> json) {
    final msg = json['messages'] as Map<String, dynamic>?;
    return AdminFeedbackItem(
      id: (json['id'] as String?) ?? '',
      messageId: (json['message_id'] as String?) ?? '',
      userId: (json['user_id'] as String?) ?? '',
      rating: (json['rating'] as num?)?.toInt() ?? 1,
      comment: json['comment'] as String?,
      messageContent: msg?['content'] as String?,
      messageMode: msg?['mode'] as String?,
      messageStatus: msg?['status'] as String?,
      messageModel: msg?['model'] as String?,
      citationsVerified: msg?['citations_verified'] as bool?,
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
    );
  }
}
