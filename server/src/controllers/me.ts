import type { Request, Response } from 'express';
import type { AppEnv } from '../config/env.js';
import { getAuthContext } from '../middleware/auth.js';
import { getUserDailyQuotaStatus } from '../services/quota.js';

export function createMeController(env: AppEnv) {
  return async (req: Request, res: Response): Promise<void> => {
    const auth = getAuthContext(req);
    const quota = await getUserDailyQuotaStatus(
      auth.userClient,
      env.DAILY_QUESTION_LIMIT,
      new Date(),
      auth.userId
    );

    res.status(200).json({
      user: {
        id: auth.userId,
        email: auth.email,
        name: auth.name,
        role: auth.role,
      },
      quota,
    });
  };
}
