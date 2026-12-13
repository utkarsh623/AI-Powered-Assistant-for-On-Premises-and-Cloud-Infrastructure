-- Phase 2 Migration 1: Extensions, private schema, core tables, indexes, and triggers

create extension if not exists pgcrypto with schema extensions;
create extension if not exists vector with schema extensions;
create extension if not exists pg_trgm with schema extensions;

-- Private schema is intentionally omitted from PostgREST exposed schemas.
create schema if not exists private;

create or replace function private.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := timezone('utc', now());
  return new;
end;
$$;

-- 1. User profiles linked 1:1 with Supabase Auth users
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null default '',
  role text not null default 'user' check (role in ('user', 'admin')),
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now())
);

create trigger set_profiles_updated_at
  before update on public.profiles
  for each row
  execute function private.set_updated_at();

-- Automatically provision a standard 'user' profile when a new auth user signs up.
-- Never trusts client-editable raw_user_meta_data for authorization roles.
create or replace function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  derived_name text;
begin
  derived_name := coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'name'), ''),
    nullif(split_part(coalesce(new.email, ''), '@', 1), ''),
    'User'
  );

  insert into public.profiles (id, name, role)
  values (new.id, derived_name, 'user')
  on conflict (id) do nothing;

  return new;
end;
$$;

revoke execute on function private.handle_new_user() from public, anon, authenticated;

create trigger on_auth_user_created
  after insert on auth.users
  for each row
  execute function private.handle_new_user();

-- Defense-in-depth trigger preventing role self-promotion by authenticated/anon sessions.
create or replace function private.prevent_role_self_promotion()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.role is distinct from old.role then
    if current_user in ('anon', 'authenticated')
       and coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
      raise exception 'Permission denied: cannot modify profile role'
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

revoke execute on function private.prevent_role_self_promotion() from public, anon;

create trigger enforce_profile_role_immutability
  before update on public.profiles
  for each row
  execute function private.prevent_role_self_promotion();

-- 2. Curated official documentation sources
create table public.documents (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(trim(title)) > 0),
  source_url text,
  product text not null check (char_length(trim(product)) > 0),
  version text not null default 'unversioned',
  doc_type text not null check (doc_type in ('pdf', 'html', 'markdown')),
  retrieved_at timestamptz not null default timezone('utc', now()),
  content_hash text not null unique,
  storage_path text,
  status text not null default 'pending' check (status in ('pending', 'processing', 'ready', 'failed')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now())
);

create index documents_product_version_status_idx
  on public.documents (product, version, status);
create index documents_status_idx on public.documents (status);
create index documents_created_by_idx on public.documents (created_by);

create trigger set_documents_updated_at
  before update on public.documents
  for each row
  execute function private.set_updated_at();

-- 3. Section-aware chunks with 768-dim pgvector embedding + generated English tsvector
create table public.chunks (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.documents(id) on delete cascade,
  position integer not null check (position >= 0),
  heading_path text not null default '',
  content text not null check (char_length(trim(content)) > 0),
  token_count integer not null check (token_count >= 0),
  embedding extensions.vector(768),
  fts tsvector generated always as (
    to_tsvector('english', coalesce(heading_path, '') || ' ' || content)
  ) stored,
  created_at timestamptz not null default timezone('utc', now()),
  unique (document_id, position)
);

create index chunks_document_id_idx on public.chunks (document_id);
create index chunks_embedding_hnsw_idx
  on public.chunks
  using hnsw (embedding extensions.vector_cosine_ops);
create index chunks_fts_gin_idx on public.chunks using gin (fts);
create index chunks_content_trgm_idx
  on public.chunks
  using gin (content extensions.gin_trgm_ops);

-- 4. Tracked ingestion and reindex jobs
create table public.ingestion_jobs (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.documents(id) on delete cascade,
  status text not null default 'queued' check (status in ('queued', 'running', 'completed', 'failed')),
  stage text not null default 'queued' check (
    stage in ('queued', 'extracting', 'cleaning', 'chunking', 'embedding', 'indexing', 'completed', 'failed')
  ),
  processed_chunks integer not null default 0 check (processed_chunks >= 0),
  total_chunks integer check (total_chunks is null or total_chunks >= 0),
  error_message text,
  started_by uuid references public.profiles(id) on delete set null,
  started_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now())
);

create index ingestion_jobs_document_id_idx on public.ingestion_jobs (document_id);
create index ingestion_jobs_status_idx on public.ingestion_jobs (status);
create index ingestion_jobs_started_by_idx on public.ingestion_jobs (started_by);

create trigger set_ingestion_jobs_updated_at
  before update on public.ingestion_jobs
  for each row
  execute function private.set_updated_at();

-- 5. User chat conversations
create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  title text not null default 'New conversation',
  product_filter text,
  version_filter text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now())
);

create index conversations_user_id_updated_idx
  on public.conversations (user_id, updated_at desc);

create trigger set_conversations_updated_at
  before update on public.conversations
  for each row
  execute function private.set_updated_at();

-- 6. Conversation messages (user prompts & assistant replies)
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  role text not null check (role in ('user', 'assistant')),
  mode text not null default 'rag' check (mode in ('rag', 'llm_only')),
  status text not null default 'answered' check (
    status in ('pending', 'answered', 'needs_more_info', 'insufficient_evidence', 'error')
  ),
  content text not null,
  latency_ms integer check (latency_ms is null or latency_ms >= 0),
  model text,
  citations_verified boolean not null default true,
  created_at timestamptz not null default timezone('utc', now())
);

create index messages_conversation_id_created_idx
  on public.messages (conversation_id, created_at asc);

-- 7. Verified citations linking assistant messages to retrieved chunks
create table public.message_citations (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages(id) on delete cascade,
  chunk_id uuid not null references public.chunks(id) on delete cascade,
  citation_label text not null,
  rank integer not null check (rank >= 1),
  score double precision,
  created_at timestamptz not null default timezone('utc', now()),
  unique (message_id, citation_label)
);

create index message_citations_message_id_idx on public.message_citations (message_id);
create index message_citations_chunk_id_idx on public.message_citations (chunk_id);

-- 8. User feedback on assistant responses
create table public.feedback (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  rating smallint not null check (rating in (-1, 1)),
  comment text,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  unique (message_id, user_id)
);

create index feedback_message_id_idx on public.feedback (message_id);
create index feedback_user_id_idx on public.feedback (user_id);

create trigger set_feedback_updated_at
  before update on public.feedback
  for each row
  execute function private.set_updated_at();

-- 9. Evaluation benchmark questions (test & tuning splits)
create table public.eval_questions (
  id uuid primary key default gen_random_uuid(),
  category text not null check (category in ('setup', 'troubleshooting', 'error_message', 'unsupported')),
  product text not null,
  version text not null default 'unversioned',
  symptom text not null,
  question_text text not null,
  expected_checks text not null,
  expected_source text,
  is_unsupported boolean not null default false,
  split text not null default 'test' check (split in ('test', 'tuning')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now())
);

create index eval_questions_split_category_idx on public.eval_questions (split, category);
create index eval_questions_created_by_idx on public.eval_questions (created_by);

create trigger set_eval_questions_updated_at
  before update on public.eval_questions
  for each row
  execute function private.set_updated_at();

-- 10. Evaluation run metadata
create table public.eval_runs (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  mode text not null check (mode in ('keyword', 'semantic', 'hybrid', 'llm_only')),
  chat_model text not null,
  embed_model text,
  settings_json jsonb not null default '{}'::jsonb,
  status text not null default 'running' check (status in ('running', 'completed', 'failed')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default timezone('utc', now()),
  completed_at timestamptz
);

create index eval_runs_created_by_idx on public.eval_runs (created_by);

-- 11. Per-question automated evaluation outcomes
create table public.eval_results (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references public.eval_runs(id) on delete cascade,
  question_id uuid not null references public.eval_questions(id) on delete cascade,
  answer text not null,
  status text not null check (status in ('answered', 'needs_more_info', 'insufficient_evidence', 'error')),
  retrieved_chunk_ids jsonb not null default '[]'::jsonb,
  latency_ms integer not null check (latency_ms >= 0),
  hit_at_k boolean,
  mrr double precision check (mrr is null or (mrr >= 0.0 and mrr <= 1.0)),
  citation_support_rate double precision check (
    citation_support_rate is null or (citation_support_rate >= 0.0 and citation_support_rate <= 1.0)
  ),
  refusal_correct boolean,
  failure_label text check (
    failure_label is null or failure_label in (
      'missing_source',
      'irrelevant_retrieval',
      'ambiguous_query',
      'outdated_document',
      'unsupported_inference',
      'unclear_instructions'
    )
  ),
  created_at timestamptz not null default timezone('utc', now()),
  unique (run_id, question_id)
);

create index eval_results_run_id_idx on public.eval_results (run_id);
create index eval_results_question_id_idx on public.eval_results (question_id);

-- 12. Human (and explicitly flagged AI-judge) quality scores
create table public.eval_scores (
  id uuid primary key default gen_random_uuid(),
  result_id uuid not null references public.eval_results(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id) on delete cascade,
  correctness smallint not null check (correctness between 0 and 2),
  clarity smallint not null check (clarity between 0 and 2),
  notes text,
  is_ai_judge boolean not null default false,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  unique (result_id, reviewer_id, is_ai_judge)
);

create index eval_scores_result_id_idx on public.eval_scores (result_id);
create index eval_scores_reviewer_id_idx on public.eval_scores (reviewer_id);

create trigger set_eval_scores_updated_at
  before update on public.eval_scores
  for each row
  execute function private.set_updated_at();
