import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const migrationsDir = resolve(import.meta.dirname, '../../supabase/migrations');
const migrationFiles = readdirSync(migrationsDir)
  .filter((name) => name.endsWith('.sql'))
  .sort();

const combinedSql = migrationFiles
  .map((file) => readFileSync(join(migrationsDir, file), 'utf8'))
  .join('\n\n');

const normalizedSql = combinedSql.toLowerCase();

const requiredTables = [
  'profiles',
  'documents',
  'chunks',
  'ingestion_jobs',
  'conversations',
  'messages',
  'message_citations',
  'feedback',
  'eval_questions',
  'eval_runs',
  'eval_results',
  'eval_scores',
];

describe('Supabase SQL migrations audit', () => {
  it('contains the three ordered Phase 2 migration files', () => {
    expect(migrationFiles.length).toBeGreaterThanOrEqual(3);
    expect(migrationFiles.some((f) => f.includes('extensions_and_core_tables'))).toBe(true);
    expect(migrationFiles.some((f) => f.includes('rls_grants_and_storage'))).toBe(true);
    expect(migrationFiles.some((f) => f.includes('hybrid_search'))).toBe(true);
  });

  it('creates all 12 core tables and required search indexes', () => {
    for (const table of requiredTables) {
      expect(normalizedSql).toContain(`create table public.${table}`);
    }

    expect(normalizedSql).toContain('create extension if not exists vector with schema extensions');
    expect(normalizedSql).toContain(
      'create extension if not exists pg_trgm with schema extensions'
    );
    expect(normalizedSql).toContain('embedding extensions.vector(768)');
    expect(normalizedSql).toContain('using hnsw (embedding extensions.vector_cosine_ops)');
    expect(normalizedSql).toContain('using gin (fts)');
    expect(normalizedSql).toContain('using gin (content extensions.gin_trgm_ops)');
  });

  it('enables RLS on every table and sets least-privilege GRANTs', () => {
    for (const table of requiredTables) {
      expect(normalizedSql).toContain(`alter table public.${table} enable row level security`);
    }

    expect(normalizedSql).toContain(
      'revoke all on all tables in schema public from public, anon, authenticated'
    );
    expect(normalizedSql).toContain('grant update (name) on public.profiles to authenticated');
    expect(normalizedSql).toContain('private.prevent_role_self_promotion()');
  });

  it('follows Supabase security checklist rules', () => {
    // Deprecated auth.role() must never appear
    expect(normalizedSql).not.toContain('auth.role()');
    // Never trust user_metadata for role authorization
    expect(normalizedSql).not.toMatch(/raw_user_meta_data\s*->>\s*'role'/);
    expect(normalizedSql).not.toMatch(/user_metadata\s*->>\s*'role'/);
    // Security definer helpers must live in private schema, not public
    const functions = normalizedSql.split(/(?=create\s+(?:or\s+replace\s+)?function\s+)/);
    for (const definition of functions) {
      if (/^create\s+(?:or\s+replace\s+)?function\s+public\./.test(definition)) {
        expect(definition).not.toMatch(/security\s+definer/);
      }
    }
    expect(normalizedSql).toContain('alter table private.ai_daily_usage enable row level security');
    expect(normalizedSql).toContain(
      'revoke all on function private.ai_usage(integer,boolean) from public,anon'
    );
    // Avoid quoted comma-separated search_path literals (PostgreSQL treats them as one schema name)
    expect(normalizedSql).not.toMatch(/set\s+search_path\s*=\s*'[^']*,[^']*'/);
    // Private storage bucket and policies
    expect(normalizedSql).toContain("'knowledge-docs'");
    expect(normalizedSql).toContain('on storage.objects');
    expect(normalizedSql).not.toContain('alter table storage.objects');
  });

  it('defines hybrid_search with RRF, product/version filters, and security invoker', () => {
    expect(normalizedSql).toContain('create or replace function public.hybrid_search');
    expect(normalizedSql).toContain('security invoker');
    expect(normalizedSql).toContain('filter_product text default null');
    expect(normalizedSql).toContain('filter_version text default null');
    expect(normalizedSql).toContain('websearch_to_tsquery');
    expect(normalizedSql).toContain('rrf_score');
  });

  it('defines explicit RLS policies for every core, job, evaluation, and storage object without bypasses', () => {
    for (const table of requiredTables) {
      expect(normalizedSql).toContain(`on public.${table}`);
    }

    // Admin-only tables must enforce private.is_admin() across SELECT/INSERT/UPDATE/DELETE
    for (const adminTable of [
      'ingestion_jobs',
      'eval_questions',
      'eval_runs',
      'eval_results',
      'eval_scores',
    ]) {
      const pattern = new RegExp(
        `on public\\.${adminTable}[\\s\\S]{0,180}private\\.is_admin\\(\\)`,
        'g'
      );
      const matches = normalizedSql.match(pattern) ?? [];
      expect(matches.length).toBeGreaterThanOrEqual(4);
    }

    // Ensure no blanket permissive RLS policies exist anywhere
    expect(normalizedSql).not.toMatch(/using\s*\(\s*true\s*\)/);
    expect(normalizedSql).not.toMatch(/with check\s*\(\s*true\s*\)/);
  });
});
