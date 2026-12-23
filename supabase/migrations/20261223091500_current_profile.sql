-- Read the caller's profile while Auth independently checks the session.
-- No caller-supplied user ID, including for administrators.
create or replace function public.infraassist_current_profile()
returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select jsonb_build_object('id', p.id, 'name', p.name, 'role', p.role)
  from public.profiles p
  where p.id = (select auth.uid());
$$;

revoke all on function public.infraassist_current_profile() from public, anon;
grant execute on function public.infraassist_current_profile() to authenticated;
