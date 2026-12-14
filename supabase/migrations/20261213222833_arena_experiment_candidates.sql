-- Plan experiment images independently of the general Arena browsing queue.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create function arena_private.experiment_saved_options(p_image_id uuid, p_source jsonb) returns jsonb
language sql stable security invoker set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', eligible.id, 'content', eligible.content) order by eligible.id),'[]'::jsonb)
  from (
    select distinct on (pg_catalog.btrim(c.content)) c.id,c.content
    from public.captions c
    where c.image_id=p_image_id and c.is_public is true and length(pg_catalog.btrim(c.content))>0
      and p_source->>'kind'='saved'
      and (
        p_source->>'sourceId'='all'
        or p_source->>'sourceId'='chain:'||c.llm_prompt_chain_id::text
        or p_source->>'sourceId'='flavor:'||c.humor_flavor_id::text
      )
    order by pg_catalog.btrim(c.content),c.id
  ) eligible
$$;

create function arena_private.experiment_week_candidates(p_experiment_id uuid, p_revision_id uuid, p_start_day date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_revision arena_private.experiment_revisions;
begin
  perform arena_private.require_superadmin();
  select r.* into v_revision from arena_private.experiment_revisions r
  where r.experiment_id=p_experiment_id order by r.number desc limit 1;
  if v_revision.id is null then raise exception 'ARENA_EXPERIMENT_NOT_FOUND' using errcode='22023'; end if;
  if v_revision.id is distinct from p_revision_id then raise exception 'ARENA_EXPERIMENT_CONFLICT' using errcode='40001'; end if;
  if p_start_day is null or not isfinite(p_start_day)
    or p_start_day<(statement_timestamp() at time zone 'America/New_York')::date or p_start_day>date '9999-12-24' then
    raise exception 'ARENA_INVALID_DAY' using errcode='22023';
  end if;
  if exists(select 1 from arena_private.rounds where canonical_day between p_start_day and p_start_day+6) then
    raise exception 'ARENA_DAY_EXISTS' using errcode='23505';
  end if;

  return (
    with used_images as materialized (
      select distinct p.image_id from arena_private.experiment_weeks w
      cross join lateral arena_private.experiment_plan_captions(w.days) p
      where w.experiment_id=p_experiment_id and w.revision_id=p_revision_id
        and not coalesce((v_revision.settings->>'allowImageReuse')::boolean,false)
    ), candidates as (
      select i.id,i.url,pool.a,pool.b
      from public.images i
      cross join lateral (
        select arena_private.experiment_saved_options(i.id,v_revision.settings->'a') a,
          arena_private.experiment_saved_options(i.id,v_revision.settings->'b') b
        offset 0
      ) pool
      where (i.is_public is true or i.is_common_use is true)
        and i.url ~ '^https://[^/@?#[:space:]]+([/?#]|$)'
        and not exists(select 1 from used_images u where u.image_id=i.id)
        and (v_revision.settings#>>'{a,kind}'='generate' or jsonb_array_length(pool.a)>0)
        and (v_revision.settings#>>'{b,kind}'='generate' or jsonb_array_length(pool.b)>0)
        -- Each list already has distinct trimmed texts. If the two lists are
        -- singletons, compare them directly to avoid a duplicate matchup.
        and (v_revision.settings#>>'{a,kind}'='generate' or v_revision.settings#>>'{b,kind}'='generate'
          or jsonb_array_length(pool.a)>1 or jsonb_array_length(pool.b)>1
          or btrim(pool.a#>>'{0,content}')<>btrim(pool.b#>>'{0,content}'))
      order by i.id limit 28
    )
    select coalesce(jsonb_agg(jsonb_build_object('imageId',id,'imageUrl',url,'a',a,'b',b) order by id),'[]'::jsonb)
    from candidates
  );
end $$;

create function public.arena_experiment_week_candidates(p_experiment_id uuid, p_revision_id uuid, p_start_day date) returns jsonb
language sql stable security invoker set search_path='' as $$
  select arena_private.experiment_week_candidates(p_experiment_id,p_revision_id,p_start_day)
$$;

revoke all on function arena_private.experiment_saved_options(uuid,jsonb),
  arena_private.experiment_week_candidates(uuid,uuid,date), public.arena_experiment_week_candidates(uuid,uuid,date)
  from public,anon,authenticated;
grant execute on function arena_private.experiment_week_candidates(uuid,uuid,date), public.arena_experiment_week_candidates(uuid,uuid,date)
  to authenticated;
notify pgrst,'reload schema';
commit;
