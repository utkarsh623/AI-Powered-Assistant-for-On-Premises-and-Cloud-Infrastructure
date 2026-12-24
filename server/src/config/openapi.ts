export const openApiSpec = {
  openapi: '3.1.0',
  info: {
    title: 'InfraAssist API',
    version: '1.0.1',
    description:
      'REST and SSE API for InfraAssist: AI-Powered Assistant for On-Premises and Cloud Infrastructure Setup and Troubleshooting Using Retrieval-Augmented Generation.',
  },
  servers: [{ url: '/api/v1', description: 'API v1 base path' }],
  components: {
    securitySchemes: {
      bearerAuth: {
        type: 'http',
        scheme: 'bearer',
        bearerFormat: 'JWT',
        description: 'Supabase Auth access token (Bearer JWT)',
      },
    },
    schemas: {
      ErrorEnvelope: {
        type: 'object',
        required: ['error'],
        properties: {
          error: {
            type: 'object',
            required: ['code', 'message', 'requestId'],
            properties: {
              code: {
                type: 'string',
                enum: [
                  'VALIDATION_ERROR',
                  'UNAUTHORIZED',
                  'FORBIDDEN',
                  'NOT_FOUND',
                  'CONFLICT',
                  'RATE_LIMITED',
                  'QUOTA_EXCEEDED',
                  'FEATURE_NOT_ENABLED',
                  'CORS_ORIGIN_DENIED',
                  'DATABASE_ERROR',
                  'INTERNAL_ERROR',
                ],
              },
              message: { type: 'string' },
              requestId: { type: 'string' },
              details: {},
            },
          },
        },
      },
      ChatRequest: {
        type: 'object',
        required: ['question'],
        properties: {
          question: { type: 'string', minLength: 2, maxLength: 4000 },
          conversationId: { type: 'string', format: 'uuid' },
          productFilter: { type: 'string', minLength: 1, maxLength: 100 },
          versionFilter: { type: 'string', minLength: 1, maxLength: 100 },
          mode: { type: 'string', enum: ['rag', 'llm_only'], default: 'rag' },
        },
      },
      UpdateConversationRequest: {
        type: 'object',
        required: ['title'],
        properties: {
          title: { type: 'string', minLength: 1, maxLength: 160 },
        },
      },
      FeedbackRequest: {
        type: 'object',
        required: ['rating'],
        properties: {
          rating: { type: 'integer', enum: [-1, 1] },
          comment: { type: 'string', maxLength: 1000 },
        },
      },
      CreateDocumentRequest: {
        type: 'object',
        required: ['title', 'product', 'docType', 'contentHash'],
        properties: {
          title: { type: 'string', minLength: 1, maxLength: 300 },
          sourceUrl: { type: 'string', format: 'uri' },
          product: { type: 'string', minLength: 1, maxLength: 100 },
          version: { type: 'string', minLength: 1, maxLength: 100, default: 'unversioned' },
          docType: { type: 'string', enum: ['pdf', 'html', 'markdown'] },
          contentHash: { type: 'string', pattern: '^[a-fA-F0-9]{64}$' },
          storagePath: { type: 'string', minLength: 1, maxLength: 500 },
        },
      },
      UpdateDocumentRequest: {
        type: 'object',
        properties: {
          title: { type: 'string', minLength: 1, maxLength: 300 },
          sourceUrl: { type: ['string', 'null'], format: 'uri' },
          product: { type: 'string', minLength: 1, maxLength: 100 },
          version: { type: 'string', minLength: 1, maxLength: 100 },
        },
      },
      CreateEvalQuestionRequest: {
        type: 'object',
        required: ['category', 'product', 'symptom', 'questionText', 'expectedChecks'],
        properties: {
          category: {
            type: 'string',
            enum: ['setup', 'troubleshooting', 'error_message', 'unsupported'],
          },
          product: { type: 'string' },
          version: { type: 'string', default: 'unversioned' },
          symptom: { type: 'string' },
          questionText: { type: 'string' },
          expectedChecks: { type: 'string' },
          expectedSource: { type: ['string', 'null'] },
          isUnsupported: { type: 'boolean', default: false },
          split: { type: 'string', enum: ['test', 'tuning'], default: 'test' },
        },
      },
      ImportEvalQuestionsRequest: {
        type: 'object',
        required: ['questions'],
        properties: {
          questions: {
            type: 'array',
            items: { $ref: '#/components/schemas/CreateEvalQuestionRequest' },
          },
        },
      },
      UpdateEvalResultRequest: {
        type: 'object',
        required: ['failureLabel'],
        properties: {
          failureLabel: {
            type: ['string', 'null'],
            enum: [
              'missing_source',
              'irrelevant_retrieval',
              'ambiguous_query',
              'outdated_document',
              'unsupported_inference',
              'unclear_instructions',
              null,
            ],
          },
        },
      },
      CreateEvalRunRequest: {
        type: 'object',
        required: ['name', 'mode'],
        properties: {
          name: { type: 'string' },
          mode: { type: 'string', enum: ['keyword', 'semantic', 'hybrid', 'llm_only'] },
          chatModel: { type: 'string' },
          embedModel: { type: ['string', 'null'] },
          settingsJson: { type: 'object', additionalProperties: true },
        },
      },
      CreateEvalScoreRequest: {
        type: 'object',
        required: ['correctness', 'clarity'],
        properties: {
          correctness: { type: 'integer', minimum: 0, maximum: 2 },
          clarity: { type: 'integer', minimum: 0, maximum: 2 },
          notes: { type: 'string', maxLength: 2000 },
        },
      },
      AnalyzeLogsRequest: {
        type: 'object',
        required: ['filename', 'content'],
        properties: {
          filename: { type: 'string', pattern: '\\.(log|txt)$' },
          content: { type: 'string', minLength: 1, maxLength: 200000 },
          productFilter: { type: 'string' },
          versionFilter: { type: 'string' },
        },
      },
      TroubleshootLogsRequest: {
        type: 'object',
        required: ['filename', 'approvedRedactedText'],
        properties: {
          filename: { type: 'string', pattern: '\\.(log|txt)$' },
          approvedRedactedText: { type: 'string', minLength: 1, maxLength: 200000 },
          userQuestion: { type: 'string', maxLength: 1000 },
          productFilter: { type: 'string' },
          versionFilter: { type: 'string' },
        },
      },
      ImportUrlDocumentRequest: {
        type: 'object',
        required: ['sourceUrl', 'product'],
        properties: {
          sourceUrl: { type: 'string', format: 'uri' },
          title: { type: 'string', minLength: 1, maxLength: 300 },
          product: { type: 'string', minLength: 1, maxLength: 100 },
          version: { type: 'string', minLength: 1, maxLength: 100, default: 'unversioned' },
          forceReindex: { type: 'boolean', default: false },
          targetTokens: { type: 'integer', minimum: 100, maximum: 1500 },
          overlapTokens: { type: 'integer', minimum: 0, maximum: 400 },
        },
      },
    },
  },
  paths: {
    '/health': {
      get: {
        summary: 'Service health check',
        tags: ['System'],
        responses: {
          '200': { description: 'Service is healthy' },
        },
      },
    },
    '/openapi.json': {
      get: {
        summary: 'OpenAPI 3.1 specification',
        tags: ['System'],
        responses: {
          '200': { description: 'OpenAPI specification JSON' },
        },
      },
    },
    '/me': {
      get: {
        summary: 'Get authenticated profile and daily quota status',
        tags: ['Auth'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'Profile and quota status' },
          '401': {
            description: 'Unauthorized',
            content: {
              'application/json': { schema: { $ref: '#/components/schemas/ErrorEnvelope' } },
            },
          },
        },
      },
    },
    '/chat': {
      post: {
        summary: 'Stream a grounded infrastructure answer over SSE',
        tags: ['Chat'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: { 'application/json': { schema: { $ref: '#/components/schemas/ChatRequest' } } },
        },
        responses: {
          '200': {
            description:
              'Server-Sent Events stream (meta, token, citations, done, error). Draft tokens may be cleared and restarted once via citations { restarting: true, correctedContent: "", citations: [] } on transient 503 overload. Before any token arrives, retryable errors may emit up to 3 related reading citations with citationsVerified: false. Terminal done carries status (answered | needs_more_info | insufficient_evidence), actual model, attempts, and reused flag.',
            content: { 'text/event-stream': { schema: { type: 'string' } } },
          },
          '400': { description: 'Validation error' },
          '401': { description: 'Unauthorized' },
          '403': { description: 'Forbidden (e.g. non-admin requesting llm_only)' },
          '429': { description: 'Rate limit or daily quota exceeded' },
          '501': { description: 'Chat responder disabled or not configured' },
        },
      },
    },
    '/conversations': {
      get: {
        summary: 'List user conversations',
        tags: ['Conversations'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'List of conversations' },
          '401': { description: 'Unauthorized' },
        },
      },
    },
    '/conversations/{id}': {
      patch: {
        summary: 'Rename a user conversation',
        tags: ['Conversations'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        requestBody: {
          required: true,
          content: {
            'application/json': {
              schema: { $ref: '#/components/schemas/UpdateConversationRequest' },
            },
          },
        },
        responses: {
          '200': { description: 'Updated conversation' },
          '400': { description: 'Invalid input' },
          '404': { description: 'Not found' },
        },
      },
      delete: {
        summary: 'Delete a user conversation',
        tags: ['Conversations'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': { description: 'Conversation deleted' },
          '404': { description: 'Not found' },
        },
      },
    },
    '/conversations/{id}/messages': {
      get: {
        summary: 'List messages and citations in a conversation',
        tags: ['Conversations'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: { '200': { description: 'Messages list' }, '404': { description: 'Not found' } },
      },
    },
    '/messages/{id}/feedback': {
      post: {
        summary: 'Submit or update thumbs up/down feedback on a message',
        tags: ['Feedback'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        requestBody: {
          required: true,
          content: {
            'application/json': { schema: { $ref: '#/components/schemas/FeedbackRequest' } },
          },
        },
        responses: {
          '200': { description: 'Saved feedback' },
          '400': { description: 'Validation error' },
          '404': { description: 'Message not found' },
        },
      },
    },
    '/chunks/{id}': {
      get: {
        summary: 'Inspect a cited chunk and its source document metadata',
        tags: ['Sources'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': { description: 'Chunk details' },
          '404': { description: 'Chunk not found' },
        },
      },
    },
    '/admin/documents': {
      get: {
        summary: 'List documents (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'Documents list' },
          '403': { description: 'Admin required' },
        },
      },
      post: {
        summary: 'Register a document and queue ingestion (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': { schema: { $ref: '#/components/schemas/CreateDocumentRequest' } },
          },
        },
        responses: {
          '202': { description: 'Document queued' },
          '400': { description: 'Validation error' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/documents/{id}': {
      patch: {
        summary: 'Update document metadata (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        requestBody: {
          required: true,
          content: {
            'application/json': { schema: { $ref: '#/components/schemas/UpdateDocumentRequest' } },
          },
        },
        responses: {
          '200': { description: 'Document updated' },
          '403': { description: 'Admin required' },
          '404': { description: 'Not found' },
        },
      },
      delete: {
        summary: 'Delete a document (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': { description: 'Document deleted' },
          '403': { description: 'Admin required' },
          '404': { description: 'Not found' },
        },
      },
    },
    '/admin/documents/{id}/reindex': {
      post: {
        summary: 'Queue document reindexing (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '202': { description: 'Reindex job queued' },
          '403': { description: 'Admin required' },
          '404': { description: 'Not found' },
        },
      },
    },
    '/admin/documents/upload': {
      post: {
        summary: 'Upload PDF, HTML, or Markdown file and run ingestion (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'multipart/form-data': {
              schema: {
                type: 'object',
                required: ['file', 'product'],
                properties: {
                  file: { type: 'string', format: 'binary' },
                  product: { type: 'string' },
                  version: { type: 'string' },
                  title: { type: 'string' },
                  sourceUrl: { type: 'string', format: 'uri' },
                  forceReindex: { type: 'boolean' },
                },
              },
            },
          },
        },
        responses: {
          '200': { description: 'Skipped unchanged content by hash' },
          '201': { description: 'Document extracted, chunked, embedded, and indexed' },
          '400': { description: 'Validation error' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/documents/import-url': {
      post: {
        summary: 'Import document from an allow-listed official documentation URL (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': {
              schema: { $ref: '#/components/schemas/ImportUrlDocumentRequest' },
            },
          },
        },
        responses: {
          '200': { description: 'Skipped unchanged content by hash' },
          '201': { description: 'URL fetched, extracted, chunked, embedded, and indexed' },
          '400': { description: 'Validation or domain allow-list error' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/documents/{id}/chunks': {
      get: {
        summary: 'Inspect indexed chunks for a document (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': { description: 'Ordered chunks list' },
          '403': { description: 'Admin required' },
          '404': { description: 'Document not found' },
        },
      },
    },
    '/admin/ingestion-jobs': {
      get: {
        summary: 'List ingestion jobs (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'Jobs list' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/ingestion-jobs/{id}/resume': {
      post: {
        summary: 'Resume an interrupted or failed ingestion job (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': { description: 'Job resumed and completed' },
          '403': { description: 'Admin required' },
          '404': { description: 'Job not found' },
        },
      },
    },
    '/admin/coverage': {
      get: {
        summary: 'Get corpus coverage report across products, versions, and demo scenarios (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'Coverage report' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/feedback': {
      get: {
        summary: 'List user feedback entries joined with assistant message summaries (Admin)',
        tags: ['Admin Documents'],
        security: [{ bearerAuth: [] }],
        parameters: [
          {
            name: 'rating',
            in: 'query',
            required: false,
            schema: { type: 'integer', enum: [-1, 1] },
          },
          {
            name: 'limit',
            in: 'query',
            required: false,
            schema: { type: 'integer', minimum: 1, maximum: 100, default: 50 },
          },
        ],
        responses: {
          '200': { description: 'Feedback list' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/evaluation/questions': {
      get: {
        summary: 'List evaluation benchmark questions (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'Questions list' },
          '403': { description: 'Admin required' },
        },
      },
      post: {
        summary: 'Create an evaluation question (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': {
              schema: { $ref: '#/components/schemas/CreateEvalQuestionRequest' },
            },
          },
        },
        responses: {
          '201': { description: 'Question created' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/evaluation/questions/import': {
      post: {
        summary: 'Bulk import benchmark evaluation questions (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': {
              schema: { $ref: '#/components/schemas/ImportEvalQuestionsRequest' },
            },
          },
        },
        responses: {
          '201': { description: 'Questions imported (deduplicated by split and text)' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/evaluation/runs': {
      get: {
        summary: 'List evaluation runs with computed summary metrics (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'Runs and summary metrics list' },
          '403': { description: 'Admin required' },
        },
      },
      post: {
        summary: 'Create an evaluation run (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': { schema: { $ref: '#/components/schemas/CreateEvalRunRequest' } },
          },
        },
        responses: {
          '202': { description: 'Run created' },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/evaluation/runs/export-summary': {
      get: {
        summary: 'Export cross-run comparison metrics summary table as CSV (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': {
            description: 'Comparison CSV export',
            content: { 'text/csv': { schema: { type: 'string' } } },
          },
          '403': { description: 'Admin required' },
        },
      },
    },
    '/admin/evaluation/runs/{id}/execute': {
      post: {
        summary: 'Execute an evaluation run against its split questions (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': { description: 'Executed run results and summary metrics' },
          '403': { description: 'Admin required' },
          '404': { description: 'Run not found' },
        },
      },
    },
    '/admin/evaluation/runs/{id}/results': {
      get: {
        summary: 'List results and summary for an evaluation run (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': { description: 'Run results' },
          '403': { description: 'Admin required' },
          '404': { description: 'Run not found' },
        },
      },
    },
    '/admin/evaluation/results/{id}': {
      patch: {
        summary: 'Set or clear failure taxonomy label on an evaluation result (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        requestBody: {
          required: true,
          content: {
            'application/json': {
              schema: { $ref: '#/components/schemas/UpdateEvalResultRequest' },
            },
          },
        },
        responses: {
          '200': { description: 'Result failure label updated' },
          '403': { description: 'Admin required' },
          '404': { description: 'Result not found' },
        },
      },
    },
    '/admin/evaluation/results/{id}/scores': {
      post: {
        summary: 'Submit human reviewer score for an evaluation result (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        requestBody: {
          required: true,
          content: {
            'application/json': { schema: { $ref: '#/components/schemas/CreateEvalScoreRequest' } },
          },
        },
        responses: {
          '200': { description: 'Score saved' },
          '403': { description: 'Admin required' },
          '404': { description: 'Result not found' },
        },
      },
    },
    '/admin/evaluation/runs/{id}/export': {
      get: {
        summary: 'Export evaluation run results as CSV (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'string', format: 'uuid' } },
        ],
        responses: {
          '200': {
            description: 'CSV export',
            content: { 'text/csv': { schema: { type: 'string' } } },
          },
          '403': { description: 'Admin required' },
          '404': { description: 'Run not found' },
        },
      },
    },
    '/logs/analyze': {
      post: {
        summary: 'Extract signals and redact secrets from synthetic log text locally (Phase 10)',
        tags: ['Logs'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': { schema: { $ref: '#/components/schemas/AnalyzeLogsRequest' } },
          },
        },
        responses: {
          '200': {
            description: 'Redacted log preview and extracted signals (no external AI calls)',
          },
          '400': { description: 'Validation error' },
          '401': { description: 'Unauthorized' },
        },
      },
    },
    '/logs/upload': {
      post: {
        summary:
          'Upload small .log/.txt file for local redaction and immediate raw discard (Phase 10)',
        tags: ['Logs'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'multipart/form-data': {
              schema: {
                type: 'object',
                required: ['file'],
                properties: {
                  file: { type: 'string', format: 'binary' },
                  productFilter: { type: 'string' },
                  versionFilter: { type: 'string' },
                },
              },
            },
          },
        },
        responses: {
          '200': { description: 'Redacted log preview; raw upload discarded' },
          '400': { description: 'Invalid or binary file rejected' },
          '401': { description: 'Unauthorized' },
        },
      },
    },
    '/logs/troubleshoot': {
      post: {
        summary: 'Troubleshoot explicitly user-approved redacted log with Grounded RAG (Phase 10)',
        tags: ['Logs'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': {
              schema: { $ref: '#/components/schemas/TroubleshootLogsRequest' },
            },
          },
        },
        responses: {
          '200': { description: 'Grounded troubleshooting answer and verified citations' },
          '400': { description: 'Validation error' },
          '401': { description: 'Unauthorized' },
          '429': { description: 'Rate limit or daily quota exceeded' },
        },
      },
    },
  },
} as const;
