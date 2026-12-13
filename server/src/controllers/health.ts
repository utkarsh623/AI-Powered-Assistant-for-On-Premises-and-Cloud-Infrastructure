import type { Request, Response } from 'express';

export function createHealthController() {
  return (_req: Request, res: Response): void => {
    res.status(200).json({
      status: 'ok',
      service: 'infraassist-api',
      timestamp: new Date().toISOString(),
    });
  };
}
