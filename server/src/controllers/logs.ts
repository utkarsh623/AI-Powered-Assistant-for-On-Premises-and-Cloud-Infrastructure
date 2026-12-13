import type { Request, Response } from 'express';
import type { z } from 'zod';
import { getAuthContext } from '../middleware/auth.js';
import type { analyzeLogsSchema } from '../schemas/api.js';
import type { LogAnalyzerService } from '../services/logs.js';

type AnalyzeLogsBody = z.infer<typeof analyzeLogsSchema>;

export function createLogsController(logAnalyzer: LogAnalyzerService) {
  return async (req: Request, res: Response): Promise<void> => {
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
  };
}
