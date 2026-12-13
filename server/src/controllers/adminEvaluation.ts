import type { Request, Response } from 'express';
import type { z } from 'zod';
import type { AppEnv } from '../config/env.js';
import { getAuthContext } from '../middleware/auth.js';
import type {
  createEvalQuestionSchema,
  createEvalRunSchema,
  createEvalScoreSchema,
  idParamSchema,
  listEvalQuestionsQuerySchema,
} from '../schemas/api.js';
import type { SupabaseClientFactory } from '../services/supabase.js';
import { toCsv } from '../utils/csv.js';
import { mapSupabaseError, notFound } from '../utils/errors.js';

type IdParams = z.infer<typeof idParamSchema>;
type ListQuestionsQuery = z.infer<typeof listEvalQuestionsQuerySchema>;
type CreateQuestionBody = z.infer<typeof createEvalQuestionSchema>;
type CreateRunBody = z.infer<typeof createEvalRunSchema>;
type CreateScoreBody = z.infer<typeof createEvalScoreSchema>;

export function createAdminEvaluationController(
  env: AppEnv,
  supabaseFactory: SupabaseClientFactory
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
        .order('created_at', { ascending: true });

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

    async listRuns(_req: Request, res: Response): Promise<void> {
      const adminClient = supabaseFactory.createAdminClient();

      const { data, error } = await adminClient
        .from('eval_runs')
        .select(
          'id, name, mode, chat_model, embed_model, settings_json, status, created_by, created_at, completed_at'
        )
        .order('created_at', { ascending: false });

      if (error) {
        throw mapSupabaseError(error);
      }

      res.status(200).json({ runs: data ?? [] });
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

      res.status(200).json({ run, results: results ?? [] });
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
        .select('id, name, mode, chat_model, embed_model, created_at')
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
          'id, question_id, status, latency_ms, hit_at_k, mrr, citation_support_rate, refusal_correct, failure_label, eval_questions(category, product, version, question_text), eval_scores(correctness, clarity, is_ai_judge)'
        )
        .eq('run_id', id)
        .order('created_at', { ascending: true });

      if (resultsError) {
        throw mapSupabaseError(resultsError);
      }

      const headers = [
        'run_id',
        'run_name',
        'mode',
        'chat_model',
        'embed_model',
        'result_id',
        'question_id',
        'category',
        'product',
        'version',
        'question_text',
        'status',
        'latency_ms',
        'hit_at_k',
        'mrr',
        'citation_support_rate',
        'refusal_correct',
        'failure_label',
        'human_correctness_avg',
        'human_clarity_avg',
      ];

      const rows = (results ?? []).map((row) => {
        const q = (
          Array.isArray(row.eval_questions) ? row.eval_questions[0] : row.eval_questions
        ) as
          | {
              category?: string;
              product?: string;
              version?: string;
              question_text?: string;
            }
          | null
          | undefined;

        const scores = (Array.isArray(row.eval_scores) ? row.eval_scores : []) as Array<{
          correctness: number;
          clarity: number;
          is_ai_judge: boolean;
        }>;
        const humanScores = scores.filter((s) => !s.is_ai_judge);
        const avgCorrectness =
          humanScores.length > 0
            ? (humanScores.reduce((acc, s) => acc + s.correctness, 0) / humanScores.length).toFixed(
                2
              )
            : '';
        const avgClarity =
          humanScores.length > 0
            ? (humanScores.reduce((acc, s) => acc + s.clarity, 0) / humanScores.length).toFixed(2)
            : '';

        return [
          run.id,
          run.name,
          run.mode,
          run.chat_model,
          run.embed_model ?? '',
          row.id,
          row.question_id,
          q?.category ?? '',
          q?.product ?? '',
          q?.version ?? '',
          q?.question_text ?? '',
          row.status,
          row.latency_ms,
          row.hit_at_k ?? '',
          row.mrr ?? '',
          row.citation_support_rate ?? '',
          row.refusal_correct ?? '',
          row.failure_label ?? '',
          avgCorrectness,
          avgClarity,
        ];
      });

      const csv = toCsv(headers, rows);
      const safeFileId = String(run.id).replace(/[^a-zA-Z0-9_-]/g, '');
      res.setHeader('Content-Type', 'text/csv; charset=utf-8');
      res.setHeader('Content-Disposition', `attachment; filename="eval-run-${safeFileId}.csv"`);
      res.status(200).send(csv);
    },
  };
}
