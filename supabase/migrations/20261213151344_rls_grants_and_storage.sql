-- Phase 2 Migration 2: Row Level Security, explicit least-privilege GRANTs, and private storage bucket

-- Helper function placed in unexposed 'private' schema to check admin role.
-- Uses (select auth.uid()) inside RLS policies for statement-level caching.
create or replace function private.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.role = 'admin'
  );
$$;

revoke execute on function private.is_admin() from public, anon;
grant execute on function private.is_admin() to authenticated, service_role;

-- Enable RLS on every table in public
alter table public.profiles enable row level security;
alter table public.documents enable row level security;
alter table public.chunks enable row level security;
alter table public.ingestion_jobs enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.message_citations enable row level security;
alter table public.feedback enable row level security;
alter table public.eval_questions enable row level security;
alter table public.eval_runs enable row level security;
alter table public.eval_results enable row level security;
alter table public.eval_scores enable row level security;

-- Force RLS on user-owned tables as defense in depth
alter table public.profiles force row level security;
alter table public.conversations force row level security;
alter table public.messages force row level security;
alter table public.message_citations force row level security;
alter table public.feedback force row level security;

-- Revoke broad defaults and grant least-privilege access explicitly
revoke all on all tables in schema public from public, anon, authenticated;
revoke all on all sequences in schema public from public, anon, authenticated;
revoke all on all routines in schema public from public, anon, authenticated;

grant usage on schema public to authenticated, service_role;
grant usage on schema extensions to authenticated, service_role;
grant usage on schema private to authenticated, service_role;

grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all routines in schema public to service_role;

-- Explicit table & column GRANTs for authenticated role (anon has zero table grants)
grant select on public.profiles to authenticated;
grant update (name) on public.profiles to authenticated;

grant select, insert, update, delete on public.documents to authenticated;
grant select, insert, update, delete on public.chunks to authenticated;
grant select, insert, update, delete on public.ingestion_jobs to authenticated;
grant select, insert, update, delete on public.conversations to authenticated;
grant select, insert, update, delete on public.messages to authenticated;
grant select, insert, delete on public.message_citations to authenticated;
grant select, insert, update, delete on public.feedback to authenticated;
grant select, insert, update, delete on public.eval_questions to authenticated;
grant select, insert, update, delete on public.eval_runs to authenticated;
grant select, insert, update, delete on public.eval_results to authenticated;
grant select, insert, update, delete on public.eval_scores to authenticated;

-- ---------------------------------------------------------------------------
-- 1. profiles policies
-- ---------------------------------------------------------------------------
create policy "profiles_select_own_or_admin"
  on public.profiles
  for select
  to authenticated
  using (
    id = (select auth.uid())
    or (select private.is_admin())
  );

create policy "profiles_update_own_name_only"
  on public.profiles
  for update
  to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- 2. documents policies
-- ---------------------------------------------------------------------------
create policy "documents_select_ready_or_admin"
  on public.documents
  for select
  to authenticated
  using (
    status = 'ready'
    or (select private.is_admin())
  );

create policy "documents_insert_admin_only"
  on public.documents
  for insert
  to authenticated
  with check ((select private.is_admin()));

create policy "documents_update_admin_only"
  on public.documents
  for update
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

create policy "documents_delete_admin_only"
  on public.documents
  for delete
  to authenticated
  using ((select private.is_admin()));

-- ---------------------------------------------------------------------------
-- 3. chunks policies
-- ---------------------------------------------------------------------------
create policy "chunks_select_ready_doc_or_admin"
  on public.chunks
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.documents d
      where d.id = document_id
        and (d.status = 'ready' or (select private.is_admin()))
    )
  );

create policy "chunks_insert_admin_only"
  on public.chunks
  for insert
  to authenticated
  with check ((select private.is_admin()));

create policy "chunks_update_admin_only"
  on public.chunks
  for update
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

create policy "chunks_delete_admin_only"
  on public.chunks
  for delete
  to authenticated
  using ((select private.is_admin()));

-- ---------------------------------------------------------------------------
-- 4. ingestion_jobs policies (admin only)
-- ---------------------------------------------------------------------------
create policy "ingestion_jobs_select_admin_only"
  on public.ingestion_jobs
  for select
  to authenticated
  using ((select private.is_admin()));

create policy "ingestion_jobs_insert_admin_only"
  on public.ingestion_jobs
  for insert
  to authenticated
  with check ((select private.is_admin()));

create policy "ingestion_jobs_update_admin_only"
  on public.ingestion_jobs
  for update
  to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

create policy "ingestion_jobs_delete_admin_only"
  on public.ingestion_jobs
  for delete
  to authenticated
  using ((select private.is_admin()));

-- ---------------------------------------------------------------------------
-- 5. conversations policies (strict per-user ownership)
-- ---------------------------------------------------------------------------
create policy "conversations_select_own"
  on public.conversations
  for select
  to authenticated
  using (user_id = (select auth.uid()));

create policy "conversations_insert_own"
  on public.conversations
  for insert
  to authenticated
  with check (user_id = (select auth.uid()));

create policy "conversations_update_own"
  on public.conversations
  for update
  to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "conversations_delete_own"
  on public.conversations
  for delete
  to authenticated
  using (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- 6. messages policies (scoped via conversation ownership)
-- ---------------------------------------------------------------------------
create policy "messages_select_own_conversation"
  on public.messages
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.conversations c
      where c.id = conversation_id
        and c.user_id = (select auth.uid())
    )
  );

create policy "messages_insert_own_conversation"
  on public.messages
  for insert
  to authenticated
  with check (
    exists (
      select 1
      from public.conversations c
      where c.id = conversation_id
        and c.user_id = (select auth.uid())
    )
  );

create policy "messages_update_own_conversation"
  on public.messages
  for update
  to authenticated
  using (
    exists (
      select 1
      from public.conversations c
      where c.id = conversation_id
        and c.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1
      from public.conversations c
      where c.id = conversation_id
        and c.user_id = (select auth.uid())
    )
  );

create policy "messages_delete_own_conversation"
  on public.messages
  for delete
  to authenticated
  using (
    exists (
      select 1
      from public.conversations c
      where c.id = conversation_id
        and c.user_id = (select auth.uid())
    )
  );

-- ---------------------------------------------------------------------------
-- 7. message_citations policies
-- ---------------------------------------------------------------------------
create policy "message_citations_select_own_message"
  on public.message_citations
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.messages m
      join public.conversations c on c.id = m.conversation_id
      where m.id = message_id
        and c.user_id = (select auth.uid())
    )
  );

create policy "message_citations_insert_own_message_ready_chunk"
  on public.message_citations
  for insert
  to authenticated
  with check (
    exists (
      select 1
      from public.messages m
      join public.conversations c on c.id = m.conversation_id
      where m.id = message_id
        and c.user_id = (select auth.uid())
    )
    and exists (
      select 1
      from public.chunks ch
      join public.documents d on d.id = ch.document_id
      where ch.id = chunk_id
        and (d.status = 'ready' or (select private.is_admin()))
    )
  );

create policy "message_citations_delete_own_message"
  on public.message_citations
  for delete
  to authenticated
  using (
    exists (
      select 1
      from public.messages m
      join public.conversations c on c.id = m.conversation_id
      where m.id = message_id
        and c.user_id = (select auth.uid())
    )
  );

-- ---------------------------------------------------------------------------
-- 8. feedback policies (users own their feedback; admins can view for review)
-- ---------------------------------------------------------------------------
create policy "feedback_select_own_or_admin"
  on public.feedback
  for select
  to authenticated
  using (
    user_id = (select auth.uid())
    or (select private.is_admin())
  );

create policy "feedback_insert_own_message"
  on public.feedback
  for insert
  to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.messages m
      join public.conversations c on c.id = m.conversation_id
      where m.id = message_id
        and c.user_id = (select auth.uid())
    )
  );

create policy "feedback_update_own"
  on public.feedback
  for update
  to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "feedback_delete_own"
  on public.feedback
  for delete
  to authenticated
  using (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- 9-12. Evaluation tables (admin only)
-- ---------------------------------------------------------------------------
create policy "eval_questions_select_admin_only"
  on public.eval_questions for select to authenticated
  using ((select private.is_admin()));
create policy "eval_questions_insert_admin_only"
  on public.eval_questions for insert to authenticated
  with check ((select private.is_admin()));
create policy "eval_questions_update_admin_only"
  on public.eval_questions for update to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));
create policy "eval_questions_delete_admin_only"
  on public.eval_questions for delete to authenticated
  using ((select private.is_admin()));

create policy "eval_runs_select_admin_only"
  on public.eval_runs for select to authenticated
  using ((select private.is_admin()));
create policy "eval_runs_insert_admin_only"
  on public.eval_runs for insert to authenticated
  with check ((select private.is_admin()));
create policy "eval_runs_update_admin_only"
  on public.eval_runs for update to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));
create policy "eval_runs_delete_admin_only"
  on public.eval_runs for delete to authenticated
  using ((select private.is_admin()));

create policy "eval_results_select_admin_only"
  on public.eval_results for select to authenticated
  using ((select private.is_admin()));
create policy "eval_results_insert_admin_only"
  on public.eval_results for insert to authenticated
  with check ((select private.is_admin()));
create policy "eval_results_update_admin_only"
  on public.eval_results for update to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));
create policy "eval_results_delete_admin_only"
  on public.eval_results for delete to authenticated
  using ((select private.is_admin()));

create policy "eval_scores_select_admin_only"
  on public.eval_scores for select to authenticated
  using ((select private.is_admin()));
create policy "eval_scores_insert_admin_only"
  on public.eval_scores for insert to authenticated
  with check ((select private.is_admin()));
create policy "eval_scores_update_admin_only"
  on public.eval_scores for update to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));
create policy "eval_scores_delete_admin_only"
  on public.eval_scores for delete to authenticated
  using ((select private.is_admin()));

-- ---------------------------------------------------------------------------
-- Private Storage Bucket ('knowledge-docs') and admin-only storage policies
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'knowledge-docs',
  'knowledge-docs',
  false,
  20971520,
  array['application/pdf', 'text/html', 'text/markdown', 'text/plain']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy "knowledge_docs_storage_select_admin"
  on storage.objects
  for select
  to authenticated
  using (
    bucket_id = 'knowledge-docs'
    and (select private.is_admin())
  );

create policy "knowledge_docs_storage_insert_admin"
  on storage.objects
  for insert
  to authenticated
  with check (
    bucket_id = 'knowledge-docs'
    and (select private.is_admin())
  );

create policy "knowledge_docs_storage_update_admin"
  on storage.objects
  for update
  to authenticated
  using (
    bucket_id = 'knowledge-docs'
    and (select private.is_admin())
  )
  with check (
    bucket_id = 'knowledge-docs'
    and (select private.is_admin())
  );

create policy "knowledge_docs_storage_delete_admin"
  on storage.objects
  for delete
  to authenticated
  using (
    bucket_id = 'knowledge-docs'
    and (select private.is_admin())
  );
