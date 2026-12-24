import type { Request, Response } from 'express';
import { rateLimited } from '../utils/errors.js';

type Handler = (req: Request, res: Response) => Promise<void>;

// Share a bounded FIFO across interactive endpoints. Admit before quota debit
// or SSE headers, and hold the slot until work actually settles on disconnect.
export function createAiCapacity(limit = 6, waitMs = 6000) {
  const queue = new Set<() => void>();
  const outstanding = new Map<string, number>();
  let active = 0;
  return (handle: Handler): Handler =>
    async (req, res) => {
      const id = req.auth!.userId;
      const busy = () => {
        res.setHeader('Retry-After', '5');
        return rateLimited('All AI slots are busy. Please retry in a few seconds.');
      };
      const count = outstanding.get(id) ?? 0;
      if (count >= 2 || queue.size >= limit * 2) throw busy();
      outstanding.set(id, count + 1);
      let acquired = false;
      try {
        if (res.destroyed || req.aborted) return;
        if (active >= limit) {
          await new Promise<void>((resolve, reject) => {
            const finish = () => {
              queue.delete(start);
              clearTimeout(timer);
              res.off('close', cancel);
            };
            const cancel = () => {
              finish();
              resolve();
            };
            const start = () => {
              finish();
              active++;
              acquired = true;
              resolve();
            };
            const timer = setTimeout(() => {
              finish();
              if (res.destroyed) resolve();
              else reject(busy());
            }, waitMs);
            queue.add(start);
            res.once('close', cancel);
          });
        } else {
          active++;
          acquired = true;
        }
        if (acquired && !res.destroyed && !req.aborted) await handle(req, res);
      } finally {
        const remaining = (outstanding.get(id) ?? 1) - 1;
        if (remaining) outstanding.set(id, remaining);
        else outstanding.delete(id);
        if (acquired) {
          active--;
          queue.values().next().value?.();
        }
      }
    };
}
