import type { Request, Response } from 'express';
import type { z } from 'zod';
import type { AppEnv } from '../config/env.js';
import { buildRunResultsCsv, buildRunsSummaryCsv } from '../evaluation/export.js';
import { type EvalResultRecord, summarizeEvalRun } from '../evaluation/metrics.js';
import { type EvalRunRow, executeAndPersistEvalRun } from '../evaluation/runner.js';
import { getAuthContext } from '../middleware/auth.js';
import { type EmbeddingProvider, GeminiEmbeddingProvider } from '../rag/embeddings.js';
import { type AnswerProvider, GeminiAnswerProvider } from '../rag/llm.js';
import { Retriever } from '../rag/retriever.js';
import type {
  createEvalQuestionSchema,
  createEvalRunSchema,
  createEvalScoreSchema,
  idParamSchema,
  importEvalQuestionsSchema,
  listEvalQuestionsQuerySchema,
  updateEvalResultSchema,
} from '../schemas/api.js';
import type { RetrieverLike } from '../services/groundedChat.js';
import type { SupabaseClientFactory } from '../services/supabase.js';
import { mapSupabaseError, notFound } from '../utils/errors.js';

type IdParams = z.infer<typeof idParamSchema>;
type ListQuestionsQuery = z.infer<typeof listEvalQuestionsQuerySchema>;
type CreateQuestionBody = z.infer<typeof createEvalQuestionSchema>;
type ImportQuestionsBody = z.infer<typeof importEvalQuestionsSchema>;
type CreateRunBody = z.infer<typeof createEvalRunSchema>;
type CreateScoreBody = z.infer<typeof createEvalScoreSchema>;
type UpdateResultBody = z.infer<typeof updateEvalResultSchema>;

export interface AdminEvaluationDeps {
  embedder?: EmbeddingProvider;
  answerProvider?: AnswerProvider;
  retriever?: RetrieverLike;
}

export function createAdminEvaluationController(
  env: AppEnv,
  supabaseFactory: SupabaseClientFactory,
  deps: AdminEvaluationDeps = {}
) {
  return {
    async listQuestions(req: Request, res: Response): Promise<void> {
      const query = req.validatedQuery as ListQuestionsQuery;
      const adminClient = supabaseFactory.createAdminClient();

      let dbQuery = adminClient
        .from('eval_questions')
        .select(
          'id, category, product, version, symptom, question_text, expected_checks, expected_source, is_unsupported, split, created_by, created_at, updated_at'
        )
        .order('created_at', { ascending: true })
        .limit(500);

      if (query.split) {
        dbQuery = dbQuery.eq('split', query.split);
      }
      if (query.category) {
        dbQuery = dbQuery.eq('category', query.category);
      }

      const { data, error } = await dbQuery;
      if (error) {
        throw mapSupabaseError(error);
      }

      res.status(200).json({ questions: data ?? [] });
    },

    async createQuestion(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const body = req.validatedBody as CreateQuestionBody;
      const adminClient = supabaseFactory.createAdminClient();

      const { data, error } = await adminClient
        .from('eval_questions')
        .insert({
          category: body.category,
          product: body.product,
          version: body.version,
          symptom: body.symptom,
          question_text: body.questionText,
          expected_checks: body.expectedChecks,
          expected_source: body.expectedSource ?? null,
          is_unsupported: body.isUnsupported,
          split: body.split,
          created_by: auth.userId,
        })
        .select(
          'id, category, product, version, symptom, question_text, expected_checks, expected_source, is_unsupported, split, created_by, created_at, updated_at'
        )
        .single();

      if (error || !data) {
        throw mapSupabaseError(error ?? { message: 'Failed to create evaluation question' });
      }

      res.status(201).json({ question: data });
    },

    async importQuestions(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const body = req.validatedBody as ImportQuestionsBody;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: existingRows, error: existingErr } = await adminClient
        .from('eval_questions')
        .select('id, question_text, split');

      if (existingErr) {
        throw mapSupabaseError(existingErr);
      }

      const seenKeys = new Set(
        ((existingRows ?? []) as Array<{ question_text: string; split: string }>).map(
          (r) => `${r.split}::${r.question_text.trim().toLowerCase()}`
        )
      );

      const toInsert: Array<Record<string, unknown>> = [];
      let skippedCount = 0;

      for (const q of body.questions) {
        const key = `${q.split}::${q.questionText.trim().toLowerCase()}`;
        if (seenKeys.has(key)) {
          skippedCount += 1;
          continue;
        }
        seenKeys.add(key);
        toInsert.push({
          category: q.category,
          product: q.product,
          version: q.version,
          symptom: q.symptom,
          question_text: q.questionText,
          expected_checks: q.expectedChecks,
          expected_source: q.expectedSource ?? null,
          is_unsupported: q.isUnsupported,
          split: q.split,
          created_by: auth.userId,
        });
      }

      let importedRows: unknown[] = [];
      if (toInsert.length > 0) {
        const { data: inserted, error: insertErr } = await adminClient
          .from('eval_questions')
          .insert(toInsert)
          .select(
            'id, category, product, version, symptom, question_text, expected_checks, expected_source, is_unsupported, split, created_by, created_at, updated_at'
          );

        if (insertErr) {
          throw mapSupabaseError(insertErr);
        }
        importedRows = inserted ?? [];
      }

      res.status(201).json({
        importedCount: importedRows.length,
        skippedCount,
        questions: importedRows,
      });
    },

    async listRuns(_req: Request, res: Response): Promise<void> {
      const adminClient = supabaseFactory.createAdminClient();

      const { data: runsData, error: runsError } = await adminClient
        .from('eval_runs')
        .select(
          'id, name, mode, chat_model, embed_model, settings_json, status, created_by, created_at, completed_at'
        )
        .order('created_at', { ascending: false })
        .limit(100);

      if (runsError) {
        throw mapSupabaseError(runsError);
      }

      const runs = (runsData ?? []) as Array<EvalRunRow & { created_by?: string | null }>;
      if (runs.length === 0) {
        res.status(200).json({ runs: [] });
        return;
      }

      const runIds = runs.map((r) => r.id);
      const { data: resultsData, error: resultsError } = await adminClient
        .from('eval_results')
        .select(
          'run_id, status, latency_ms, hit_at_k, mrr, citation_support_rate, refusal_correct, failure_label, eval_questions(is_unsupported), eval_scores(reviewer_id, correctness, clarity, is_ai_judge)'
        )
        .in('run_id', runIds)
        .limit(5000);

      if (resultsError) {
        throw mapSupabaseError(resultsError);
      }

      const resultsByRunId = new Map<string, EvalResultRecord[]>();
      for (const row of (resultsData ?? []) as Array<EvalResultRecord & { run_id: string }>) {
        const list = resultsByRunId.get(row.run_id) ?? [];
        list.push(row);
        resultsByRunId.set(row.run_id, list);
      }

      const enriched = runs.map((run) => ({
        ...run,
        summary: summarizeEvalRun(resultsByRunId.get(run.id) ?? []),
      }));

      res.status(200).json({ runs: enriched });
    },

    async createRun(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const body = req.validatedBody as CreateRunBody;
      const adminClient = supabaseFactory.createAdminClient();

      const { data, error } = await adminClient
        .from('eval_runs')
        .insert({
          name: body.name,
          mode: body.mode,
          chat_model: body.chatModel ?? env.GEMINI_CHAT_MODEL,
          embed_model:
            body.embedModel === undefined
              ? body.mode === 'llm_only' || body.mode === 'keyword'
                ? null
                : env.GEMINI_EMBED_MODEL
              : body.embedModel,
          settings_json: body.settingsJson,
          status: 'running',
          created_by: auth.userId,
        })
        .select(
          'id, name, mode, chat_model, embed_model, settings_json, status, created_by, created_at, completed_at'
        )
        .single();

      if (error || !data) {
        throw mapSupabaseError(error ?? { message: 'Failed to create evaluation run' });
      }

      res.status(202).json({ run: data });
    },

    async executeRun(req: Request, res: Response): Promise<void> {
      const { id } = req.validatedParams as IdParams;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: run, error: runErr } = await adminClient
        .from('eval_runs')
        .select(
          'id, name, mode, chat_model, embed_model, settings_json, status, created_at, completed_at'
        )
        .eq('id', id)
        .maybeSingle();

      if (runErr) {
        throw mapSupabaseError(runErr);
      }
      if (!run) {
        throw notFound('Evaluation run not found');
      }

      const embedder = deps.embedder ?? new GeminiEmbeddingProvider(env);
      const answerProvider = deps.answerProvider ?? new GeminiAnswerProvider(env);
      const retriever =
        deps.retriever ??
        new Retriever({
          env,
          client: adminClient,
          embedder,
        });

      const execution = await executeAndPersistEvalRun({
        env,
        adminClient,
        run: run as EvalRunRow,
        answerProvider,
        retriever,
      });

      res.status(200).json(execution);
    },

    async listRunResults(req: Request, res: Response): Promise<void> {
      const { id } = req.validatedParams as IdParams;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: run, error: runError } = await adminClient
        .from('eval_runs')
        .select(
          'id, name, mode, chat_model, embed_model, settings_json, status, created_at, completed_at'
        )
        .eq('id', id)
        .maybeSingle();

      if (runError) {
        throw mapSupabaseError(runError);
      }
      if (!run) {
        throw notFound('Evaluation run not found');
      }

      const { data: results, error: resultsError } = await adminClient
        .from('eval_results')
        .select(
          'id, run_id, question_id, answer, status, retrieved_chunk_ids, latency_ms, hit_at_k, mrr, citation_support_rate, refusal_correct, failure_label, created_at, eval_questions(category, product, version, question_text, is_unsupported, split), eval_scores(id, reviewer_id, correctness, clarity, notes, is_ai_judge, created_at)'
        )
        .eq('run_id', id)
        .order('created_at', { ascending: true });

      if (resultsError) {
        throw mapSupabaseError(resultsError);
      }

      const rows = (results ?? []) as EvalResultRecord[];
      res.status(200).json({
        run,
        results: rows,
        summary: summarizeEvalRun(rows),
      });
    },

    async updateResultFailure(req: Request, res: Response): Promise<void> {
      const { id: resultId } = req.validatedParams as IdParams;
      const body = req.validatedBody as UpdateResultBody;
      const adminClient = supabaseFactory.createAdminClient();

      const { data, error } = await adminClient
        .from('eval_results')
        .update({ failure_label: body.failureLabel })
        .eq('id', resultId)
        .select(
          'id, run_id, question_id, answer, status, retrieved_chunk_ids, latency_ms, hit_at_k, mrr, citation_support_rate, refusal_correct, failure_label, created_at'
        )
        .maybeSingle();

      if (error) {
        throw mapSupabaseError(error);
      }
      if (!data) {
        throw notFound('Evaluation result not found');
      }

      res.status(200).json({ result: data });
    },

    async submitResultScore(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const { id: resultId } = req.validatedParams as IdParams;
      const body = req.validatedBody as CreateScoreBody;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: resultRow, error: lookupError } = await adminClient
        .from('eval_results')
        .select('id')
        .eq('id', resultId)
        .maybeSingle();

      if (lookupError) {
        throw mapSupabaseError(lookupError);
      }
      if (!resultRow) {
        throw notFound('Evaluation result not found');
      }

      const { data: score, error: scoreError } = await adminClient
        .from('eval_scores')
        .upsert(
          {
            result_id: resultId,
            reviewer_id: auth.userId,
            correctness: body.correctness,
            clarity: body.clarity,
            notes: body.notes ?? null,
            is_ai_judge: false,
          },
          { onConflict: 'result_id,reviewer_id,is_ai_judge' }
        )
        .select(
          'id, result_id, reviewer_id, correctness, clarity, notes, is_ai_judge, created_at, updated_at'
        )
        .single();

      if (scoreError || !score) {
        throw mapSupabaseError(scoreError ?? { message: 'Failed to save evaluation score' });
      }

      res.status(200).json({ score });
    },

    async exportRunCsv(req: Request, res: Response): Promise<void> {
      const { id } = req.validatedParams as IdParams;
      const adminClient = supabaseFactory.createAdminClient();

      const { data: run, error: runError } = await adminClient
        .from('eval_runs')
        .select(
          'id, name, mode, chat_model, embed_model, settings_json, status, created_at, completed_at'
        )
        .eq('id', id)
        .maybeSingle();

      if (runError) {
        throw mapSupabaseError(runError);
      }
      if (!run) {
        throw notFound('Evaluation run not found');
      }

      const { data: results, error: resultsError } = await adminClient
        .from('eval_results')
        .select(
          'id, question_id, status, latency_ms, hit_at_k, mrr, citation_support_rate, refusal_correct, failure_label, eval_questions(category, product, version, question_text, is_unsupported, split), eval_scores(correctness, clarity, is_ai_judge)'
        )
        .eq('run_id', id)
        .order('created_at', { ascending: true });

      if (resultsError) {
        throw mapSupabaseError(resultsError);
      }

      const csv = buildRunResultsCsv(
        run as EvalRunRow,
        (results ?? []) as Parameters<typeof buildRunResultsCsv>[1]
      );
      const safeFileId = String(run.id).replace(/[^a-zA-Z0-9_-]/g, '');
      res.setHeader('Content-Type', 'text/csv; charset=utf-8');
      res.setHeader('Content-Disposition', `attachment; filename="eval-run-${safeFileId}.csv"`);
      res.status(200).send(csv);
    },

    async exportSummaryCsv(_req: Request, res: Response): Promise<void> {
      const adminClient = supabaseFactory.createAdminClient();

      const { data: runsData, error: runsError } = await adminClient
        .from('eval_runs')
        .select(
          'id, name, mode, chat_model, embed_model, settings_json, status, created_at, completed_at'
        )
        .order('created_at', { ascending: false });

      if (runsError) {
        throw mapSupabaseError(runsError);
      }

      const runs = (runsData ?? []) as EvalRunRow[];
      const runIds = runs.map((r) => r.id);
      const resultsByRunId = new Map<string, EvalResultRecord[]>();

      if (runIds.length > 0) {
        const { data: resultsData, error: resultsError } = await adminClient
          .from('eval_results')
          .select(
            'run_id, status, latency_ms, hit_at_k, mrr, citation_support_rate, refusal_correct, failure_label, eval_questions(is_unsupported), eval_scores(reviewer_id, correctness, clarity, is_ai_judge)'
          )
          .in('run_id', runIds);

        if (resultsError) {
          throw mapSupabaseError(resultsError);
        }

        for (const row of (resultsData ?? []) as Array<EvalResultRecord & { run_id: string }>) {
          const list = resultsByRunId.get(row.run_id) ?? [];
          list.push(row);
          resultsByRunId.set(row.run_id, list);
        }
      }

      const csv = buildRunsSummaryCsv(
        runs.map((run) => ({
          run,
          summary: summarizeEvalRun(resultsByRunId.get(run.id) ?? []),
        }))
      );
      res.setHeader('Content-Type', 'text/csv; charset=utf-8');
      res.setHeader('Content-Disposition', 'attachment; filename="eval-comparison-summary.csv"');
      res.status(200).send(csv);
    },
  };
}
