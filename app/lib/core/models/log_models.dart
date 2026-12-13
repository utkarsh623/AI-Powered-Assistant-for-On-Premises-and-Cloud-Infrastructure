import 'package:infra_assist/core/models/api_models.dart';

class LogRedactionBreakdown {
  const LogRedactionBreakdown({
    required this.passwords,
    required this.keysAndTokens,
    required this.emails,
    required this.ips,
    required this.hostnames,
  });

  final int passwords;
  final int keysAndTokens;
  final int emails;
  final int ips;
  final int hostnames;

  factory LogRedactionBreakdown.fromJson(Map<String, dynamic> json) {
    return LogRedactionBreakdown(
      passwords: (json['passwords'] as num?)?.toInt() ?? 0,
      keysAndTokens: (json['keysAndTokens'] as num?)?.toInt() ?? 0,
      emails: (json['emails'] as num?)?.toInt() ?? 0,
      ips: (json['ips'] as num?)?.toInt() ?? 0,
      hostnames: (json['hostnames'] as num?)?.toInt() ?? 0,
    );
  }
}

class ExtractedLogSignals {
  const ExtractedLogSignals({
    required this.timestamps,
    required this.levels,
    required this.errorCodes,
    required this.eventIds,
    required this.nearbyLines,
    required this.totalLines,
  });

  final List<String> timestamps;
  final List<String> levels;
  final List<String> errorCodes;
  final List<String> eventIds;
  final List<String> nearbyLines;
  final int totalLines;

  factory ExtractedLogSignals.fromJson(Map<String, dynamic> json) {
    List<String> strList(String key) {
      return ((json[key] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList();
    }

    return ExtractedLogSignals(
      timestamps: strList('timestamps'),
      levels: strList('levels'),
      errorCodes: strList('errorCodes'),
      eventIds: strList('eventIds'),
      nearbyLines: strList('nearbyLines'),
      totalLines: (json['totalLines'] as num?)?.toInt() ?? 0,
    );
  }
}

class LogAnalyzeResult {
  const LogAnalyzeResult({
    required this.filename,
    required this.redactedText,
    required this.extractedSignals,
    required this.redactionCount,
    required this.redactionBreakdown,
    required this.suggestedQuery,
    required this.rawDeleted,
    required this.externalCallMade,
  });

  final String filename;
  final String redactedText;
  final ExtractedLogSignals extractedSignals;
  final int redactionCount;
  final LogRedactionBreakdown redactionBreakdown;
  final String suggestedQuery;
  final bool rawDeleted;
  final bool externalCallMade;

  factory LogAnalyzeResult.fromJson(Map<String, dynamic> json) {
    return LogAnalyzeResult(
      filename: (json['filename'] as String?) ?? 'synthetic.log',
      redactedText: (json['redactedText'] as String?) ?? '',
      extractedSignals: ExtractedLogSignals.fromJson(
        (json['extractedSignals'] as Map<String, dynamic>?) ??
            const <String, dynamic>{},
      ),
      redactionCount: (json['redactionCount'] as num?)?.toInt() ?? 0,
      redactionBreakdown: LogRedactionBreakdown.fromJson(
        (json['redactionBreakdown'] as Map<String, dynamic>?) ??
            const <String, dynamic>{},
      ),
      suggestedQuery: (json['suggestedQuery'] as String?) ?? '',
      rawDeleted: (json['rawDeleted'] as bool?) ?? true,
      externalCallMade: (json['externalCallMade'] as bool?) ?? false,
    );
  }
}

class LogTroubleshootResult {
  const LogTroubleshootResult({
    required this.filename,
    required this.sanitizedLogUsed,
    required this.status,
    required this.answer,
    required this.citations,
    required this.citationsVerified,
    required this.extractedSignals,
    required this.additionalRedactionCount,
    required this.rawDeleted,
    required this.externalCallMade,
  });

  final String filename;
  final String sanitizedLogUsed;
  final String status;
  final String answer;
  final List<CitationItem> citations;
  final bool citationsVerified;
  final ExtractedLogSignals extractedSignals;
  final int additionalRedactionCount;
  final bool rawDeleted;
  final bool externalCallMade;

  factory LogTroubleshootResult.fromJson(Map<String, dynamic> json) {
    final rawCitations = (json['citations'] as List<dynamic>?) ?? const [];
    return LogTroubleshootResult(
      filename: (json['filename'] as String?) ?? 'synthetic.log',
      sanitizedLogUsed: (json['sanitizedLogUsed'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'answered',
      answer: (json['answer'] as String?) ?? '',
      citations: rawCitations
          .whereType<Map<String, dynamic>>()
          .map(CitationItem.fromSseJson)
          .toList(),
      citationsVerified: (json['citationsVerified'] as bool?) ?? true,
      extractedSignals: ExtractedLogSignals.fromJson(
        (json['extractedSignals'] as Map<String, dynamic>?) ??
            const <String, dynamic>{},
      ),
      additionalRedactionCount:
          (json['additionalRedactionCount'] as num?)?.toInt() ?? 0,
      rawDeleted: (json['rawDeleted'] as bool?) ?? true,
      externalCallMade: (json['externalCallMade'] as bool?) ?? true,
    );
  }
}
