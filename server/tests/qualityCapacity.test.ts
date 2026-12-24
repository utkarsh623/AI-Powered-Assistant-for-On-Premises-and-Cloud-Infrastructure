import { EventEmitter } from 'node:events';
import type { Request, Response } from 'express';
import { describe, it, expect, vi } from 'vitest';
import { createAiCapacity } from '../src/middleware/aiCapacity.js';
import { promoteCoverage, queryAspects } from '../src/rag/coverage.js';
import { GeminiEmbeddingProvider } from '../src/rag/embeddings.js';
import { GeminiAnswerProvider } from '../src/rag/llm.js';
import type { GoogleGenAI } from '@google/genai';

it.each([
  ['retry in 0.01s', 2],
  ['retry in 300s', 1],
  ['quota exceeded', 1],
] as const)('respects the provider window %s', async (message, calls) => {
  const models: string[] = [];
  const client = {
    models: {
      async *generateContentStream({ model }: { model: string }) {
        models.push(model);
        if (models.length === 1) throw Object.assign(new Error(message), { status: 429 });
        yield { text: 'ok', candidates: [{ finishReason: 'STOP' }] };
      },
    },
  } as unknown as GoogleGenAI;
  const provider = new GeminiAnswerProvider(
    { GEMINI_CHAT_MODEL: 'primary', GEMINI_API_KEY: 'test' },
    { client, fallbackModel: 'backup' }
  );
  const run = async () => {
    const events = [];
    for await (const event of provider.streamAnswer({
      systemInstruction: 'test',
      userPrompt: 'test',
    }))
      events.push(event);
    return events;
  };
  if (calls === 1) await expect(run()).rejects.toMatchObject({ kind: 'quota_exceeded' });
  else expect((await run()).at(-1)?.type).toBe('done');
  expect(models).toEqual(Array(calls).fill('primary'));
});

const row = (content: string, product = 'Windows Server') => ({ product, content });
describe('multi-part retrieval', () => {
  it('only expands diagnostic terms within their domain', () => {
    expect(queryAspects('database timeout')).toEqual([]);
    expect(queryAspects('DNS client timeouts').flat()).toContain('nslookup');
    expect(queryAspects('attach printer')).toEqual([]);
    expect(queryAspects('associate network security group').flat()).toContain('same region');
    const parts = queryAspects('Bastion firewall rules').flat();
    expect(parts).toEqual(
      expect.arrayContaining(['azurebastionsubnet', 'inbound traffic', 'outbound traffic'])
    );
  });
  it('retains the top result and covers rare concepts before repeated introductions', () => {
    const candidates = [
      row('TCP retransmission'),
      row('TCP overview'),
      row('MTU', 'Azure'),
      row('Path MTU options'),
      row('Kerberos authentication'),
    ];
    const sorted = promoteCoverage(
      candidates,
      queryAspects('MTU, TCP retransmissions and Kerberos'),
      'Windows Server',
      8
    );
    expect(sorted.slice(0, 3)).toEqual([candidates[0], candidates[4], candidates[3]]);
    expect(new Set(sorted).size).toBe(candidates.length);
  });
  it('finds matching subresources without injecting an answer', () => {
    const candidates = [
      row('vaultcore', 'Azure'),
      row('other services', 'Azure'),
      row('privatelink.blob', 'Azure'),
    ];
    expect(promoteCoverage(candidates, queryAspects('Blob and Key Vault'), 'Azure', 2)[1]).toEqual(
      candidates[2]
    );
    expect(promoteCoverage(candidates, [], null, 2)).toEqual(candidates);
    expect(promoteCoverage([], queryAspects('MTU'), null, 2)).toEqual([]);
  });
  it('maps CA terminology to source text', () => {
    const docs = [row('WinRM'), row('overview'), row('root certification authority')];
    expect(promoteCoverage(docs, queryAspects('root CA and WinRM'), null, 4)[1]).toBe(docs[2]);
  });
});

function pair(id: string): [Request, Response] {
  return [
    { auth: { userId: id } } as Request,
    Object.assign(new EventEmitter(), { setHeader: vi.fn() }) as unknown as Response,
  ];
}
describe('admission before quota accounting', () => {
  it('shares a FIFO, sheds overload, removes disconnects and releases on failure', async () => {
    const gate = createAiCapacity(1, 1000);
    const starts: string[] = [];
    let finish!: () => void;
    const first = gate(
      async () =>
        new Promise<void>((resolve) => {
          finish = resolve;
        })
    )(...pair('a'));
    const enter = gate(async (req) => {
      starts.push(req.auth!.userId);
    });
    const b = pair('b');
    const second = enter(...b);
    const third = enter(...pair('c'));
    const extra = pair('d');
    await expect(enter(...extra)).rejects.toMatchObject({ code: 'RATE_LIMITED' });
    expect(extra[1].setHeader).toHaveBeenCalledWith('Retry-After', '5');
    b[1].emit('close');
    await second;
    expect(starts).toEqual([]);
    finish();
    await Promise.all([first, third]);
    await expect(
      gate(async () => {
        throw Error('upstream');
      })(...pair('e'))
    ).rejects.toThrow('upstream');
    await enter(...pair('f'));
    expect(starts).toEqual(['c', 'f']);
  });
  it('expires queued work without invoking the controller', async () => {
    const gate = createAiCapacity(1, 10);
    let done!: () => void;
    const first = gate(
      async () =>
        new Promise<void>((resolve) => {
          done = resolve;
        })
    )(...pair('a'));
    const handler = vi.fn(async () => {});
    await expect(gate(handler)(...pair('b'))).rejects.toMatchObject({ code: 'RATE_LIMITED' });
    expect(handler).not.toHaveBeenCalled();
    done();
    await first;
    await gate(handler)(...pair('b'));
    expect(handler).toHaveBeenCalledTimes(1);
  });
  it('limits each user and admits peers independently', async () => {
    const gate = createAiCapacity(4);
    let done!: () => void;
    const hold = new Promise<void>((resolve) => {
      done = resolve;
    });
    const run = gate(async () => hold);
    const pending = [run(...pair('one')), run(...pair('one'))];
    await expect(run(...pair('one'))).rejects.toMatchObject({ code: 'RATE_LIMITED' });
    await gate(async () => {})(...pair('peer'));
    done();
    await Promise.all(pending);
  });
  it('bounds in-flight work during a 100-request burst', async () => {
    const gate = createAiCapacity(6);
    let current = 0,
      peak = 0;
    const handle = gate(async () => {
      peak = Math.max(peak, ++current);
      await new Promise((resolve) => setTimeout(resolve, 3));
      current--;
    });
    const result = await Promise.allSettled(
      Array.from({ length: 100 }, (_, i) => handle(...pair(String(i))))
    );
    expect(peak).toBe(6);
    expect(result.filter((r) => r.status === 'fulfilled')).toHaveLength(18);
    for (const r of result)
      if (r.status === 'rejected') expect(r.reason).toMatchObject({ code: 'RATE_LIMITED' });
  });
  it('propagates cancellation to the embedding call', async () => {
    const controller = new AbortController();
    let seen: AbortSignal | undefined;
    const provider = new GeminiEmbeddingProvider(
      { GEMINI_API_KEY: 'test', GEMINI_EMBED_MODEL: 'demo', EMBED_DIM: 2 },
      {
        client: {
          async embedContent({ config }) {
            seen = config?.abortSignal as AbortSignal;
            return { embeddings: [{ values: [0, 1] }] };
          },
        },
      }
    );
    await provider.embedOne({ task: 'query', text: 'sample' }, controller.signal);
    controller.abort();
    expect(seen?.aborted).toBe(true);
  });
});
