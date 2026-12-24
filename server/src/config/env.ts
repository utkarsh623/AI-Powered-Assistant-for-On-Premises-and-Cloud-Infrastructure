import { z } from 'zod';

function nonEmptyEnv(val: unknown): unknown {
  if (typeof val === 'string' && val.trim() === '') {
    return undefined;
  }
  return val;
}

function requiredInt(min: number, max: number) {
  return z.preprocess(nonEmptyEnv, z.coerce.number().int().min(min).max(max));
}

function requiredFloat(min: number, max: number) {
  return z.preprocess(nonEmptyEnv, z.coerce.number().min(min).max(max));
}

export const envSchema = z.object({
  PORT: requiredInt(1, 65535),
  NODE_ENV: z.enum(['development', 'test', 'production']),
  SUPABASE_URL: z.string().trim().pipe(z.url()),
  SUPABASE_PUBLISHABLE_KEY: z.string().trim().min(1),
  SUPABASE_SECRET_KEY: z.string().trim().min(1),
  GEMINI_API_KEY: z.string().trim().min(1),
  GEMINI_EMBED_MODEL: z.string().trim().min(1),
  GEMINI_CHAT_MODEL: z.string().trim().min(1),
  GEMINI_FALLBACK_MODEL: z.string().trim().min(1).optional(),
  EMBED_DIM: requiredInt(128, 3072),
  ALLOWED_ORIGINS: z
    .string()
    .trim()
    .min(1)
    .transform((value) =>
      value
        .split(',')
        .map((origin) => origin.trim())
        .filter((origin) => origin.length > 0)
    )
    .refine((origins) => origins.length > 0, {
      message: 'ALLOWED_ORIGINS must specify at least one origin',
    }),
  RETRIEVAL_TOP_K: requiredInt(1, 50),
  MIN_EVIDENCE_SCORE: requiredFloat(0, 1),
  MAX_UPLOAD_MB: requiredInt(1, 100),
  DAILY_QUESTION_LIMIT: requiredInt(1, 10000),
  AI_MAX_ACTIVE: requiredInt(1, 64).optional(),
});

export type AppEnv = z.infer<typeof envSchema>;

export function parseEnv(rawEnv: Record<string, string | undefined>): AppEnv {
  const result = envSchema.safeParse(rawEnv);
  if (!result.success) {
    const details = result.error.issues
      .map((issue) => `${issue.path.join('.') || 'ENV'}: ${issue.message}`)
      .join('; ');
    throw new Error(`Invalid or missing server environment configuration: ${details}`);
  }
  return result.data;
}

export function loadEnv(): AppEnv {
  return parseEnv(process.env);
}
