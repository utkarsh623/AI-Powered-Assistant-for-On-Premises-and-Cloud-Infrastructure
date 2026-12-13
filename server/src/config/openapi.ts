export const openApiSpec = {
  openapi: '3.1.0',
  info: {
    title: 'InfraAssist API',
    version: '1.0.0',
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
          expectedSource: { type: 'string' },
          isUnsupported: { type: 'boolean', default: false },
          split: { type: 'string', enum: ['test', 'tuning'], default: 'test' },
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
            description: 'Server-Sent Events stream (meta, token, citations, done, error)',
            content: { 'text/event-stream': { schema: { type: 'string' } } },
          },
          '400': { description: 'Validation error' },
          '401': { description: 'Unauthorized' },
          '403': { description: 'Forbidden (e.g. non-admin requesting llm_only)' },
          '429': { description: 'Rate limit or daily quota exceeded' },
          '501': { description: 'RAG responder not enabled yet' },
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
    '/admin/evaluation/runs': {
      get: {
        summary: 'List evaluation runs (Admin)',
        tags: ['Admin Evaluation'],
        security: [{ bearerAuth: [] }],
        responses: {
          '200': { description: 'Runs list' },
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
    '/admin/evaluation/runs/{id}/results': {
      get: {
        summary: 'List results for an evaluation run (Admin)',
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
        summary: 'Analyze and redact synthetic log snippet (Phase 10)',
        tags: ['Logs'],
        security: [{ bearerAuth: [] }],
        requestBody: {
          required: true,
          content: {
            'application/json': { schema: { $ref: '#/components/schemas/AnalyzeLogsRequest' } },
          },
        },
        responses: {
          '200': { description: 'Redacted log analysis' },
          '400': { description: 'Validation error' },
          '401': { description: 'Unauthorized' },
          '501': { description: 'Feature enabled in Phase 10' },
        },
      },
    },
  },
} as const;
