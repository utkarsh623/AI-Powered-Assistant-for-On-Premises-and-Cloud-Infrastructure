import { featureNotEnabled } from '../utils/errors.js';

export interface LogAnalyzeInput {
  userId: string;
  filename: string;
  content: string;
  productFilter?: string;
  versionFilter?: string;
}

export interface LogAnalyzeResult {
  redactedText: string;
  extractedSignals: {
    timestamps: string[];
    levels: string[];
    errorCodes: string[];
    eventIds: string[];
  };
  redactionCount: number;
}

export interface LogAnalyzerService {
  readonly isConfigured: boolean;
  analyze(input: LogAnalyzeInput): Promise<LogAnalyzeResult>;
}

export class UnconfiguredLogAnalyzerService implements LogAnalyzerService {
  public readonly isConfigured = false;

  public async analyze(): Promise<LogAnalyzeResult> {
    throw featureNotEnabled('Log redaction and analysis will be enabled in Phase 10.');
  }
}
