import { Router, type RequestHandler } from 'express';
import multer from 'multer';
import type { AppEnv } from '../config/env.js';
import { openApiSpec } from '../config/openapi.js';
import { createAdminDocumentsController } from '../controllers/adminDocuments.js';
import { createAdminEvaluationController } from '../controllers/adminEvaluation.js';
import { createChatController } from '../controllers/chat.js';
import { createAiCapacity } from '../middleware/aiCapacity.js';
import { getChunkById } from '../controllers/chunks.js';
import {
  deleteConversation,
  listConversationMessages,
  listConversations,
  updateConversation,
} from '../controllers/conversations.js';
import { createAdminFeedbackController, submitMessageFeedback } from '../controllers/feedback.js';
import { createHealthController } from '../controllers/health.js';
import { createLogsController } from '../controllers/logs.js';
import { createMeController } from '../controllers/me.js';
import { MAX_LOG_FILE_BYTES } from '../logs/validation.js';
import { createRequireAuth, requireRole } from '../middleware/auth.js';
import { createPerUserRateLimiter, type RateLimitConfig } from '../middleware/rateLimit.js';
import { validateBody, validateParams, validateQuery } from '../middleware/validate.js';
import type { EmbeddingProvider } from '../rag/embeddings.js';
import type { AnswerProvider } from '../rag/llm.js';
import {
  analyzeLogsSchema,
  chatRequestSchema,
  createDocumentSchema,
  createEvalQuestionSchema,
  createEvalRunSchema,
  createEvalScoreSchema,
  feedbackRequestSchema,
  idParamSchema,
  importEvalQuestionsSchema,
  importUrlDocumentSchema,
  listConversationsQuerySchema,
  listDocumentChunksQuerySchema,
  listDocumentsQuerySchema,
  listEvalQuestionsQuerySchema,
  listFeedbackQuerySchema,
  listIngestionJobsQuerySchema,
  troubleshootLogsSchema,
  updateConversationSchema,
  updateDocumentSchema,
  updateEvalResultSchema,
  uploadDocumentFieldsSchema,
  uploadLogFieldsSchema,
} from '../schemas/api.js';
import type { ChatResponder } from '../services/chat.js';
import type { RetrieverLike } from '../services/groundedChat.js';
import type { LogAnalyzerService } from '../services/logs.js';
import type { SupabaseClientFactory } from '../services/supabase.js';

export interface V1RouterDependencies {
  env: AppEnv;
  supabaseFactory: SupabaseClientFactory;
  chatResponder: ChatResponder;
  logAnalyzer: LogAnalyzerService;
  embedder?: EmbeddingProvider;
  answerProvider?: AnswerProvider;
  retriever?: RetrieverLike;
  rateLimits: {
    api: RateLimitConfig;
    chat: RateLimitConfig;
  };
}

export function createV1Router(deps: V1RouterDependencies): Router {
  const router = Router();
  const requireAuth = createRequireAuth(deps.supabaseFactory);
  const requireAdmin = requireRole('admin');
  const apiRateLimiter = createPerUserRateLimiter(deps.rateLimits.api);
  const chatRateLimiter = createPerUserRateLimiter(deps.rateLimits.chat);
  const admitAi = createAiCapacity(deps.env.AI_MAX_ACTIVE);
  const upload = multer({
    storage: multer.memoryStorage(),
    limits: {
      fileSize: deps.env.MAX_UPLOAD_MB * 1024 * 1024,
      files: 1,
    },
  });
  const logUpload = multer({
    storage: multer.memoryStorage(),
    limits: {
      fileSize: MAX_LOG_FILE_BYTES,
      files: 1,
    },
  });

  const healthController = createHealthController();
  const meController = createMeController(deps.env);
  const chatController = createChatController(deps.env, deps.chatResponder);
  const adminDocs = createAdminDocumentsController(deps.env, deps.supabaseFactory, deps.embedder);
  const adminEval = createAdminEvaluationController(deps.env, deps.supabaseFactory, {
    ...(deps.embedder !== undefined ? { embedder: deps.embedder } : {}),
    ...(deps.answerProvider !== undefined ? { answerProvider: deps.answerProvider } : {}),
    ...(deps.retriever !== undefined ? { retriever: deps.retriever } : {}),
  });
  const adminFeedback = createAdminFeedbackController(deps.supabaseFactory);
  const logsController = createLogsController(deps.env, deps.logAnalyzer);

  // Public routes
  router.get('/health', healthController);
  router.get('/openapi.json', (_req, res) => {
    res.status(200).json(openApiSpec);
  });

  // Authenticated user routes (user-scoped Supabase client enforces RLS)
  router.use(requireAuth, apiRateLimiter, (_req, res, next) => {
    res.setHeader('Cache-Control', 'no-store');
    next();
  });

  router.get('/me', meController);

  router.post('/chat', chatRateLimiter, validateBody(chatRequestSchema), admitAi(chatController));

  router.get('/conversations', validateQuery(listConversationsQuerySchema), listConversations);
  router.patch(
    '/conversations/:id',
    validateParams(idParamSchema),
    validateBody(updateConversationSchema),
    updateConversation
  );
  const forgetRecentAnswer: RequestHandler = (req, _res, next) => {
    if (req.auth) deps.chatResponder.forgetRecentAnswer?.(req.auth.userId);
    next();
  };
  router.delete(
    '/conversations/:id',
    validateParams(idParamSchema),
    forgetRecentAnswer,
    deleteConversation
  );
  router.get(
    '/conversations/:id/messages',
    validateParams(idParamSchema),
    listConversationMessages
  );

  router.post(
    '/messages/:id/feedback',
    validateParams(idParamSchema),
    validateBody(feedbackRequestSchema),
    forgetRecentAnswer,
    submitMessageFeedback
  );

  router.get('/chunks/:id', validateParams(idParamSchema), getChunkById);

  router.post(
    '/logs/analyze',
    chatRateLimiter,
    validateBody(analyzeLogsSchema),
    logsController.analyze
  );
  router.post(
    '/logs/upload',
    chatRateLimiter,
    logUpload.single('file'),
    validateBody(uploadLogFieldsSchema),
    logsController.upload
  );
  router.post(
    '/logs/troubleshoot',
    chatRateLimiter,
    validateBody(troubleshootLogsSchema),
    admitAi(logsController.troubleshoot)
  );

  // Admin routes (role guard + secret-key admin client)
  const adminRouter = Router();
  adminRouter.use(requireAdmin);

  adminRouter.get('/documents', validateQuery(listDocumentsQuerySchema), adminDocs.listDocuments);
  adminRouter.post('/documents', validateBody(createDocumentSchema), adminDocs.createDocument);
  adminRouter.post(
    '/documents/upload',
    upload.single('file'),
    validateBody(uploadDocumentFieldsSchema),
    adminDocs.uploadDocument
  );
  adminRouter.post(
    '/documents/import-url',
    validateBody(importUrlDocumentSchema),
    adminDocs.importUrlDocument
  );
  adminRouter.patch(
    '/documents/:id',
    validateParams(idParamSchema),
    validateBody(updateDocumentSchema),
    adminDocs.updateDocument
  );
  adminRouter.delete('/documents/:id', validateParams(idParamSchema), adminDocs.deleteDocument);
  adminRouter.post(
    '/documents/:id/reindex',
    validateParams(idParamSchema),
    adminDocs.reindexDocument
  );
  adminRouter.get(
    '/documents/:id/chunks',
    validateParams(idParamSchema),
    validateQuery(listDocumentChunksQuerySchema),
    adminDocs.listDocumentChunks
  );
  adminRouter.get(
    '/ingestion-jobs',
    validateQuery(listIngestionJobsQuerySchema),
    adminDocs.listIngestionJobs
  );
  adminRouter.post(
    '/ingestion-jobs/:id/resume',
    validateParams(idParamSchema),
    adminDocs.resumeIngestionJob
  );
  adminRouter.get('/coverage', adminDocs.getCoverage);
  adminRouter.get('/feedback', validateQuery(listFeedbackQuerySchema), adminFeedback.listFeedback);

  adminRouter.get(
    '/evaluation/questions',
    validateQuery(listEvalQuestionsQuerySchema),
    adminEval.listQuestions
  );
  adminRouter.post(
    '/evaluation/questions',
    validateBody(createEvalQuestionSchema),
    adminEval.createQuestion
  );
  adminRouter.post(
    '/evaluation/questions/import',
    validateBody(importEvalQuestionsSchema),
    adminEval.importQuestions
  );
  adminRouter.get('/evaluation/runs', adminEval.listRuns);
  adminRouter.get('/evaluation/runs/export-summary', adminEval.exportSummaryCsv);
  adminRouter.post('/evaluation/runs', validateBody(createEvalRunSchema), adminEval.createRun);
  adminRouter.post(
    '/evaluation/runs/:id/execute',
    validateParams(idParamSchema),
    adminEval.executeRun
  );
  adminRouter.get(
    '/evaluation/runs/:id/results',
    validateParams(idParamSchema),
    adminEval.listRunResults
  );
  adminRouter.patch(
    '/evaluation/results/:id',
    validateParams(idParamSchema),
    validateBody(updateEvalResultSchema),
    adminEval.updateResultFailure
  );
  adminRouter.post(
    '/evaluation/results/:id/scores',
    validateParams(idParamSchema),
    validateBody(createEvalScoreSchema),
    adminEval.submitResultScore
  );
  adminRouter.get(
    '/evaluation/runs/:id/export',
    validateParams(idParamSchema),
    adminEval.exportRunCsv
  );

  router.use('/admin', adminRouter);

  return router;
}
