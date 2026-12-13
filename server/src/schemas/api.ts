import { z } from 'zod';

const uuidSchema = z.string().uuid('Must be a valid UUID');

export const idParamSchema = z.object({
  id: uuidSchema,
});

export const chatRequestSchema = z
  .object({
    question: z.string().trim().min(2).max(4000),
    conversationId: uuidSchema.optional(),
    productFilter: z.string().trim().min(1).max(100).optional(),
    versionFilter: z.string().trim().min(1).max(100).optional(),
    mode: z.enum(['rag', 'llm_only']).default('rag'),
  })
  .strict();

export const updateConversationSchema = z
  .object({
    title: z.string().trim().min(1).max(160),
  })
  .strict();

export const listConversationsQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(30),
  offset: z.coerce.number().int().min(0).default(0),
});

export const feedbackRequestSchema = z
  .object({
    rating: z.union([z.literal(-1), z.literal(1)]),
    comment: z.string().trim().max(1000).optional(),
  })
  .strict();

export const listFeedbackQuerySchema = z.object({
  rating: z.coerce
    .number()
    .int()
    .refine((v) => v === -1 || v === 1, 'rating filter must be -1 or 1')
    .optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
});

export const listDocumentsQuerySchema = z.object({
  status: z.enum(['pending', 'processing', 'ready', 'failed']).optional(),
  product: z.string().trim().min(1).max(100).optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
});

export const createDocumentSchema = z
  .object({
    title: z.string().trim().min(1).max(300),
    sourceUrl: z.string().trim().pipe(z.url()).optional(),
    product: z.string().trim().min(1).max(100),
    version: z.string().trim().min(1).max(100).default('unversioned'),
    docType: z.enum(['pdf', 'html', 'markdown']),
    contentHash: z
      .string()
      .trim()
      .regex(/^[a-fA-F0-9]{64}$/, 'contentHash must be a SHA-256 hex digest'),
    storagePath: z.string().trim().min(1).max(500).optional(),
  })
  .strict();

export const updateDocumentSchema = z
  .object({
    title: z.string().trim().min(1).max(300).optional(),
    sourceUrl: z.string().trim().pipe(z.url()).nullable().optional(),
    product: z.string().trim().min(1).max(100).optional(),
    version: z.string().trim().min(1).max(100).optional(),
  })
  .strict()
  .refine((data) => Object.keys(data).length > 0, {
    message: 'At least one updatable field must be provided',
  });

export const uploadDocumentFieldsSchema = z.object({
  title: z.string().trim().min(1).max(300).optional(),
  sourceUrl: z.string().trim().pipe(z.url()).optional(),
  product: z.string().trim().min(1).max(100),
  version: z.string().trim().min(1).max(100).default('unversioned'),
  forceReindex: z.coerce.boolean().default(false),
  targetTokens: z.coerce.number().int().min(100).max(1500).optional(),
  overlapTokens: z.coerce.number().int().min(0).max(400).optional(),
});

export const importUrlDocumentSchema = z
  .object({
    sourceUrl: z.string().trim().pipe(z.url()),
    title: z.string().trim().min(1).max(300).optional(),
    product: z.string().trim().min(1).max(100),
    version: z.string().trim().min(1).max(100).default('unversioned'),
    forceReindex: z.boolean().default(false),
    targetTokens: z.number().int().min(100).max(1500).optional(),
    overlapTokens: z.number().int().min(0).max(400).optional(),
  })
  .strict();

export const listDocumentChunksQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(200).default(50),
  offset: z.coerce.number().int().min(0).default(0),
});

export const listIngestionJobsQuerySchema = z.object({
  documentId: uuidSchema.optional(),
  status: z.enum(['queued', 'running', 'completed', 'failed']).optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
});

export const listEvalQuestionsQuerySchema = z.object({
  split: z.enum(['test', 'tuning']).optional(),
  category: z.enum(['setup', 'troubleshooting', 'error_message', 'unsupported']).optional(),
});

export const createEvalQuestionSchema = z
  .object({
    category: z.enum(['setup', 'troubleshooting', 'error_message', 'unsupported']),
    product: z.string().trim().min(1).max(100),
    version: z.string().trim().min(1).max(100).default('unversioned'),
    symptom: z.string().trim().min(2).max(1000),
    questionText: z.string().trim().min(5).max(2000),
    expectedChecks: z.string().trim().min(2).max(4000),
    expectedSource: z.string().trim().min(1).max(500).nullable().optional(),
    isUnsupported: z.boolean().default(false),
    split: z.enum(['test', 'tuning']).default('test'),
  })
  .strict();

export const importEvalQuestionsSchema = z
  .object({
    questions: z.array(createEvalQuestionSchema).min(1).max(100),
  })
  .strict();

export const createEvalRunSchema = z
  .object({
    name: z.string().trim().min(1).max(200),
    mode: z.enum(['keyword', 'semantic', 'hybrid', 'llm_only']),
    chatModel: z.string().trim().min(1).max(120).optional(),
    embedModel: z.string().trim().min(1).max(120).nullable().optional(),
    settingsJson: z.record(z.string(), z.unknown()).default({}),
  })
  .strict();

export const createEvalScoreSchema = z
  .object({
    correctness: z.number().int().min(0).max(2),
    clarity: z.number().int().min(0).max(2),
    notes: z.string().trim().max(2000).optional(),
  })
  .strict();

export const evalFailureLabelSchema = z.enum([
  'missing_source',
  'irrelevant_retrieval',
  'ambiguous_query',
  'outdated_document',
  'unsupported_inference',
  'unclear_instructions',
]);

export const updateEvalResultSchema = z
  .object({
    failureLabel: evalFailureLabelSchema.nullable(),
  })
  .strict();

export const analyzeLogsSchema = z
  .object({
    filename: z
      .string()
      .trim()
      .min(1)
      .max(255)
      .regex(/\.(log|txt)$/i, 'Only .log and .txt filenames are supported'),
    content: z.string().min(1).max(200000),
    productFilter: z.string().trim().min(1).max(100).optional(),
    versionFilter: z.string().trim().min(1).max(100).optional(),
  })
  .strict();

export const uploadLogFieldsSchema = z.object({
  productFilter: z.string().trim().min(1).max(100).optional(),
  versionFilter: z.string().trim().min(1).max(100).optional(),
});

export const troubleshootLogsSchema = z
  .object({
    filename: z
      .string()
      .trim()
      .min(1)
      .max(255)
      .regex(/\.(log|txt)$/i, 'Only .log and .txt filenames are supported'),
    approvedRedactedText: z.string().min(1).max(200000),
    userQuestion: z.string().trim().max(1000).optional(),
    productFilter: z.string().trim().min(1).max(100).optional(),
    versionFilter: z.string().trim().min(1).max(100).optional(),
  })
  .strict();
