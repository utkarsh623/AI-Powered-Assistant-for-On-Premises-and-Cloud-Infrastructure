-- One user-scoped transaction before streaming and one after generation.
-- Both functions run under the caller's grants and row-level policies.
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
  -- Serialize quota checks only for this user, never for the duration of the AI call.
  perform 1 from public.profiles where id = actor for no key update;
  if not found then
    raise insufficient_privilege;
  end if;
  if p_limit is null or p_limit <= 0 or (
    select count(*) from public.messages m
    join public.conversations c on c.id = m.conversation_id
    where c.user_id = actor and m.role = 'user'
      and m.created_at >= date_trunc('day', now(), 'UTC')
  ) >= p_limit then
    return jsonb_build_object('status', 'quota_exceeded');
  end if;

  if thread is null then
    insert into public.conversations(user_id, title, product_filter, version_filter)
      values (actor, p_title, p_product, p_version) returning id into thread;
  else
    perform 1 from public.conversations where id = thread and user_id = actor;
    if not found then
      return jsonb_build_object('status', 'not_found');
    end if;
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

create or replace function public.save_chat_answer(
  p_conversation_id uuid, p_mode text, p_status text, p_content text,
  p_latency_ms integer, p_model text, p_verified boolean, p_citations jsonb
) returns uuid
language plpgsql security invoker set search_path = ''
as $$
declare
  answer_id uuid;
begin
  insert into public.messages(conversation_id, role, mode, status, content,
                              latency_ms, model, citations_verified)
    values (p_conversation_id, 'assistant', p_mode, p_status, p_content,
            p_latency_ms, p_model, p_verified)
    returning id into answer_id;
  insert into public.message_citations(message_id, chunk_id, citation_label, rank, score)
    select answer_id, c.chunk_id, c.citation_label, c.rank, c.score
    from jsonb_to_recordset(p_citations)
      as c(chunk_id uuid, citation_label text, rank integer, score double precision);
  return answer_id;
end;
$$;

revoke all on function public.begin_chat_turn(uuid,text,text,text,text,text,integer) from public, anon;
grant execute on function public.begin_chat_turn(uuid,text,text,text,text,text,integer) to authenticated;
revoke all on function public.save_chat_answer(uuid,text,text,text,integer,text,boolean,jsonb) from public, anon;
grant execute on function public.save_chat_answer(uuid,text,text,text,integer,text,boolean,jsonb) to authenticated;
