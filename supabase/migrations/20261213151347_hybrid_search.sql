-- Phase 2 Migration 3: Hybrid search combining semantic, full-text, and exact-code matches via RRF

create or replace function public.hybrid_search(
  query_text text,
  query_embedding extensions.vector(768) default null,
  exact_terms text[] default '{}',
  filter_product text default null,
  filter_version text default null,
  match_count integer default 10,
  candidate_count integer default 40,
  semantic_weight double precision default 1.0,
  full_text_weight double precision default 1.0,
  exact_weight double precision default 1.2,
  rrf_k integer default 50
)
returns table (
  chunk_id uuid,
  document_id uuid,
  document_title text,
  source_url text,
  product text,
  version text,
  doc_type text,
  retrieved_at timestamptz,
  "position" integer,
  heading_path text,
  content text,
  token_count integer,
  semantic_score double precision,
  fts_score double precision,
  exact_score double precision,
  rrf_score double precision
)
language sql
stable
security invoker
set search_path = ''
as $$
  with normalized_params as (
    select
      nullif(trim(query_text), '') as clean_query,
      nullif(trim(filter_product), '') as clean_product,
      nullif(trim(filter_version), '') as clean_version,
      greatest(1, least(coalesce(match_count, 10), 100)) as final_limit,
      greatest(1, least(coalesce(candidate_count, 40), 200)) as leg_limit,
      greatest(1, coalesce(rrf_k, 50)) as k_val,
      coalesce(
        array(
          select distinct trim(t)
          from unnest(coalesce(exact_terms, '{}')) as t
          where nullif(trim(t), '') is not null
        ),
        '{}'::text[]
      ) as clean_terms
  ),
  eligible_chunks as (
    select
      c.id as chunk_id,
      c.document_id,
      d.title as document_title,
      d.source_url,
      d.product,
      d.version,
      d.doc_type,
      d.retrieved_at,
      c.position,
      c.heading_path,
      c.content,
      c.token_count,
      c.embedding,
      c.fts
    from public.chunks c
    join public.documents d on d.id = c.document_id
    cross join normalized_params p
    where d.status = 'ready'
      and (p.clean_product is null or lower(d.product) = lower(p.clean_product))
      and (p.clean_version is null or lower(d.version) = lower(p.clean_version))
  ),
  semantic as (
    select
      ec.chunk_id,
      (1.0 - (ec.embedding operator(extensions.<=>) query_embedding))::double precision as score,
      row_number() over (order by ec.embedding operator(extensions.<=>) query_embedding asc)::integer as rank
    from eligible_chunks ec
    cross join normalized_params p
    where query_embedding is not null
      and semantic_weight > 0.0
      and ec.embedding is not null
    order by ec.embedding operator(extensions.<=>) query_embedding asc
    limit (select leg_limit from normalized_params)
  ),
  fts_query as (
    select
      case
        when clean_query is null then null::tsquery
        else websearch_to_tsquery('english', clean_query)
      end as tsq
    from normalized_params
  ),
  full_text as (
    select
      ec.chunk_id,
      ts_rank_cd(ec.fts, fq.tsq)::double precision as score,
      row_number() over (order by ts_rank_cd(ec.fts, fq.tsq) desc)::integer as rank
    from eligible_chunks ec
    cross join fts_query fq
    where full_text_weight > 0.0
      and fq.tsq is not null
      and ec.fts @@ fq.tsq
    order by ts_rank_cd(ec.fts, fq.tsq) desc
    limit (select leg_limit from normalized_params)
  ),
  exact_candidates as (
    select
      ec.chunk_id,
      case
        when cardinality(p.clean_terms) > 0 then (
          select
            (
              count(*) filter (
                where (length(term) < 3 or ec.content ilike '%' || term || '%' or ec.heading_path ilike '%' || term || '%')
                  and (
                    ec.content ~* ('(^|[^[:alnum:]_])' || regexp_replace(term, '([^[:alnum:]_-])', '\\\1', 'g') || '([^[:alnum:]_]|$)')
                    or ec.heading_path ~* ('(^|[^[:alnum:]_])' || regexp_replace(term, '([^[:alnum:]_-])', '\\\1', 'g') || '([^[:alnum:]_]|$)')
                  )
              )::double precision / greatest(count(*), 1)::double precision
            )
            + coalesce(
                max(extensions.word_similarity(term, ec.content)) * 0.1,
                0.0
              )
          from unnest(p.clean_terms) as term
        )
        when p.clean_query is not null then
          case
            when extensions.word_similarity(p.clean_query, ec.content) >= 0.30
              then extensions.word_similarity(p.clean_query, ec.content)::double precision
            else 0.0
          end
        else 0.0
      end as score
    from eligible_chunks ec
    cross join normalized_params p
    where exact_weight > 0.0
      and (
        (
          cardinality(p.clean_terms) > 0
          and exists (
            select 1
            from unnest(p.clean_terms) as term
            where (length(term) < 3 or ec.content ilike '%' || term || '%' or ec.heading_path ilike '%' || term || '%')
              and (
                ec.content ~* ('(^|[^[:alnum:]_])' || regexp_replace(term, '([^[:alnum:]_-])', '\\\1', 'g') || '([^[:alnum:]_]|$)')
                or ec.heading_path ~* ('(^|[^[:alnum:]_])' || regexp_replace(term, '([^[:alnum:]_-])', '\\\1', 'g') || '([^[:alnum:]_]|$)')
              )
          )
        )
        or (
          cardinality(p.clean_terms) = 0
          and p.clean_query is not null
          and extensions.word_similarity(p.clean_query, ec.content) >= 0.30
        )
      )
  ),
  exact_code as (
    select
      chunk_id,
      score,
      row_number() over (order by score desc)::integer as rank
    from exact_candidates
    where score > 0.0
    order by score desc
    limit (select leg_limit from normalized_params)
  ),
  fused as (
    select
      coalesce(s.chunk_id, f.chunk_id, e.chunk_id) as chunk_id,
      s.score as semantic_score,
      f.score as fts_score,
      e.score as exact_score,
      (
        coalesce(semantic_weight / (p.k_val + s.rank), 0.0) +
        coalesce(full_text_weight / (p.k_val + f.rank), 0.0) +
        coalesce(exact_weight / (p.k_val + e.rank), 0.0)
      )::double precision as rrf_score
    from semantic s
    full outer join full_text f on f.chunk_id = s.chunk_id
    full outer join exact_code e on e.chunk_id = coalesce(s.chunk_id, f.chunk_id)
    cross join normalized_params p
  )
  select
    ec.chunk_id,
    ec.document_id,
    ec.document_title,
    ec.source_url,
    ec.product,
    ec.version,
    ec.doc_type,
    ec.retrieved_at,
    ec.position,
    ec.heading_path,
    ec.content,
    ec.token_count,
    fused.semantic_score,
    fused.fts_score,
    fused.exact_score,
    fused.rrf_score
  from fused
  join eligible_chunks ec on ec.chunk_id = fused.chunk_id
  order by
    fused.rrf_score desc,
    fused.semantic_score desc nulls last,
    fused.fts_score desc nulls last,
    ec.document_id,
    ec.position
  limit (select final_limit from normalized_params);
$$;

revoke all on function public.hybrid_search(
  text,
  extensions.vector,
  text[],
  text,
  text,
  integer,
  integer,
  double precision,
  double precision,
  double precision,
  integer
) from public, anon;

grant execute on function public.hybrid_search(
  text,
  extensions.vector,
  text[],
  text,
  text,
  integer,
  integer,
  double precision,
  double precision,
  double precision,
  integer
) to authenticated, service_role;
