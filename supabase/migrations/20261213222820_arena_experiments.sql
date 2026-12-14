-- Versioned Arena experiments reuse public daily brackets while freezing the
-- caption IDs used to attribute each direct preference to its authored side.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create table arena_private.experiments (
  id uuid primary key,
  name text not null,
  target_weeks integer not null check(target_weeks between 1 and 52),
  minimum_voters integer not null check(minimum_voters between 1 and 1000000),
  export_salt uuid not null default gen_random_uuid(),
  created_at timestamptz not null default clock_timestamp()
);
create table arena_private.experiment_revisions (
  id uuid primary key,
  experiment_id uuid not null references arena_private.experiments(id) on delete cascade,
  number integer not null check(number>0),
  settings jsonb not null,
  unique(experiment_id,number),
  unique(experiment_id,id)
);
create table arena_private.experiment_weeks (
  id uuid primary key,
  experiment_id uuid not null,
  revision_id uuid not null,
  start_day date not null,
  days jsonb not null,
  unique(experiment_id,start_day),
  foreign key(experiment_id,revision_id)
    references arena_private.experiment_revisions(experiment_id,id) on delete cascade
);
create index arena_experiment_weeks_revision_idx on arena_private.experiment_weeks(experiment_id,revision_id);
create table arena_private.experiment_days (
  round_id uuid primary key references arena_private.rounds(id) on delete cascade,
  week_id uuid not null references arena_private.experiment_weeks(id) on delete cascade,
  day date not null,
  unique(week_id,day)
);
create table arena_private.experiment_generation_batches (
  owner_id uuid not null references public.profiles(id) on delete cascade,
  idempotency_key uuid not null,
  study_id bigint not null,
  study_image_set_id bigint not null unique,
  image_ids uuid[] not null,
  primary key(owner_id,idempotency_key)
);
alter table arena_private.experiments enable row level security;
alter table arena_private.experiment_revisions enable row level security;
alter table arena_private.experiment_weeks enable row level security;
alter table arena_private.experiment_days enable row level security;
alter table arena_private.experiment_generation_batches enable row level security;
revoke all on arena_private.experiments,arena_private.experiment_revisions,
  arena_private.experiment_weeks,arena_private.experiment_days,arena_private.experiment_generation_batches
  from public,anon,authenticated;

create function arena_private.validate_experiment_settings(p_settings jsonb) returns void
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
      else
        raise exception 'ARENA_EXPERIMENT_INVALID_SOURCE' using errcode='22023';
    end case;
  end loop;
end $$;

create function arena_private.experiment_summary(p_experiment_id uuid) returns jsonb
language sql stable security invoker set search_path='' as $$
  select jsonb_build_object('id',e.id,'name',e.name,'targetWeeks',e.target_weeks,
    'minimumVoters',e.minimum_voters,'activeRevisionId',(
      select r.id from arena_private.experiment_revisions r where r.experiment_id=e.id
      order by r.number desc limit 1))
  from arena_private.experiments e where e.id=p_experiment_id
$$;

create function arena_private.list_experiments() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform arena_private.require_superadmin();
  return (select coalesce(jsonb_agg(arena_private.experiment_summary(e.id) order by e.created_at desc,e.id),'[]'::jsonb)
    from arena_private.experiments e);
end $$;

create function arena_private.create_experiment(
  p_id uuid,p_name text,p_target_weeks integer,p_minimum_voters integer,p_revision jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
begin
  perform arena_private.require_superadmin();
  if p_id is null or p_name is null or length(btrim(p_name)) not between 1 and 100
    or p_target_weeks is null or p_target_weeks not between 1 and 52
    or p_minimum_voters is null or p_minimum_voters not between 1 and 1000000 then
    raise exception 'ARENA_EXPERIMENT_INVALID_SETTINGS' using errcode='22023';
  end if;
  perform arena_private.validate_experiment_settings(p_revision);
  insert into arena_private.experiments(id,name,target_weeks,minimum_voters)
  values(p_id,btrim(p_name),p_target_weeks,p_minimum_voters) on conflict(id) do nothing;
  if found then
    insert into arena_private.experiment_revisions(id,experiment_id,number,settings) values(p_id,p_id,1,p_revision);
  elsif not exists(select 1 from arena_private.experiments e
    join arena_private.experiment_revisions r on r.experiment_id=e.id and r.number=1
    where e.id=p_id and e.name=btrim(p_name) and e.target_weeks=p_target_weeks
      and e.minimum_voters=p_minimum_voters and r.settings=p_revision) then
    raise exception 'ARENA_EXPERIMENT_CONFLICT' using errcode='40001';
  end if;
  return p_id;
end $$;

create function arena_private.revise_experiment(
  p_experiment_id uuid,p_revision_id uuid,p_expected_revision_id uuid,p_revision jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare active_revision arena_private.experiment_revisions;
begin
  perform arena_private.require_superadmin();
  perform arena_private.validate_experiment_settings(p_revision);
  if p_revision_id is null or p_expected_revision_id is null or p_revision_id=p_expected_revision_id
    or length(btrim(p_revision->>'note'))=0 then
    raise exception 'ARENA_EXPERIMENT_INVALID_SETTINGS' using errcode='22023';
  end if;
  perform 1 from arena_private.experiments where id=p_experiment_id for update;
  if not found then raise exception 'ARENA_EXPERIMENT_NOT_FOUND' using errcode='22023'; end if;
  perform arena_private.require_superadmin();
  if exists(select 1 from arena_private.experiment_revisions r
    join arena_private.experiment_revisions previous on previous.experiment_id=r.experiment_id and previous.number=r.number-1
    where r.id=p_revision_id and r.experiment_id=p_experiment_id and r.settings=p_revision and previous.id=p_expected_revision_id) then
    return p_revision_id;
  end if;
  select r.* into active_revision from arena_private.experiment_revisions r
  where r.experiment_id=p_experiment_id order by r.number desc limit 1;
  if active_revision.id is distinct from p_expected_revision_id then
    raise exception 'ARENA_EXPERIMENT_REVISION_CHANGED' using errcode='40001';
  end if;
  if exists(select 1 from arena_private.experiment_revisions where id=p_revision_id) then
    raise exception 'ARENA_EXPERIMENT_CONFLICT' using errcode='40001';
  end if;
  insert into arena_private.experiment_revisions(id,experiment_id,number,settings)
  values(p_revision_id,p_experiment_id,active_revision.number+1,p_revision);
  return p_revision_id;
end $$;

create function arena_private.experiment_plan_captions(p_days jsonb)
returns table(day date,pair_position integer,arm text,image_id uuid,image_url text,caption_id uuid,caption_text text,job_id uuid)
language sql immutable security invoker set search_path='' as $$
  select (d.value->>'day')::date,p.ordinality::integer,case c.ordinality when 1 then 'a' else 'b' end,
    (p.value->>'imageId')::uuid,p.value->>'imageUrl',(c.value->>'id')::uuid,c.value->>'content',(c.value->>'jobId')::uuid
  from jsonb_array_elements(p_days) d(value)
  cross join lateral jsonb_array_elements(d.value->'pairs') with ordinality p(value,ordinality)
  cross join lateral jsonb_array_elements(p.value->'captions') with ordinality c(value,ordinality)
$$;

create function arena_private.validate_experiment_plan(p_start_day date,p_days jsonb) returns void
language plpgsql immutable security invoker set search_path='' as $$
declare d record; pair jsonb; caption jsonb;
begin
  if p_start_day is null or not isfinite(p_start_day) or p_start_day not between date '2000-01-01' and date '9999-12-24'
    or jsonb_typeof(p_days) is distinct from 'array' or octet_length(p_days::text)>1300000 then
    raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
  end if;
  if jsonb_array_length(p_days)<>7 then
    raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
  end if;
  for d in select value,ordinality from jsonb_array_elements(p_days) with ordinality loop
    if jsonb_typeof(d.value) is distinct from 'object' or d.value-array['day','pairs']<>'{}'::jsonb
      or jsonb_typeof(d.value->'day') is distinct from 'string'
      or d.value->>'day' is distinct from to_char(p_start_day+(d.ordinality::integer-1),'YYYY-MM-DD')
      or jsonb_typeof(d.value->'pairs') is distinct from 'array' then
      raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
    end if;
    if jsonb_array_length(d.value->'pairs')<>4 then
      raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
    end if;
    for pair in select value from jsonb_array_elements(d.value->'pairs') loop
      if jsonb_typeof(pair) is distinct from 'object' or pair-array['imageId','imageUrl','captions']<>'{}'::jsonb
        or jsonb_typeof(pair->'imageId') is distinct from 'string'
        or jsonb_typeof(pair->'imageUrl') is distinct from 'string'
        or coalesce(pair->>'imageUrl','') !~ '^https://'
        or jsonb_typeof(pair->'captions') is distinct from 'array' then
        raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
      end if;
      perform (pair->>'imageId')::uuid;
      if jsonb_array_length(pair->'captions')<>2 then
        raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
      end if;
      for caption in select value from jsonb_array_elements(pair->'captions') loop
        if jsonb_typeof(caption) is distinct from 'object' or caption-array['id','content','jobId']<>'{}'::jsonb
          or jsonb_typeof(caption->'id') is distinct from 'string'
          or jsonb_typeof(caption->'content') is distinct from 'string'
          or length(btrim(caption->>'content'))=0
          or (caption ? 'jobId' and jsonb_typeof(caption->'jobId') is distinct from 'string') then
          raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
        end if;
        perform (caption->>'id')::uuid,(caption->>'jobId')::uuid;
      end loop;
    end loop;
  end loop;
  if (select count(distinct image_id)<>28 or count(distinct caption_id)<>56
    from arena_private.experiment_plan_captions(p_days)) then
    raise exception 'ARENA_EXPERIMENT_INVALID_WEEK' using errcode='22023';
  end if;
end $$;

-- Compare an optional ordered definition against the original worker's task
-- snapshot. Model/provider fields in the submitted definition are subsets of
-- the worker snapshots so irrelevant descriptive fields can change.
create function arena_private.experiment_task_matches(p_task_steps jsonb,p_definition jsonb) returns boolean
language plpgsql immutable security invoker set search_path='' as $$
begin
  if p_definition is null then return true; end if;
  if jsonb_typeof(p_definition->'steps') is distinct from 'array'
    or jsonb_typeof(p_task_steps) is distinct from 'array' then return false; end if;
  if jsonb_array_length(p_definition->'steps')=0
    or jsonb_array_length(p_definition->'steps')<>jsonb_array_length(p_task_steps) then return false; end if;
  return not exists(
    select 1 from jsonb_array_elements(p_definition->'steps') with ordinality expected(value,ordinality)
    join jsonb_array_elements(p_task_steps) with ordinality actual(value,ordinality) using(ordinality)
    where jsonb_typeof(expected.value) is distinct from 'object'
      or not coalesce(actual.value->'step' @> (expected.value-array['model','provider']),false)
      or (expected.value ? 'model' and not coalesce(actual.value->'model' @> (expected.value->'model'),false))
      or (expected.value ? 'provider' and not coalesce(actual.value->'provider' @> (expected.value->'provider'),false))
  );
end $$;

create function arena_private.require_experiment_generation(
  p_user uuid,p_source jsonb,p_job_id uuid,p_image_id uuid,p_caption_id uuid,
  p_caption_request_id bigint,p_prompt_chain_id bigint,p_week_images uuid[]
) returns void language plpgsql security invoker set search_path='' as $$
declare verified boolean;
begin
  if to_regclass('public.caption_generation_jobs') is null
    or to_regclass('public.caption_generation_tasks') is null then
    raise exception 'ARENA_GENERATION_PROOF_UNAVAILABLE' using errcode='22023';
  end if;
  if p_job_id is null then raise exception 'ARENA_GENERATION_PROOF_INVALID' using errcode='22023'; end if;
  execute $verify$
      select true from public.caption_generation_jobs j
      join public.caption_generation_tasks t on t.job_id=j.id
      join arena_private.experiment_generation_batches b on b.owner_id=j.user_id
        and b.idempotency_key::text=j.idempotency_key::text and b.study_id::text=j.request->>'studyId'
        and b.study_image_set_id::text=j.request->>'studyImageSetId'
      where j.id=$1 and j.user_id=$2 and j.request->>'studyId'=$3
        and j.request->>'humorFlavorSlug'=$4 and t.humor_flavor_id=$5
        and t.image_id=$6 and t.status='completed' and $7=any(t.caption_ids)
        and t.caption_request_id=$8 and t.llm_prompt_chain_id=$9
        and arena_private.experiment_task_matches(t.steps,$10)
        and b.image_ids=$11
        and not exists(select 1 from public.caption_generation_tasks pending
          where pending.job_id=j.id and pending.status not in ('completed','failed'))
      limit 1 for share of j,t
  $verify$ into verified using p_job_id,p_user,p_source->>'studyId',p_source->>'flavorSlug',
    (p_source->>'flavorId')::bigint,p_image_id,p_caption_id,p_caption_request_id,p_prompt_chain_id,
    p_source->'definition',p_week_images;
  if verified is not true then raise exception 'ARENA_GENERATION_PROOF_INVALID' using errcode='22023'; end if;
end $$;

create function arena_private.publish_experiment_week(
  p_experiment_id uuid,p_revision_id uuid,p_week_id uuid,p_start_day date,p_days jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  caller_id uuid; revision arena_private.experiment_revisions; existing_week arena_private.experiment_weeks;
  planned record; planned_day record; planned_source jsonb; saved_source text;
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
    select p.*,c.is_public,c.humor_flavor_id,c.llm_prompt_chain_id,c.caption_request_id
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
  where c.id=p.caption_id and revision.settings->p.arm->>'kind'='generate' and c.is_public is not true;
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

create function arena_private.prepare_experiment_generation(
  p_study_id bigint,p_image_ids uuid[],p_idempotency_key uuid
) returns bigint language plpgsql security definer set search_path='' as $$
declare
  caller_id uuid; sorted_images uuid[]; saved arena_private.experiment_generation_batches;
  study_access boolean; image_set_id bigint; valid_set boolean;
begin
  caller_id:=arena_private.require_superadmin();
  if p_study_id is null or p_study_id<=0 or p_idempotency_key is null or cardinality(p_image_ids) is distinct from 28 then
    raise exception 'ARENA_EXPERIMENT_INVALID_GENERATION' using errcode='22023';
  end if;
  if to_regclass('public.studies') is null or to_regclass('public.study_image_sets') is null
    or to_regclass('public.study_image_set_image_mappings') is null
    or to_regclass('public.caption_generation_jobs') is null or to_regclass('public.caption_generation_tasks') is null then
    raise exception 'ARENA_GENERATION_PROOF_UNAVAILABLE' using errcode='22023';
  end if;

  select array_agg(distinct image_id order by image_id) into sorted_images from unnest(p_image_ids) image_id;
  if cardinality(sorted_images)<>28 or array_position(sorted_images,null) is not null then
    raise exception 'ARENA_EXPERIMENT_INVALID_GENERATION' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(caller_id::text||':'||p_idempotency_key::text,0));
  caller_id:=arena_private.require_superadmin();
  execute 'select exists(select 1 from public.studies s where s.id=$1
    and (s.is_private is not true or s.created_by_user_id=$2))'
    into study_access using p_study_id,caller_id;
  if not study_access then raise exception 'ARENA_EXPERIMENT_STUDY_UNAVAILABLE' using errcode='22023'; end if;

  select * into saved from arena_private.experiment_generation_batches
  where owner_id=caller_id and idempotency_key=p_idempotency_key;
  if found then
    if saved.study_id<>p_study_id or saved.image_ids<>sorted_images then
      raise exception 'ARENA_EXPERIMENT_CONFLICT' using errcode='40001';
    end if;
    execute 'select exists(select 1 from public.study_image_sets where id=$1 and created_by_user_id=$2)
      and $3 is not distinct from (select array_agg(image_id order by image_id)
        from public.study_image_set_image_mappings where study_image_set_id=$1)'
      into valid_set using saved.study_image_set_id,caller_id,sorted_images;
    if not valid_set then raise exception 'ARENA_EXPERIMENT_IMAGE_SET_CHANGED' using errcode='22023'; end if;
    return saved.study_image_set_id;
  end if;

  perform id from public.images where id=any(sorted_images)
    and (is_public is true or is_common_use is true) and url~'^https://' order by id for share;
  if (select count(*) from public.images where id=any(sorted_images)
    and (is_public is true or is_common_use is true) and url~'^https://')<>28 then
    raise exception 'ARENA_EXPERIMENT_INELIGIBLE_IMAGE' using errcode='22023';
  end if;
  execute 'insert into public.study_image_sets(slug,description,created_by_user_id,modified_by_user_id)
    values($1,$2,$3,$3) returning id' into image_set_id
    using 'arena-'||left(encode(sha256(convert_to(caller_id::text||':'||p_idempotency_key::text,'UTF8')),'hex'),32),
      'Images selected for an Arena caption experiment',caller_id;
  execute 'insert into public.study_image_set_image_mappings(study_image_set_id,image_id,created_by_user_id,modified_by_user_id)
    select $1,image_id,$2,$2 from unnest($3) image_id' using image_set_id,caller_id,sorted_images;
  insert into arena_private.experiment_generation_batches(owner_id,idempotency_key,study_id,study_image_set_id,image_ids)
  values(caller_id,p_idempotency_key,p_study_id,image_set_id,sorted_images);
  return image_set_id;
end $$;

create function arena_private.verify_experiment_generation(
  p_job_id uuid,p_idempotency_key uuid,p_study_id bigint,p_study_image_set_id bigint,
  p_flavor_id bigint,p_flavor_slug text,p_image_ids uuid[],p_definition jsonb
) returns boolean language plpgsql stable security definer set search_path='' as $$
declare caller_id uuid; valid_job boolean; sorted_images uuid[];
begin
  caller_id:=arena_private.require_superadmin();
  if p_job_id is null or p_idempotency_key is null or p_study_id is null or p_study_image_set_id is null
    or p_flavor_id is null or p_flavor_slug is null or cardinality(p_image_ids) is distinct from 28 then return false; end if;
  if to_regclass('public.caption_generation_jobs') is null or to_regclass('public.caption_generation_tasks') is null then
    raise exception 'ARENA_GENERATION_PROOF_UNAVAILABLE' using errcode='22023';
  end if;
  select array_agg(distinct image_id order by image_id) into sorted_images from unnest(p_image_ids) image_id;
  if cardinality(sorted_images)<>28 or array_position(sorted_images,null) is not null then return false; end if;
  execute $verify$
    select exists(
      select 1 from public.caption_generation_jobs j
      join arena_private.experiment_generation_batches b on b.owner_id=j.user_id and b.idempotency_key::text=j.idempotency_key::text
      where j.id=$1 and b.owner_id=$2 and b.idempotency_key=$3 and b.study_id=$4 and b.study_image_set_id=$5
        and j.request->>'studyId'=$4::text and j.request->>'studyImageSetId'=$5::text
        and j.request->>'humorFlavorSlug'=$6 and b.image_ids=$8
        and $8 is not distinct from (
          select array_agg(t.image_id order by t.image_id)
          from public.caption_generation_tasks t where t.job_id=j.id
        )
        and not exists(select 1 from public.caption_generation_tasks invalid where invalid.job_id=j.id
          and (invalid.humor_flavor_id is distinct from $7 or invalid.status not in ('completed','failed')
            or not arena_private.experiment_task_matches(invalid.steps,$9)))
    )
  $verify$ into valid_job using p_job_id,caller_id,p_idempotency_key,p_study_id,p_study_image_set_id,
    p_flavor_slug,p_flavor_id,sorted_images,p_definition;
  return valid_job;
end $$;

-- Internal query shared by the roll-up and export. Match both displayed
-- positions to the pinned pair before accepting an outcome from that round.
create function arena_private.experiment_direct_votes(p_experiment_id uuid)
returns table(week_id uuid,revision_id uuid,day date,round_id uuid,choice_position smallint,image_id uuid,
  profile_id uuid,displayed_caption_ids uuid[],chosen_caption_id uuid,rejected_caption_id uuid,
  chosen_variant text,accepted_at timestamptz,neither_funny boolean)
language sql stable security invoker set search_path='' as $$
  with available_days as materialized (
    select w.id,w.revision_id,w.start_day,w.days,d.day,d.round_id
    from arena_private.experiment_weeks w
    join arena_private.experiment_days d on d.week_id=w.id
    join arena_private.rounds r on r.id=d.round_id and r.status='published'
    where w.experiment_id=p_experiment_id and arena_private.available(d.round_id)
  )
  select d.id,d.revision_id,d.day,d.round_id,c.position,(pair.value->>'imageId')::uuid,
    attempt.profile_id,array[left_entry.caption_id,right_entry.caption_id],chosen.caption_id,
    case when chosen.id=left_entry.id then right_entry.caption_id else left_entry.caption_id end,
    case when chosen.caption_id=pinned.a_id then 'a' else 'b' end,c.accepted_at,c.neither_funny
  from available_days d
  join arena_private.attempts attempt on attempt.round_id=d.round_id
  join arena_private.choices c on c.attempt_id=attempt.id and c.comparison_type='same_image' and c.position between 1 and 4
  join arena_private.entries left_entry on left_entry.id=c.entry_a and left_entry.round_id=d.round_id
  join arena_private.entries right_entry on right_entry.id=c.entry_b and right_entry.round_id=d.round_id
  join arena_private.entries chosen on chosen.id=c.selected_entry_id and chosen.round_id=d.round_id
  cross join lateral jsonb_array_elements((d.days->(d.day-d.start_day))->'pairs') with ordinality pair(value,ordinality)
  cross join lateral (
    select (pair.value#>>'{captions,0,id}')::uuid as a_id,(pair.value#>>'{captions,1,id}')::uuid as b_id
  ) pinned
  where pair.ordinality=c.position
    and ((left_entry.caption_id=pinned.a_id and right_entry.caption_id=pinned.b_id)
      or (left_entry.caption_id=pinned.b_id and right_entry.caption_id=pinned.a_id))
$$;

create function arena_private.redact_experiment_pairs(p_pairs jsonb) returns jsonb
language sql immutable security invoker set search_path='' as $$
  select jsonb_agg(jsonb_build_object('imageId',pair.value->'imageId','imageUrl',null,
    'captions',(select jsonb_agg(jsonb_set(caption.value,'{content}','null'::jsonb) order by caption.ordinality)
      from jsonb_array_elements(pair.value->'captions') with ordinality caption(value,ordinality))) order by pair.ordinality)
  from jsonb_array_elements(p_pairs) with ordinality pair(value,ordinality)
$$;

create function arena_private.experiment_detail(p_experiment_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare summary jsonb;
begin
  perform arena_private.require_superadmin();
  summary:=arena_private.experiment_summary(p_experiment_id);
  if summary is null then raise exception 'ARENA_EXPERIMENT_NOT_FOUND' using errcode='22023'; end if;
  return (
    with votes as materialized (select * from arena_private.experiment_direct_votes(p_experiment_id)),
    weeks as materialized (select * from arena_private.experiment_weeks where experiment_id=p_experiment_id),
    revisions as materialized (select * from arena_private.experiment_revisions where experiment_id=p_experiment_id),
    round_availability as materialized (
      select d.week_id,d.day,d.round_id,(r.status='published' and arena_private.available(r.id)) as available
      from weeks w join arena_private.experiment_days d on d.week_id=w.id
      join arena_private.rounds r on r.id=d.round_id
    ),
    daily_counts as (
      select round_id,count(*) filter(where chosen_variant='a') a,count(*) filter(where chosen_variant='b') b,
        count(*) filter(where neither_funny is true) neither,count(neither_funny) rated,count(distinct profile_id) voters
      from votes group by round_id
    ), week_counts as (
      select week_id,count(*) filter(where chosen_variant='a') a,count(*) filter(where chosen_variant='b') b,
        count(distinct profile_id) voters from votes group by week_id
    ), revision_counts as (
      select revision_id,count(*) filter(where chosen_variant='a') a,count(*) filter(where chosen_variant='b') b,
        count(distinct profile_id) voters from votes group by revision_id
    )
    select summary||jsonb_build_object(
      'revisions',coalesce((select jsonb_agg(jsonb_build_object(
        'id',r.id,'number',r.number,'settings',r.settings) order by r.number) from revisions r),'[]'::jsonb),
      'weeks',coalesce((select jsonb_agg(jsonb_build_object(
        'id',w.id,'revisionId',w.revision_id,'startDay',w.start_day,
        'a',coalesce(wc.a,0),'b',coalesce(wc.b,0),'uniqueVoters',coalesce(wc.voters,0),
        'days',(select jsonb_agg(jsonb_build_object(
          'day',d.day,'roundId',d.round_id,'available',d.available,
          'pairs',case when d.available then (w.days->(d.day-w.start_day))->'pairs'
            else arena_private.redact_experiment_pairs((w.days->(d.day-w.start_day))->'pairs') end,
          'a',coalesce(dc.a,0),'b',coalesce(dc.b,0),'neitherFunny',coalesce(dc.neither,0),
          'rated',coalesce(dc.rated,0),'uniqueVoters',coalesce(dc.voters,0)) order by d.day)
          from round_availability d left join daily_counts dc on dc.round_id=d.round_id where d.week_id=w.id)
        ) order by w.start_day) from weeks w left join week_counts wc on wc.week_id=w.id),'[]'::jsonb),
      'revisionResults',coalesce((select jsonb_agg(jsonb_build_object(
        'revisionId',r.id,'a',coalesce(rc.a,0),'b',coalesce(rc.b,0),'uniqueVoters',coalesce(rc.voters,0))
        order by r.number) from revisions r left join revision_counts rc on rc.revision_id=r.id),'[]'::jsonb)
    )
  );
end $$;

create function arena_private.export_experiment(p_experiment_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare manifest jsonb; salt uuid;
begin
  manifest:=arena_private.experiment_detail(p_experiment_id);
  select export_salt into salt from arena_private.experiments where id=p_experiment_id;
  return jsonb_build_object('experiment',manifest,'votes',coalesce((
    select jsonb_agg(jsonb_build_object('weekId',v.week_id,'revisionId',v.revision_id,
      'day',v.day,'roundId',v.round_id,'position',v.choice_position,'imageId',v.image_id,
      'participantId',encode(sha256(convert_to(salt::text||':'||v.profile_id::text,'UTF8')),'hex'),
      'displayedCaptionIds',v.displayed_caption_ids,'chosenCaptionId',v.chosen_caption_id,
      'rejectedCaptionId',v.rejected_caption_id,'chosenVariant',v.chosen_variant,
      'acceptedAt',v.accepted_at,'neitherFunny',v.neither_funny)
      order by v.accepted_at,v.round_id,v.choice_position,v.profile_id)
    from arena_private.experiment_direct_votes(p_experiment_id) v),'[]'::jsonb));
end $$;

-- Started experiments keep the original lineup and variant mapping. Existing
-- closed visibility and analytical labeling still use their own RPCs.
create or replace function arena_private.update_round(
  p_round_id uuid,p_day date,p_caption_ids uuid[],p_expected_revision integer,p_expected_pairs jsonb
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_round arena_private.rounds;
  v_valid integer; v_images integer; v_pairs jsonb;
begin
  perform arena_private.require_superadmin();
  select * into v_round from arena_private.rounds where id=p_round_id and status<>'draft' for update;
  perform arena_private.require_superadmin();
  if v_round.id is null then raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023'; end if;
  if p_expected_revision is distinct from v_round.revision then raise exception 'ARENA_CONFLICT' using errcode='40001'; end if;
  -- start_round takes a share lock before creating an attempt. Both paths must
  -- finish their authorization and recheck state after any lock wait.
  if v_round.status<>'published' or v_round.closes_at<=clock_timestamp()
    or exists(select 1 from arena_private.experiment_days d where d.round_id=p_round_id)
    or exists(select 1 from arena_private.attempts where round_id=p_round_id) then
    raise exception 'ARENA_ROUND_LOCKED' using errcode='22023';
  end if;
  if p_day is null or not isfinite(p_day)
    or ((p_day+1)::timestamp at time zone 'America/New_York')<=clock_timestamp() then
    raise exception 'ARENA_INVALID_DATE' using errcode='22023';
  end if;
  if p_caption_ids is null or cardinality(p_caption_ids)<>8 or array_position(p_caption_ids,null) is not null
    or array_ndims(p_caption_ids)<>1 or array_lower(p_caption_ids,1)<>1
    or (select count(distinct id) from unnest(p_caption_ids) as x(id))<>8 then
    raise exception 'ARENA_INVALID_CONTENT' using errcode='22023';
  end if;
  perform c.id from public.captions c join public.images i on i.id=c.image_id
    where c.id=any(p_caption_ids) order by c.id for share of c,i;
  select count(*),count(distinct c.image_id) into v_valid,v_images from unnest(p_caption_ids) ids(id)
    join public.captions c on c.id=ids.id join public.images i on i.id=c.image_id
    where c.is_public is true and length(btrim(c.content))>0
      and (i.is_public is true or i.is_common_use is true) and i.url ~ '^https://';
  if v_valid<>8 or v_images<>4 then raise exception 'ARENA_INVALID_CONTENT' using errcode='22023'; end if;
  if exists(select 1 from generate_series(1,4) g(n)
    join public.captions a on a.id=p_caption_ids[(g.n-1)*2+1]
    join public.captions b on b.id=p_caption_ids[(g.n-1)*2+2]
    where a.image_id<>b.image_id or btrim(a.content)=btrim(b.content)) then
    raise exception 'ARENA_INVALID_CONTENT' using errcode='22023';
  end if;
  -- Compare exactly what was reviewed while the current content is locked.
  select jsonb_agg(jsonb_build_object('imageId',a.image_id,'imageUrl',i.url,
    'captions',jsonb_build_array(jsonb_build_object('id',a.id,'content',a.content),
      jsonb_build_object('id',b.id,'content',b.content))) order by g.n) into v_pairs
    from generate_series(1,4) g(n)
    join public.captions a on a.id=p_caption_ids[(g.n-1)*2+1]
    join public.captions b on b.id=p_caption_ids[(g.n-1)*2+2]
    join public.images i on i.id=a.image_id;
  if v_pairs is distinct from p_expected_pairs then raise exception 'ARENA_CONTENT_CHANGED' using errcode='22023'; end if;
  -- Content locks can wait across a day boundary as well. Recheck the edit
  -- window after all lock waits and immediately before changing the lineup.
  if v_round.closes_at<=clock_timestamp() then raise exception 'ARENA_ROUND_LOCKED' using errcode='22023'; end if;
  if ((p_day+1)::timestamp at time zone 'America/New_York')<=clock_timestamp() then
    raise exception 'ARENA_INVALID_DATE' using errcode='22023';
  end if;
  -- Unique canonical-day constraints reject collisions atomically. Preserve the
  -- round identity and its telemetry. Only unplayed entry lineups can change.
  update arena_private.rounds set canonical_day=p_day,
    opens_at=p_day::timestamp at time zone 'America/New_York',
    closes_at=(p_day+1)::timestamp at time zone 'America/New_York',revision=revision+1 where id=p_round_id;
  delete from arena_private.entries where round_id=p_round_id;
  insert into arena_private.entries(round_id,slot,caption_id,image_id,caption_text,image_url,image_description,source_snapshot)
    select p_round_id,ids.n,c.id,c.image_id,c.content,i.url,coalesce(i.image_description,'Arena photo'),jsonb_build_object(
      'captionRequestId',c.caption_request_id,'promptChainId',c.llm_prompt_chain_id,'humorFlavorId',c.humor_flavor_id,
      'provenanceStatus','chain_reference_only','capturedAt',clock_timestamp())
    from unnest(p_caption_ids) with ordinality as ids(id,n) join public.captions c on c.id=ids.id
    join public.images i on i.id=c.image_id;
  return arena_private.admin_round_payload(p_round_id);
end $$;

create or replace function arena_private.admin_round_payload(p_round_id uuid) returns jsonb
language sql volatile security invoker set search_path='' as $$
  with cutoff as materialized (select clock_timestamp() as as_of)
  select jsonb_build_object(
    'id',r.id,'day',r.canonical_day,'opensAt',r.opens_at,'closesAt',r.closes_at,
    'status',case when r.status<>'published' or not coalesce(arena_private.available(r.id),false) then 'unavailable'
      when r.opens_at>cutoff.as_of then 'scheduled'
      when r.closes_at<=cutoff.as_of then 'closed' else 'open' end,
    'revision',r.revision,'visibleWhenClosed',r.visible_when_closed,
    'contentIsNA',r.closed_content_na and r.closes_at<=cutoff.as_of,
    'contentNAEditable',r.closes_at<=cutoff.as_of,
    'cardVisibilityEditable',r.closes_at<=cutoff.as_of,
    'cards',coalesce((select jsonb_agg(jsonb_build_object(
      'entryId',e.id,'slot',e.slot,'captionId',e.caption_id,'imageId',e.image_id,
      'imageUrl',e.image_url,'caption',e.caption_text,
      'visible',r.closes_at>cutoff.as_of or (e.is_visible and not r.closed_content_na)) order by e.slot)
      from arena_private.entries e where e.round_id=r.id),'[]'::jsonb),
    'editable',r.status='published' and r.closes_at>cutoff.as_of
      and not exists(select 1 from arena_private.experiment_days d where d.round_id=r.id)
      and not exists(select 1 from arena_private.attempts a where a.round_id=r.id),
    'pairs',coalesce((select jsonb_agg(pair order by pair_slot) from (
      select (e.slot-1)/2 as pair_slot,jsonb_build_object('imageId',(array_agg(e.image_id order by e.slot))[1],
        'imageUrl',(array_agg(e.image_url order by e.slot))[1],
        'captions',jsonb_agg(jsonb_build_object('id',e.caption_id,'content',e.caption_text) order by e.slot)) as pair
      from arena_private.entries e where e.round_id=r.id group by (e.slot-1)/2
    ) pairs),'[]'::jsonb))
  from arena_private.rounds r cross join cutoff where r.id=p_round_id and r.status<>'draft'
$$;

create function public.arena_experiments() returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.list_experiments() $$;
create function public.arena_create_experiment(p_id uuid,p_name text,p_target_weeks integer,p_minimum_voters integer,p_revision jsonb)
returns uuid language sql security invoker set search_path='' as $$
  select arena_private.create_experiment(p_id,p_name,p_target_weeks,p_minimum_voters,p_revision)
$$;
create function public.arena_revise_experiment(p_experiment_id uuid,p_revision_id uuid,p_expected_revision_id uuid,p_revision jsonb)
returns uuid language sql security invoker set search_path='' as $$
  select arena_private.revise_experiment(p_experiment_id,p_revision_id,p_expected_revision_id,p_revision)
$$;
create function public.arena_experiment_detail(p_experiment_id uuid) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.experiment_detail(p_experiment_id) $$;
create function public.arena_experiment_export(p_experiment_id uuid) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.export_experiment(p_experiment_id) $$;
create function public.arena_publish_experiment_week(p_experiment_id uuid,p_revision_id uuid,p_week_id uuid,p_start_day date,p_days jsonb)
returns uuid language sql security invoker set search_path='' as $$
  select arena_private.publish_experiment_week(p_experiment_id,p_revision_id,p_week_id,p_start_day,p_days)
$$;
create function public.arena_prepare_experiment_generation(p_study_id bigint,p_image_ids uuid[],p_idempotency_key uuid)
returns bigint language sql security invoker set search_path='' as $$
  select arena_private.prepare_experiment_generation(p_study_id,p_image_ids,p_idempotency_key)
$$;
create function public.arena_verify_experiment_generation(p_job_id uuid,p_idempotency_key uuid,p_study_id bigint,p_study_image_set_id bigint,
  p_flavor_id bigint,p_flavor_slug text,p_image_ids uuid[],p_definition jsonb)
returns boolean language sql security invoker set search_path='' as $$
  select arena_private.verify_experiment_generation(p_job_id,p_idempotency_key,p_study_id,p_study_image_set_id,
    p_flavor_id,p_flavor_slug,p_image_ids,p_definition)
$$;

revoke all on function arena_private.validate_experiment_settings(jsonb),arena_private.experiment_summary(uuid),
  arena_private.experiment_plan_captions(jsonb),arena_private.validate_experiment_plan(date,jsonb),
  arena_private.experiment_task_matches(jsonb,jsonb),arena_private.experiment_direct_votes(uuid),arena_private.redact_experiment_pairs(jsonb),
  arena_private.require_experiment_generation(uuid,jsonb,uuid,uuid,uuid,bigint,bigint,uuid[])
  from public,anon,authenticated;
revoke all on function arena_private.list_experiments(),arena_private.create_experiment(uuid,text,integer,integer,jsonb),
  arena_private.revise_experiment(uuid,uuid,uuid,jsonb),arena_private.experiment_detail(uuid),arena_private.export_experiment(uuid),
  arena_private.publish_experiment_week(uuid,uuid,uuid,date,jsonb),arena_private.prepare_experiment_generation(bigint,uuid[],uuid),
  arena_private.verify_experiment_generation(uuid,uuid,bigint,bigint,bigint,text,uuid[],jsonb),
  public.arena_experiments(),public.arena_create_experiment(uuid,text,integer,integer,jsonb),
  public.arena_revise_experiment(uuid,uuid,uuid,jsonb),public.arena_experiment_detail(uuid),public.arena_experiment_export(uuid),
  public.arena_publish_experiment_week(uuid,uuid,uuid,date,jsonb),public.arena_prepare_experiment_generation(bigint,uuid[],uuid),
  public.arena_verify_experiment_generation(uuid,uuid,bigint,bigint,bigint,text,uuid[],jsonb)
  from public,anon,authenticated;
grant execute on function arena_private.list_experiments(),arena_private.create_experiment(uuid,text,integer,integer,jsonb),
  arena_private.revise_experiment(uuid,uuid,uuid,jsonb),arena_private.experiment_detail(uuid),arena_private.export_experiment(uuid),
  arena_private.publish_experiment_week(uuid,uuid,uuid,date,jsonb),arena_private.prepare_experiment_generation(bigint,uuid[],uuid),
  arena_private.verify_experiment_generation(uuid,uuid,bigint,bigint,bigint,text,uuid[],jsonb),
  public.arena_experiments(),public.arena_create_experiment(uuid,text,integer,integer,jsonb),
  public.arena_revise_experiment(uuid,uuid,uuid,jsonb),public.arena_experiment_detail(uuid),public.arena_experiment_export(uuid),
  public.arena_publish_experiment_week(uuid,uuid,uuid,date,jsonb),public.arena_prepare_experiment_generation(bigint,uuid[],uuid),
  public.arena_verify_experiment_generation(uuid,uuid,bigint,bigint,bigint,text,uuid[],jsonb)
  to authenticated;
notify pgrst,'reload schema';
commit;
