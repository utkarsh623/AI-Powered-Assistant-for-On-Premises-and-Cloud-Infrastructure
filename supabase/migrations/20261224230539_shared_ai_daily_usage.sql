-- Single row per account, replaced on the next UTC day. No question or log text.
create table private.ai_daily_usage (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 usage_day date not null,
 used integer not null check (used >= 0)
);
alter table private.ai_daily_usage enable row level security;
revoke all on private.ai_daily_usage from public, anon, authenticated;

create function private.ai_usage(p_limit integer, p_consume boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
 actor uuid := auth.uid();
 today date := (now() at time zone 'UTC')::date;
 n integer;
begin
 if actor is null or p_limit is null or p_limit not between 1 and 10000 or p_consume is null then
  raise insufficient_privilege;
 end if;
 if p_consume then
  perform 1 from public.profiles where id=actor for no key update;
  if not found then raise insufficient_privilege; end if;
 end if;
 select used into n from private.ai_daily_usage where user_id=actor and usage_day=today;
 if not found then
  -- Include today's chat turns at rollout, before this user's first reservation.
  select count(*) into n from public.messages m join public.conversations c on c.id=m.conversation_id
   where c.user_id=actor and m.role='user' and m.created_at >= (today::timestamp at time zone 'UTC');
 end if;
 if p_consume then
  if n >= p_limit then
   return jsonb_build_object('status','quota_exceeded','used',n);
  end if;
  n := n + 1;
  insert into private.ai_daily_usage(user_id,usage_day,used) values(actor,today,n)
    on conflict(user_id) do update set usage_day=excluded.usage_day, used=excluded.used;
 end if;
 return jsonb_build_object('status','ok','used',n);
end;
$$;
revoke all on function private.ai_usage(integer,boolean) from public,anon;
grant execute on function private.ai_usage(integer,boolean) to authenticated;

create function public.ai_usage(p_limit integer,p_consume boolean)
returns jsonb language sql security invoker set search_path = ''
as $$ select private.ai_usage(p_limit,p_consume); $$;
revoke all on function public.ai_usage(integer,boolean) from public,anon;
grant execute on function public.ai_usage(integer,boolean) to authenticated;

create or replace function public.begin_chat_turn(
  p_conversation_id uuid, p_title text, p_question text, p_mode text,
  p_product text, p_version text, p_limit integer
) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  thread uuid := p_conversation_id;
  question_id uuid;
  history jsonb := '[]'::jsonb;
begin
  if thread is not null and not exists (
    select 1 from public.conversations where id=thread and user_id=actor
  ) then
    return jsonb_build_object('status','not_found');
  end if;
  if p_limit is null or p_limit<=0 or (public.ai_usage(p_limit,true)->>'status') <> 'ok' then
    return jsonb_build_object('status','quota_exceeded');
  end if;

  if thread is null then
    insert into public.conversations(user_id, title, product_filter, version_filter)
      values (actor, p_title, p_product, p_version) returning id into thread;
  else
    select coalesce(jsonb_agg(jsonb_build_object('role', t.role, 'content', t.content)
      order by t.created_at, t.id), '[]'::jsonb) into history
    from (
      select id, role, left(content, 600) as content, created_at
      from public.messages where conversation_id = thread and status <> 'error'
      order by created_at desc, id desc limit 6
    ) t;
  end if;
  insert into public.messages(conversation_id, role, mode, status, content)
    values (thread, 'user', p_mode, 'answered', p_question) returning id into question_id;
  return jsonb_build_object('status','ok','conversationId',thread,
    'userMessageId',question_id,'history',history);
end;
$$;
