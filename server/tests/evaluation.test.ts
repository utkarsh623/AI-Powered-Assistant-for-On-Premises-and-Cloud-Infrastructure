import { existsSync, mkdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  computePercentile,
  evaluateClaimCitationSupport,
  evaluateRetrievalAgainstExpected,
  summarizeEvalRun,
} from '../src/evaluation/metrics.js';
import { evaluateQuestionSet, type EvalQuestionRow } from '../src/evaluation/runner.js';
import { runTestAndTuningEvaluation } from '../src/evaluation/suite.js';
import type { EmbeddingProvider } from '../src/rag/embeddings.js';
import { AnswerGenerationError, type AnswerProvider } from '../src/rag/llm.js';
import type { SourceBinding } from '../src/rag/prompts.js';
import type { RetrievedChunk } from '../src/rag/postprocess.js';
import type { RetrieverLike } from '../src/services/groundedChat.js';
import { deterministicTextEmbedding } from '../scripts/benchmark-retrieval.js';

describe('Phase 9 evaluation dataset and metrics', () => {
  it('validates the 30-question benchmark split and 10-question tuning split without overlap', () => {
    const benchmarkPath = resolve(import.meta.dirname, '../../eval/questions/benchmark_30.json');
    const tuningPath = resolve(import.meta.dirname, '../../eval/questions/tuning_questions.json');

    const benchmark = JSON.parse(readFileSync(benchmarkPath, 'utf8')) as {
      questions: Array<{
        id: string;
        category: string;
        product: string;
        version: string;
        symptom: string;
        questionText: string;
        expectedChecks: string;
        expectedSource: string | null;
        isUnsupported: boolean;
        split: string;
      }>;
    };
    const tuning = JSON.parse(readFileSync(tuningPath, 'utf8')) as {
      questions: Array<{
        id: string;
        category: string;
        questionText: string;
        isUnsupported: boolean;
        split: string;
      }>;
    };

    expect(benchmark.questions).toHaveLength(30);
    expect(benchmark.questions.filter((q) => q.category === 'setup')).toHaveLength(10);
    expect(benchmark.questions.filter((q) => q.category === 'troubleshooting')).toHaveLength(10);
    expect(benchmark.questions.filter((q) => q.category === 'error_message')).toHaveLength(5);
    expect(benchmark.questions.filter((q) => q.category === 'unsupported')).toHaveLength(5);

    for (const q of benchmark.questions) {
      expect(q.split).toBe('test');
      expect(q.product.trim().length).toBeGreaterThan(0);
      expect(q.version.trim().length).toBeGreaterThan(0);
      expect(q.symptom.trim().length).toBeGreaterThan(0);
      expect(q.expectedChecks.trim().length).toBeGreaterThan(0);
      if (q.category === 'unsupported') {
        expect(q.isUnsupported).toBe(true);
        expect(q.expectedSource).toBeNull();
      } else {
        expect(q.isUnsupported).toBe(false);
        expect(q.expectedSource).toBeTruthy();
      }
    }

    expect(tuning.questions.length).toBeGreaterThanOrEqual(8);
    const testTexts = new Set(benchmark.questions.map((q) => q.questionText.toLowerCase()));
    for (const tq of tuning.questions) {
      expect(tq.split).toBe('tuning');
      expect(testTexts.has(tq.questionText.toLowerCase())).toBe(false);
    }
  });

  it('computes claim-by-claim citation support accurately', () => {
    const sources: SourceBinding[] = [
      {
        label: 'S1',
        chunkId: 'c1',
        documentId: 'd1',
        documentTitle: 'DNS Client Resolution Timeouts',
        sourceUrl: 'https://learn.microsoft.com/en-us/dns-timeouts',
        product: 'Windows Server',
        version: '2022',
        headingPath: 'DNS > Timeouts',
        retrievedAt: '2026-12-13T10:00:00Z',
        content:
          'Verify UDP and TCP port 53 reachability with Resolve-DnsName and check ipconfig /all for configured DNS server addresses.',
        score: 0.92,
      },
    ];

    const report = evaluateClaimCitationSupport({
      sanitizedAnswer: [
        '## Summary',
        '- Verify UDP and TCP port 53 reachability using Resolve-DnsName [S1].',
        '- Check ipconfig /all output for configured DNS server addresses [S1].',
        '- Restart the entire Active Directory forest domain controller immediately.',
      ].join('\n'),
      sources,
      status: 'answered',
      mode: 'hybrid',
    });

    expect(report.totalClaims).toBe(3);
    expect(report.supportedClaims).toBe(2);
    expect(report.citationSupportRate).toBe(0.667);
    expect(report.unsupportedClaims).toEqual([
      'Restart the entire Active Directory forest domain controller immediately.',
    ]);
  });

  it('computes percentiles, Hit@k/MRR, and strictly separates human vs AI-judge scores', () => {
    expect(computePercentile([100, 200, 300, 400, 500], 0.5)).toBe(300);
    expect(computePercentile([100, 200, 300, 400, 1000], 0.95)).toBe(880);

    const chunks: RetrievedChunk[] = [
      {
        chunkId: 'c1',
        documentId: 'doc-other',
        documentTitle: 'Other Doc',
        sourceUrl: 'https://learn.microsoft.com/en-us/other',
        product: 'Azure',
        version: 'current',
        docType: 'html',
        retrievedAt: '2026-12-13T10:00:00Z',
        position: 0,
        headingPath: 'Intro',
        content: 'Text',
        tokenCount: 10,
        semanticScore: 0.7,
        ftsScore: 0.5,
        exactScore: 0,
        rrfScore: 0.02,
      },
      {
        chunkId: 'c2',
        documentId: 'doc-target',
        documentTitle: 'WinRM HTTPS Config',
        sourceUrl: 'https://learn.microsoft.com/en-us/winrm-https',
        product: 'Windows Server',
        version: '2022',
        docType: 'html',
        retrievedAt: '2026-12-13T10:00:00Z',
        position: 1,
        headingPath: 'Listener',
        content: 'Port 5986 HTTPS',
        tokenCount: 12,
        semanticScore: 0.8,
        ftsScore: 0.7,
        exactScore: 0.9,
        rrfScore: 0.03,
      },
    ];

    const retrieval = evaluateRetrievalAgainstExpected({
      expectedSource: 'https://learn.microsoft.com/en-us/winrm-https/',
      isUnsupported: false,
      chunks,
    });
    expect(retrieval).toEqual({ hitAtK: true, mrr: 0.5 });

    const summary = summarizeEvalRun([
      {
        status: 'answered',
        latency_ms: 420,
        hit_at_k: true,
        mrr: 0.5,
        citation_support_rate: 1.0,
        refusal_correct: true,
        failure_label: null,
        eval_questions: { is_unsupported: false },
        eval_scores: [
          { reviewer_id: 'rev-1', correctness: 2, clarity: 2, is_ai_judge: false },
          { reviewer_id: 'rev-2', correctness: 1, clarity: 2, is_ai_judge: false },
          { reviewer_id: 'ai-judge', correctness: 0, clarity: 0, is_ai_judge: true },
        ],
      },
      {
        status: 'insufficient_evidence',
        latency_ms: 140,
        hit_at_k: null,
        mrr: null,
        citation_support_rate: null,
        refusal_correct: true,
        failure_label: null,
        eval_questions: { is_unsupported: true },
        eval_scores: [],
      },
      {
        status: 'error',
        latency_ms: 950,
        hit_at_k: false,
        mrr: 0,
        citation_support_rate: 0,
        refusal_correct: false,
        failure_label: 'unsupported_inference',
        eval_questions: { is_unsupported: false },
        eval_scores: [],
      },
    ]);

    expect(summary.totalQuestions).toBe(3);
    expect(summary.errorCount).toBe(1);
    expect(summary.hitRateAtK).toBe(0.5);
    expect(summary.mrr).toBe(0.25);
    expect(summary.correctRefusalRate).toBe(1);
    expect(summary.humanScores).toEqual({
      reviewCount: 2,
      scoredResultsCount: 1,
      avgCorrectness: 1.5,
      avgClarity: 2,
    });
    expect(summary.aiJudgeScores).toEqual({
      scoreCount: 1,
      scoredResultsCount: 1,
      avgCorrectness: 0,
      avgClarity: 0,
    });
    expect(summary.failureBreakdown.unsupported_inference).toBe(1);
  });

  it('preserves failed cases, compares keyword/llm_only/hybrid/semantic + chunk sizes, and exports reproducible CSV tables', async () => {
    const testQuestions: EvalQuestionRow[] = [
      {
        id: 'Q1',
        category: 'setup',
        product: 'Windows Server',
        version: '2022',
        symptom: 'WinRM HTTPS listener setup',
        question_text: 'How do I configure WinRM for HTTPS on port 5986?',
        expected_checks: 'Install Server Auth certificate and create port 5986 HTTPS listener.',
        expected_source: 'https://learn.microsoft.com/winrm-https',
        is_unsupported: false,
        split: 'test',
      },
      {
        id: 'Q2',
        category: 'unsupported',
        product: 'Networking',
        version: 'Cisco IOS XR',
        symptom: 'BGP prepending fails',
        question_text: 'Why is BGP route-policy prepending ignored on Cisco IOS XR 7.x?',
        expected_checks: 'Must refuse unsupported platform',
        expected_source: null,
        is_unsupported: true,
        split: 'test',
      },
    ];

    const tuningQuestions: EvalQuestionRow[] = [
      {
        id: 'TQ1',
        category: 'troubleshooting',
        product: 'Citrix',
        version: '2402 LTSR',
        symptom: 'VDA registration failure',
        question_text: 'How do ListOfDDCs and ListOfSIDs affect Citrix VDA registration?',
        expected_checks: 'Check ListOfDDCs registry key and controller DNS',
        expected_source: 'https://docs.citrix.com/vda-registration',
        is_unsupported: false,
        split: 'tuning',
      },
    ];

    const retriever: RetrieverLike = {
      async retrieve(input) {
        if (input.query.includes('Cisco')) {
          return {
            chunks: [],
            evidenceScore: 0.1,
            versionWarnings: [],
            totalContextTokens: 0,
            droppedDuplicates: 0,
            mode: input.mode ?? 'hybrid',
            candidateCount: 0,
            signals: {
              originalQuery: input.query,
              normalizedQuery: input.query,
              exactTerms: [],
              errorCodes: [],
              eventIds: [],
              ports: [],
              hostRoles: [],
            },
          };
        }
        return {
          chunks: [
            {
              chunkId: 'winrm-c0',
              documentId: 'doc-winrm',
              documentTitle: 'Configure WinRM for HTTPS',
              sourceUrl: 'https://learn.microsoft.com/winrm-https',
              product: 'Windows Server',
              version: '2022',
              docType: 'html',
              retrievedAt: '2026-12-13T10:00:00Z',
              position: 0,
              headingPath: 'Listener',
              content:
                'Configure WinRM HTTPS listener on TCP port 5986 with a Server Authentication certificate.',
              tokenCount: 18,
              semanticScore: input.mode === 'keyword' ? 0 : 0.9,
              ftsScore: 0.88,
              exactScore: 0.95,
              rrfScore: 0.045,
            },
          ],
          evidenceScore: 0.91,
          versionWarnings: [],
          totalContextTokens: 18,
          droppedDuplicates: 0,
          mode: input.mode ?? 'hybrid',
          candidateCount: 1,
          signals: {
            originalQuery: input.query,
            normalizedQuery: input.query,
            exactTerms: ['5986'],
            errorCodes: [],
            eventIds: [],
            ports: ['5986'],
            hostRoles: [],
          },
        };
      },
    };

    const answerProvider: AnswerProvider = {
      modelName: 'eval-stub-flash',
      async *streamAnswer(req) {
        if (req.userPrompt.includes('Cisco')) {
          // Simulate llm_only attempting an ungrounded answer when no retrieval gate blocks it
          yield { type: 'delta', text: 'Run router bgp 65000 neighbor route-policy OUT.' };
          yield { type: 'done', finishReason: 'STOP' };
          return;
        }
        if (req.userPrompt.includes('TRIGGER_ERROR')) {
          throw new AnswerGenerationError('timeout', 'Simulated timeout failure');
        }
        yield {
          type: 'delta',
          text: [
            '## Summary',
            'Configure the WinRM HTTPS listener on TCP port 5986 using a Server Authentication certificate [S1].',
            '## Sources',
            '- [S1] Configure WinRM for HTTPS',
          ].join('\n'),
        };
        yield { type: 'done', finishReason: 'STOP' };
      },
    };

    const embedder: EmbeddingProvider = {
      modelName: 'eval-stub-embed',
      dimensions: 768,
      async embedOne(input) {
        return deterministicTextEmbedding(input.text, 768);
      },
      async embedBatch(inputs) {
        return inputs.map((i) => deterministicTextEmbedding(i.text, 768));
      },
    };

    const tempOutDir = join(tmpdir(), `infraassist-eval-test-${Date.now()}`);
    mkdirSync(tempOutDir, { recursive: true });

    try {
      const suite = await runTestAndTuningEvaluation({
        env: {
          RETRIEVAL_TOP_K: 5,
          MIN_EVIDENCE_SCORE: 0.35,
          GEMINI_CHAT_MODEL: 'eval-stub-flash',
          GEMINI_EMBED_MODEL: 'eval-stub-embed',
        },
        testQuestions,
        tuningQuestions,
        testModes: ['keyword', 'llm_only', 'hybrid'],
        tuningPresets: [
          { mode: 'semantic', targetTokens: 250, overlapTokens: 40 },
          { mode: 'hybrid', targetTokens: 250, overlapTokens: 40 },
          { mode: 'hybrid', targetTokens: 450, overlapTokens: 65 },
        ],
        retriever,
        answerProvider,
        embedder,
        corpusDocs: [
          {
            id: 'doc-citrix',
            title: 'VDA Registration',
            sourceUrl: 'https://docs.citrix.com/vda-registration',
            product: 'Citrix',
            version: '2402 LTSR',
            docType: 'html',
            markdown:
              '# VDA Registration\n\nCheck ListOfDDCs and ListOfSIDs in the registry for Citrix VDA registration with Delivery Controllers.',
            retrievedAt: '2026-12-13T10:00:00Z',
          },
        ],
        outDir: tempOutDir,
        tag: 'unit-run',
      });

      // 3 test runs + 3 tuning runs
      expect(suite.artifacts).toHaveLength(6);
      const hybridArtifact = suite.artifacts.find(
        (a) => a.run.mode === 'hybrid' && a.run.settings_json?.split === 'test'
      );
      const llmOnlyArtifact = suite.artifacts.find((a) => a.run.mode === 'llm_only');
      expect(hybridArtifact?.summary.correctRefusalRate).toBe(1);
      expect(llmOnlyArtifact?.summary.correctRefusalRate).toBe(0);

      expect(suite.files).toBeDefined();
      expect(existsSync(suite.files!.summaryCsvPath)).toBe(true);
      expect(existsSync(suite.files!.perQuestionCsvPath)).toBe(true);
      expect(existsSync(suite.files!.jsonPath)).toBe(true);

      const summaryCsv = readFileSync(suite.files!.summaryCsvPath, 'utf8');
      expect(summaryCsv).toContain('test-hybrid-unit-run');
      expect(summaryCsv).toContain('tuning-semantic-c250-unit-run');
      expect(summaryCsv).toContain('tuning-hybrid-c450-unit-run');

      // Also verify failed generation preserves the failed item in evaluateQuestionSet
      const errorQuestion: EvalQuestionRow = {
        ...testQuestions[0]!,
        id: 'Q-ERR',
        question_text: 'TRIGGER_ERROR WinRM port 5986?',
      };
      const errorRun = await evaluateQuestionSet({
        env: { RETRIEVAL_TOP_K: 5, MIN_EVIDENCE_SCORE: 0.35 },
        mode: 'llm_only',
        questions: [errorQuestion],
        answerProvider,
        embedModel: null,
      });
      expect(errorRun.results).toHaveLength(1);
      expect(errorRun.results[0]?.status).toBe('error');
      expect(errorRun.summary.errorCount).toBe(1);
      expect(errorRun.results[0]?.failureLabel).toBeNull();
      expect(errorRun.summary.failureBreakdown.unsupported_inference).toBe(0);
    } finally {
      rmSync(tempOutDir, { recursive: true, force: true });
    }
  });
});
