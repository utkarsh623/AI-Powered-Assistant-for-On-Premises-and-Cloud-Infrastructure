import type { Request, Response } from 'express';
import type { z } from 'zod';
import type { AppEnv } from '../config/env.js';
import { getAuthContext } from '../middleware/auth.js';
import type {
  analyzeLogsSchema,
  troubleshootLogsSchema,
  uploadLogFieldsSchema,
} from '../schemas/api.js';
import type { LogAnalyzerService } from '../services/logs.js';
import { assertWithinDailyQuota, recordEphemeralQuotaUse } from '../services/quota.js';
import { badRequest } from '../utils/errors.js';

type AnalyzeLogsBody = z.infer<typeof analyzeLogsSchema>;
type UploadLogFields = z.infer<typeof uploadLogFieldsSchema>;
type TroubleshootLogsBody = z.infer<typeof troubleshootLogsSchema>;

export function createLogsController(env: AppEnv, logAnalyzer: LogAnalyzerService) {
  return {
    async analyze(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const body = req.validatedBody as AnalyzeLogsBody;

      const result = await logAnalyzer.analyze({
        userId: auth.userId,
        filename: body.filename,
        content: body.content,
        ...(body.productFilter !== undefined ? { productFilter: body.productFilter } : {}),
        ...(body.versionFilter !== undefined ? { versionFilter: body.versionFilter } : {}),
      });

      res.status(200).json({ analysis: result });
    },

    async upload(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      if (!req.file) {
        throw badRequest('A log file field named "file" (.log or .txt) is required');
      }
      const fields = (req.validatedBody ?? {}) as UploadLogFields;

      try {
        const result = await logAnalyzer.analyze({
          userId: auth.userId,
          filename: req.file.originalname,
          rawBuffer: req.file.buffer,
          ...(fields.productFilter !== undefined ? { productFilter: fields.productFilter } : {}),
          ...(fields.versionFilter !== undefined ? { versionFilter: fields.versionFilter } : {}),
        });

        res.status(200).json({ analysis: result });
      } finally {
        req.file.buffer.fill(0);
      }
    },

    async troubleshoot(req: Request, res: Response): Promise<void> {
      const auth = getAuthContext(req);
      const body = req.validatedBody as TroubleshootLogsBody;

      await assertWithinDailyQuota(
        auth.userClient,
        env.DAILY_QUESTION_LIMIT,
        new Date(),
        auth.userId
      );
      recordEphemeralQuotaUse(auth.userId);

      const troubleshooting = await logAnalyzer.troubleshootApproved({
        userId: auth.userId,
        userClient: auth.userClient,
        filename: body.filename,
        approvedRedactedText: body.approvedRedactedText,
        ...(body.userQuestion !== undefined ? { userQuestion: body.userQuestion } : {}),
        ...(body.productFilter !== undefined ? { productFilter: body.productFilter } : {}),
        ...(body.versionFilter !== undefined ? { versionFilter: body.versionFilter } : {}),
      });

      res.status(200).json({ troubleshooting });
    },
  };
}
