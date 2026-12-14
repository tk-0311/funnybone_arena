-- Allow versioned Nonchalant prompt outputs to compete in Arena experiments.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

-- Private, immutable receipts prevent a later caption update from changing its
-- reviewed text, owner, image or source. The save boundary trusts superadmins;
-- Nonchalant verifies the completed job before invoking it on the user's behalf.
create table arena_private.experiment_prompt_captions (
  caption_id uuid primary key references public.captions(id) on delete cascade,
  owner_id uuid not null references public.profiles(id) on delete cascade,
  image_id uuid not null,
  caption_text text not null,
  provenance jsonb not null
);
create index arena_experiment_prompt_captions_owner_idx on arena_private.experiment_prompt_captions(owner_id);
alter table arena_private.experiment_prompt_captions enable row level security;
revoke all on arena_private.experiment_prompt_captions from public,anon,authenticated;

create function arena_private.save_prompt_captions(
  p_job_id uuid,p_chain_id uuid,p_chain_revision integer,p_step_id uuid,p_captions jsonb
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  caller_id uuid; caption jsonb; source jsonb; row_count integer; image_ids uuid[]; matched integer;
  uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
begin
  caller_id:=arena_private.require_superadmin();
  if p_job_id is null or p_chain_id is null or p_chain_revision is null or p_chain_revision<1
    or p_step_id is null or jsonb_typeof(p_captions) is distinct from 'array' then
    raise exception 'ARENA_PROMPT_INVALID_CAPTIONS' using errcode='22023';
  end if;
  row_count:=jsonb_array_length(p_captions);
  if row_count not between 1 and 112 then
    raise exception 'ARENA_PROMPT_INVALID_CAPTIONS' using errcode='22023';
  end if;
  for caption in select value from jsonb_array_elements(p_captions) loop
    if jsonb_typeof(caption) is distinct from 'object' or caption-array['id','imageId','content']<>'{}'::jsonb
      or jsonb_typeof(caption->'id') is distinct from 'string' or (caption->>'id') !~ uuid_pattern
      or jsonb_typeof(caption->'imageId') is distinct from 'string' or (caption->>'imageId') !~ uuid_pattern
      or jsonb_typeof(caption->'content') is distinct from 'string'
      or length(caption->>'content')>4000 or (caption->>'content') !~ '[^[:space:]]' then
      raise exception 'ARENA_PROMPT_INVALID_CAPTIONS' using errcode='22023';
    end if;
  end loop;
  select array_agg(distinct requested."imageId" order by requested."imageId"),count(distinct requested.id)
  into image_ids,matched
  from jsonb_to_recordset(p_captions) requested(id uuid,"imageId" uuid,content text);
  if matched<>row_count or cardinality(image_ids)>28 or exists (
    select 1 from jsonb_to_recordset(p_captions) requested(id uuid,"imageId" uuid,content text)
    group by requested."imageId" having count(*)>4 or
      count(distinct regexp_replace(requested.content,'^[[:space:]]+|[[:space:]]+$','','g'))<>count(*)
  ) then raise exception 'ARENA_PROMPT_INVALID_CAPTIONS' using errcode='22023'; end if;

  select count(*) into matched from (
    select i.id from public.images i
    where i.id=any(image_ids) and (i.is_public is true or i.is_common_use is true)
      and i.url ~ '^https://[^/@?#[:space:]]+([/?#]|$)'
    order by i.id for share of i
  ) eligible;
  if matched<>cardinality(image_ids) then
    raise exception 'ARENA_PROMPT_IMAGE_UNAVAILABLE' using errcode='22023';
  end if;
  perform arena_private.require_superadmin();
  source:=jsonb_build_object('jobId',p_job_id,'chainId',p_chain_id,'chainRevision',p_chain_revision,'stepId',p_step_id);

  -- A conflicting existing caption acquires a receipt only if it was created
  -- in this transaction. A replay verifies the receipt already written for it.
  with inputs as materialized (
    select requested.* from jsonb_to_recordset(p_captions) requested(id uuid,"imageId" uuid,content text)
  ), inserted as (
    insert into public.captions(id,image_id,content,is_public,profile_id,created_by_user_id,modified_by_user_id,metadata)
    select id,"imageId",content,false,caller_id,caller_id,caller_id,jsonb_build_object('arena_prompt',source)
    from inputs order by id on conflict(id) do nothing returning id
  )
  insert into arena_private.experiment_prompt_captions(caption_id,owner_id,image_id,caption_text,provenance)
  select inputs.id,caller_id,inputs."imageId",inputs.content,source
  from inputs join inserted using(id) order by inputs.id;

  select count(*) into matched from (
    select c.id from jsonb_to_recordset(p_captions) requested(id uuid,"imageId" uuid,content text)
    join public.captions c on c.id=requested.id and c.image_id=requested."imageId" and c.content=requested.content
    join arena_private.experiment_prompt_captions receipt on receipt.caption_id=c.id and receipt.owner_id=caller_id
      and receipt.image_id=c.image_id and receipt.caption_text=c.content and receipt.provenance=source
    where c.profile_id=caller_id and c.created_by_user_id=caller_id and c.metadata->'arena_prompt'=source
    order by c.id for share of c,receipt
  ) verified;
  if matched<>row_count then
    raise exception 'ARENA_PROMPT_CAPTION_CONFLICT' using errcode='23505';
  end if;
  return p_captions;
end $$;

create function public.arena_save_prompt_captions(
  p_job_id uuid,p_chain_id uuid,p_chain_revision integer,p_step_id uuid,p_captions jsonb
) returns jsonb language sql security invoker set search_path='' as $$
  select arena_private.save_prompt_captions(p_job_id,p_chain_id,p_chain_revision,p_step_id,p_captions)
$$;

revoke all on function arena_private.save_prompt_captions(uuid,uuid,integer,uuid,jsonb),
  public.arena_save_prompt_captions(uuid,uuid,integer,uuid,jsonb) from public,anon,authenticated;
grant execute on function arena_private.save_prompt_captions(uuid,uuid,integer,uuid,jsonb),
  public.arena_save_prompt_captions(uuid,uuid,integer,uuid,jsonb) to authenticated;

create or replace function arena_private.validate_experiment_settings(p_settings jsonb) returns void
language plpgsql immutable security invoker set search_path='' as $$
declare source jsonb;
begin
  if jsonb_typeof(p_settings) is distinct from 'object'
    or p_settings-array['note','a','b','allowImageReuse']<>'{}'::jsonb
    or jsonb_typeof(p_settings->'note') is distinct from 'string'
    or (p_settings ? 'allowImageReuse' and jsonb_typeof(p_settings->'allowImageReuse') is distinct from 'boolean')
    or length(p_settings->>'note')>4000 or octet_length(p_settings::text)>950000 then
    raise exception 'ARENA_EXPERIMENT_INVALID_SETTINGS' using errcode='22023';
  end if;
  for source in select p_settings->'a' union all select p_settings->'b' loop
    if jsonb_typeof(source) is distinct from 'object' then
      raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
    end if;
    case source->>'kind'
      when 'saved' then
        if source-array['kind','sourceId']<>'{}'::jsonb
          or coalesce(source->>'sourceId','') !~ '^(all|(chain|flavor):[1-9][0-9]{0,18})$' then
          raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
        end if;
      when 'generate' then
        if source-array['kind','flavorId','flavorSlug','studyId','definition','fingerprint']<>'{}'::jsonb
          or jsonb_typeof(source->'flavorId') is distinct from 'number'
          or jsonb_typeof(source->'studyId') is distinct from 'number'
          or coalesce(source->>'flavorId','') !~ '^[1-9][0-9]{0,14}$'
          or coalesce(source->>'studyId','') !~ '^[1-9][0-9]{0,14}$'
          or jsonb_typeof(source->'flavorSlug') is distinct from 'string'
          or length(btrim(source->>'flavorSlug')) not between 1 and 200
          or jsonb_typeof(source->'fingerprint') is distinct from 'string'
          or coalesce(source->>'fingerprint','') !~ '^[0-9a-f]{64}$'
          or jsonb_typeof(source->'definition') is distinct from 'object'
          or jsonb_typeof(source->'definition'->'steps') is distinct from 'array' then
          raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
        end if;
        if jsonb_array_length(source->'definition'->'steps') not between 1 and 20
          or exists(select 1 from jsonb_array_elements(source->'definition'->'steps') step
            where jsonb_typeof(step) is distinct from 'object'
              or not (step ?& array['id','order_by','humor_flavor_step_type_id','llm_input_type_id','llm_output_type_id',
                'llm_model_id','llm_system_prompt','llm_user_prompt','llm_temperature','is_hidden'])
              or jsonb_typeof(step->'model') is distinct from 'object'
              or not (step->'model' ?& array['id','provider_model_id','llm_provider_id','is_temperature_supported'])
              or jsonb_typeof(step->'provider') is distinct from 'object'
              or not (step->'provider' ?& array['id','name'])) then
          raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
        end if;
      when 'prompt' then
        if source-array['kind','chainId','chainRevision','stepId','label']<>'{}'::jsonb
          or jsonb_typeof(source->'chainId') is distinct from 'string'
          or coalesce(source->>'chainId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
          or jsonb_typeof(source->'stepId') is distinct from 'string'
          or coalesce(source->>'stepId','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
          or jsonb_typeof(source->'chainRevision') is distinct from 'number'
          or coalesce(source->>'chainRevision','') !~ '^[1-9][0-9]{0,9}$'
          or jsonb_typeof(source->'label') is distinct from 'string'
          or length(source->>'label') not between 1 and 200
          or (source->>'label') !~ '[^[:space:]]' then
          raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
        end if;
        if (source->>'chainRevision')::bigint>2147483647 then
          raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
        end if;
      else
        raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
    end case;
  end loop;
end $$;

create or replace function arena_private.experiment_week_candidates(p_experiment_id uuid, p_revision_id uuid, p_start_day date) returns jsonb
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
        and (v_revision.settings#>>'{a,kind}' in ('generate','prompt') or jsonb_array_length(pool.a)>0)
        and (v_revision.settings#>>'{b,kind}' in ('generate','prompt') or jsonb_array_length(pool.b)>0)
        -- Each list already has distinct trimmed texts. If the two lists are
        -- singletons, compare them directly to avoid a duplicate matchup.
        and (v_revision.settings#>>'{a,kind}' in ('generate','prompt') or v_revision.settings#>>'{b,kind}' in ('generate','prompt')
          or jsonb_array_length(pool.a)>1 or jsonb_array_length(pool.b)>1
          or btrim(pool.a#>>'{0,content}')<>btrim(pool.b#>>'{0,content}'))
      order by i.id limit 28
    )
    select coalesce(jsonb_agg(jsonb_build_object('imageId',id,'imageUrl',url,'a',a,'b',b) order by id),'[]'::jsonb)
    from candidates
  );
end $$;

create or replace function arena_private.publish_experiment_week(
  p_experiment_id uuid,p_revision_id uuid,p_week_id uuid,p_start_day date,p_days jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  caller_id uuid; revision arena_private.experiment_revisions; existing_week arena_private.experiment_weeks;
  planned record; planned_day record; planned_source jsonb; saved_source text;
  prompt_provenance jsonb;
  day_round_id uuid; eligible integer:=0; week_images uuid[]; conflicting_constraint text;
begin
  caller_id:=arena_private.require_superadmin();
  if p_week_id is null or p_revision_id is null then
    raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
  end if;
  perform 1 from arena_private.experiments where id=p_experiment_id for update;
  if not found then raise exception 'ARENA_EXPERIMENT_NOT_FOUND' using errcode='22023'; end if;
  caller_id:=arena_private.require_superadmin();
  select * into existing_week from arena_private.experiment_weeks where id=p_week_id;
  if found then
    if existing_week.experiment_id=p_experiment_id and existing_week.revision_id=p_revision_id
      and existing_week.start_day=p_start_day and existing_week.days=p_days then return p_week_id; end if;
    raise exception 'ARENA_EXPERIMENT_CONFLICT' using errcode='40001';
  end if;

  perform arena_private.validate_experiment_plan(p_start_day,p_days);
  select r.* into revision from arena_private.experiment_revisions r
  where r.experiment_id=p_experiment_id order by r.number desc limit 1;
  if revision.id is distinct from p_revision_id then
    raise exception 'ARENA_EXPERIMENT_REVISION_CHANGED' using errcode='40001';
  end if;
  if p_start_day<(clock_timestamp() at time zone 'America/New_York')::date then
    raise exception 'ARENA_INVALID_DAY' using errcode='22023';
  end if;
  if exists(select 1 from arena_private.experiment_weeks w
    where w.experiment_id=p_experiment_id and p_start_day<w.start_day+7) then
    raise exception 'ARENA_EXPERIMENT_WEEK_CONFLICT' using errcode='22023';
  end if;
  select array_agg(distinct image_id order by image_id) into week_images
  from arena_private.experiment_plan_captions(p_days);
  if not coalesce((revision.settings->>'allowImageReuse')::boolean,false) and exists (
    select 1 from arena_private.experiment_weeks w
    cross join lateral arena_private.experiment_plan_captions(w.days) previous
    where w.experiment_id=p_experiment_id and w.revision_id=p_revision_id and previous.image_id=any(week_images)
  ) then
    raise exception 'ARENA_EXPERIMENT_IMAGE_REUSED' using errcode='22023';
  end if;

  -- Acquire all caption locks in a consistently ordered pass, then keep the
  -- exact reviewed records locked through promotion and the standard publish.
  for planned in
    select p.*,c.is_public,c.humor_flavor_id,c.llm_prompt_chain_id,c.caption_request_id,
      c.profile_id,c.created_by_user_id,c.metadata
    from arena_private.experiment_plan_captions(p_days) p
    join public.captions c on c.id=p.caption_id and c.image_id=p.image_id and c.content=p.caption_text
    join public.images i on i.id=c.image_id and i.url=p.image_url
    where (i.is_public is true or i.is_common_use is true)
    order by c.id for update of c for share of i
  loop
    eligible:=eligible+1;
    planned_source:=revision.settings->planned.arm;
    if planned_source->>'kind'='saved' then
      saved_source:=planned_source->>'sourceId';
      if planned.job_id is not null or planned.is_public is not true
        or not (saved_source='all'
          or saved_source is not distinct from ('flavor:'||planned.humor_flavor_id)
          or saved_source is not distinct from ('chain:'||planned.llm_prompt_chain_id)) then
        raise exception 'ARENA_EXPERIMENT_CONTENT_CHANGED' using errcode='22023';
      end if;
    elsif planned_source->>'kind'='prompt' then
      prompt_provenance:=jsonb_build_object('jobId',planned.job_id,'chainId',(planned_source->>'chainId')::uuid,
        'chainRevision',(planned_source->>'chainRevision')::integer,'stepId',(planned_source->>'stepId')::uuid);
      if planned.job_id is null or planned.profile_id is distinct from caller_id
        or planned.created_by_user_id is distinct from caller_id
        or planned.metadata->'arena_prompt' is distinct from prompt_provenance then
        raise exception 'ARENA_PROMPT_PROOF_INVALID' using errcode='22023';
      end if;
      perform 1 from arena_private.experiment_prompt_captions receipt
      where receipt.caption_id=planned.caption_id and receipt.owner_id=caller_id
        and receipt.image_id=planned.image_id and receipt.caption_text=planned.caption_text
        and receipt.provenance=prompt_provenance
      for share of receipt;
      if not found then raise exception 'ARENA_PROMPT_PROOF_INVALID' using errcode='22023'; end if;
    else
      if planned.humor_flavor_id is distinct from (planned_source->>'flavorId')::bigint then
        raise exception 'ARENA_GENERATION_PROOF_INVALID' using errcode='22023';
      end if;
      perform arena_private.require_experiment_generation(caller_id,planned_source,planned.job_id,
        planned.image_id,planned.caption_id,planned.caption_request_id,planned.llm_prompt_chain_id,week_images);
    end if;
  end loop;
  if eligible<>56 then raise exception 'ARENA_EXPERIMENT_CONTENT_CHANGED' using errcode='22023'; end if;
  perform arena_private.require_superadmin();

  update public.captions c set is_public=true
  from arena_private.experiment_plan_captions(p_days) p
  where c.id=p.caption_id and revision.settings->p.arm->>'kind' in ('generate','prompt') and c.is_public is not true;
  insert into arena_private.experiment_weeks(id,experiment_id,revision_id,start_day,days)
  values(p_week_id,p_experiment_id,p_revision_id,p_start_day,p_days);
  for planned_day in
    select p.day,array_agg(p.caption_id order by p.pair_position,p.arm) as caption_ids
    from arena_private.experiment_plan_captions(p_days) p group by p.day order by p.day
  loop
    day_round_id:=arena_private.publish_round(planned_day.day,planned_day.caption_ids);
    insert into arena_private.experiment_days(round_id,week_id,day) values(day_round_id,p_week_id,planned_day.day);
  end loop;
  return p_week_id;
exception when unique_violation then
  get stacked diagnostics conflicting_constraint=constraint_name;
  if conflicting_constraint='rounds_canonical_day_key' then
    raise exception 'ARENA_DAY_EXISTS' using errcode='23505';
  end if;
  raise;
end $$;

notify pgrst,'reload schema';
commit;
