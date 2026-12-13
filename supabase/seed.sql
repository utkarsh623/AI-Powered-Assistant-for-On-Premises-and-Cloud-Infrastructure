-- Phase 2: Seed the first administrator account safely using SQL.
-- Zero hardcoded passwords are stored in Git.
--
-- Workflow:
-- 1. Create the administrator user via Supabase Auth (Dashboard -> Authentication -> Users,
--    or via the app's Sign Up flow).
-- 2. Replace 'admin@infraassist.local' (or set session variable app.seed_admin_email) and run
--    this SQL in the Supabase SQL Editor or via `psql` / `supabase db reset`.
--
-- Example:
--   SET app.seed_admin_email = 'your-admin-email@iitp.ac.in';
--   \i supabase/seed.sql

do $$
declare
  target_email text := coalesce(
    nullif(trim(current_setting('app.seed_admin_email', true)), ''),
    'admin@infraassist.local'
  );
  promoted_count integer;
begin
  update public.profiles p
  set role = 'admin',
      updated_at = timezone('utc', now())
  from auth.users u
  where p.id = u.id
    and lower(u.email) = lower(target_email);

  get diagnostics promoted_count = row_count;
  raise notice 'Admin seed check for email %: % profile(s) set to admin.', target_email, promoted_count;
end;
$$;
