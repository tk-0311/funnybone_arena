-- Regression fixtures use the disposable database runner and roll back.
begin;
do $$ begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use an isolated arena test database'; end if;
end $$;

update public.profiles set is_superadmin=true where id='00000000-0000-4000-8000-000000000001';

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$ begin
  begin
    perform public.arena_experiments();
    raise exception 'Regular user could read experiments';
  exception when insufficient_privilege then null; end;
  if has_table_privilege(current_user,'arena_private.experiments','SELECT')
    or has_function_privilege('anon','public.arena_experiment_export(uuid)','EXECUTE') then
    raise exception 'Experiment storage or API grants are too broad';
  end if;
end $$;
reset role;

create function pg_temp.arena_test_week(p_start date,p_job_id uuid default null) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_agg(jsonb_build_object('day',p_start+days.i,'pairs',(
    select jsonb_agg(jsonb_build_object('imageId',image.id,'imageUrl',image.url,'captions',(
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id',caption.id,'content',caption.content,
        'jobId',case when number.j=2 then p_job_id end)) order by number.j)
      from generate_series(1,2) number(j) join public.captions caption on caption.id=
        ('20000000-0000-4000-8000-'||lpad(((days.i*4+pairs.i-1)*2+number.j)::text,12,'0'))::uuid
    )) order by pairs.i)
    from generate_series(1,4) pairs(i) join public.images image on image.id=
      ('10000000-0000-4000-8000-'||lpad((days.i*4+pairs.i)::text,12,'0'))::uuid
  )) order by days.i) from generate_series(0,6) days(i)
$$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
do $$
declare
  fixture_start date:=(clock_timestamp() at time zone 'America/New_York')::date+100;
  experiment uuid:='51000000-0000-4000-8000-000000000001';
  revision uuid:='51000000-0000-4000-8000-000000000002';
  week uuid:='52000000-0000-4000-8000-000000000001';
  settings jsonb:='{"note":"Baseline setup","a":{"kind":"saved","sourceId":"all"},"b":{"kind":"saved","sourceId":"all"}}';
  revision_settings jsonb:='{"note":"Allow a controlled repeated image set","allowImageReuse":true,"a":{"kind":"saved","sourceId":"all"},"b":{"kind":"saved","sourceId":"all"}}';
  plan jsonb; payload jsonb; exported jsonb; day_lineup jsonb; chosen_round uuid; chosen_attempt uuid; slot_one uuid; slot_two uuid;
  first_rater_hash text;
  rater uuid:='00000000-0000-4000-8000-000000000002';
begin
  if public.arena_create_experiment(experiment,'Caption test',3,50,settings)<>experiment
    or public.arena_create_experiment(experiment,'Caption test',3,50,settings)<>experiment then
    raise exception 'Create did not return its stable experiment ID';
  end if;
  if public.arena_experiments()#>>'{0,activeRevisionId}'<>experiment::text then
    raise exception 'First revision is missing from the experiment list';
  end if;

  plan:=pg_temp.arena_test_week(fixture_start);
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,week,fixture_start,
      jsonb_set(plan,'{6,pairs,3,captions,1,content}','"Changed caption"'));
    raise exception 'Changed snapshot was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_EXPERIMENT_CONTENT_CHANGED' then raise; end if;
  end;
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,week,fixture_start,
      jsonb_set(plan,'{6,pairs,3}',plan#>'{0,pairs,0}'));
    raise exception 'A duplicate image was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_EXPERIMENT_INVALID_WEEK' then raise; end if;
  end;

  perform public.arena_publish_round(fixture_start+6,array(
    select caption_id from arena_private.experiment_plan_captions(plan)
    where day=fixture_start+6 order by pair_position,arm
  ));
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,week,fixture_start,plan);
    raise exception 'Daily collision was accepted';
  exception when unique_violation then null; end;
  if exists(select 1 from arena_private.rounds where canonical_day between fixture_start and fixture_start+5)
    or exists(select 1 from arena_private.experiment_weeks where id=week) then
    raise exception 'Partial week survived a day collision';
  end if;

  fixture_start:=fixture_start+7;
  plan:=pg_temp.arena_test_week(fixture_start);
  if public.arena_publish_experiment_week(experiment,experiment,week,fixture_start,plan)<>week
    or public.arena_publish_experiment_week(experiment,experiment,week,fixture_start,plan)<>week then
    raise exception 'Week publish was not idempotent';
  end if;
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,gen_random_uuid(),fixture_start+7,
      pg_temp.arena_test_week(fixture_start+7));
    raise exception 'Revision reused an image while reuse was disabled';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_EXPERIMENT_IMAGE_REUSED' then raise; end if;
  end;

  if public.arena_revise_experiment(experiment,revision,experiment,revision_settings)<>revision
    or public.arena_revise_experiment(experiment,revision,experiment,revision_settings)<>revision then
    raise exception 'Revision was not idempotent';
  end if;
  begin
    perform public.arena_revise_experiment(experiment,gen_random_uuid(),experiment,revision_settings);
    raise exception 'A stale revision edit was accepted';
  exception when serialization_failure then null; end;
  if public.arena_publish_experiment_week(experiment,experiment,week,fixture_start,plan)<>week then
    raise exception 'An earlier committed week cannot be recovered after revising';
  end if;
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,gen_random_uuid(),fixture_start+7,
      pg_temp.arena_test_week(fixture_start+7));
    raise exception 'An outdated revision scheduled another week';
  exception when serialization_failure then null; end;

  -- Use actual stored entry IDs and both display orders. The two head-to-head
  -- picks belong to one repeated rater; a dependent pick must not move the rate.
  for offset_day in 0..1 loop
    select round_id into chosen_round from arena_private.experiment_days where week_id=week and day=fixture_start+offset_day;
    insert into arena_private.attempts(round_id,profile_id,flips)
    values(chosen_round,rater,array[true,false,false,false,false,false,false]) returning id into chosen_attempt;
    select id into slot_one from arena_private.entries where round_id=chosen_round and slot=1;
    select id into slot_two from arena_private.entries where round_id=chosen_round and slot=2;
    if offset_day=0 then
      insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type,neither_funny)
      values(chosen_attempt,1,slot_two,slot_one,slot_two,'same_image',true),
        (chosen_attempt,5,slot_one,slot_two,slot_one,'different_images',false);
    else
      insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type)
      values(chosen_attempt,1,slot_one,slot_two,slot_one,'same_image');
    end if;
  end loop;

  payload:=public.arena_experiment_detail(experiment);
  if (payload#>>'{weeks,0,a}')::integer<>1 or (payload#>>'{weeks,0,b}')::integer<>1
    or (payload#>>'{weeks,0,uniqueVoters}')::integer<>1
    or (payload#>>'{weeks,0,days,0,neitherFunny}')::integer<>1
    or (payload#>>'{weeks,0,days,1,rated}')::integer<>0
    or (payload#>>'{revisionResults,1,a}')::integer<>0
    or payload#>'{revisions,0,settings}' is distinct from settings then
    raise exception 'Unexpected counted votes or revision snapshot: %',payload;
  end if;
  exported:=public.arena_experiment_export(experiment);
  first_rater_hash:=exported#>>'{votes,0,participantId}';
  if jsonb_array_length(exported->'votes')<>2 or first_rater_hash is null
    or first_rater_hash=rater::text or first_rater_hash<>exported#>>'{votes,1,participantId}'
    or exported#>>'{votes,0,chosenVariant}'<>'b'
    or exported#>>'{votes,0,chosenCaptionId}'<>exported#>>'{votes,0,displayedCaptionIds,0}'
    or exported#>>'{votes,1,chosenVariant}'<>'a' then
    raise exception 'Unexpected exact comparison export: %',exported;
  end if;

  -- The public availability rule, rather than an administrator's closed
  -- display preference, gates historical content and experiment export.
  begin
    update public.captions set is_public=false where id=(plan#>>'{0,pairs,0,captions,0,id}')::uuid;
    exported:=public.arena_experiment_export(experiment);
    if exported#>>'{experiment,weeks,0,days,0,available}' is distinct from 'false'
      or exported#>>'{experiment,weeks,0,days,1,available}' is distinct from 'true'
      or exported#>'{experiment,weeks,0,days,0,pairs,0,imageUrl}' is distinct from 'null'::jsonb
      or exported#>'{experiment,weeks,0,days,0,pairs,0,captions,1,content}' is distinct from 'null'::jsonb
      or exported#>>'{experiment,weeks,0,days,0,pairs,0,captions,0,id}' is distinct from plan#>>'{0,pairs,0,captions,0,id}'
      or exported#>>'{experiment,weeks,0,days,0,b}' is distinct from '0'
      or exported#>>'{experiment,revisionResults,0,b}' is distinct from '0'
      or jsonb_array_length(exported->'votes')<>1 or exported#>>'{votes,0,chosenVariant}'<>'a' then
      raise exception 'Withdrawn content or its votes remain visible in the experiment export';
    end if;
    raise exception 'Restore privacy fixture' using errcode='ZX001';
  exception when sqlstate 'ZX001' then null; end;
  begin
    delete from public.captions where id=(plan#>>'{1,pairs,0,captions,0,id}')::uuid;
    payload:=public.arena_experiment_detail(experiment);
    if payload#>>'{weeks,0,days,1,available}' is distinct from 'false'
      or payload#>'{weeks,0,days,1,pairs,0,captions,0,content}' is distinct from 'null'::jsonb
      or payload#>>'{weeks,0,days,1,a}' is distinct from '0' then
      raise exception 'A deleted caption is still returned in the experiment detail';
    end if;
    raise exception 'Restore deleted caption fixture' using errcode='ZX001';
  exception when sqlstate 'ZX001' then null; end;

  -- An unplayed experiment day still cannot silently change the lineup.
  select round_id into chosen_round from arena_private.experiment_days where week_id=week and day=fixture_start+2;
  day_lineup:=arena_private.admin_round_payload(chosen_round);
  if day_lineup->>'editable'<>'false' then raise exception 'Experiment appears editable'; end if;
  begin
    perform public.arena_update_round(chosen_round,fixture_start+2,array(
      select caption_id from arena_private.experiment_plan_captions(plan)
      where day=fixture_start+2 order by pair_position,arm
    ),1,day_lineup->'pairs');
    raise exception 'Legacy editor changed a pinned lineup';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_ROUND_LOCKED' then raise; end if;
  end;
  perform public.arena_set_round_visibility(chosen_round,false,1);
  if (arena_private.admin_round_payload(chosen_round)->>'visibleWhenClosed')::boolean is not false then
    raise exception 'Experiment visibility could not be changed';
  end if;
end $$;

create function pg_temp.arena_test_definition() returns jsonb language sql immutable as $$
  select '{"steps":[{"id":1,"order_by":1,"humor_flavor_step_type_id":1,"llm_input_type_id":1,"llm_output_type_id":1,
    "llm_model_id":1,"llm_system_prompt":"Try deadpan humor","llm_user_prompt":null,"llm_temperature":0.5,
    "is_hidden":false,"model":{"id":1,"provider_model_id":"fixture-model","llm_provider_id":1,"is_temperature_supported":true},
    "provider":{"id":1,"name":"Fixture provider"}}]}'::jsonb
$$;
create function pg_temp.arena_test_generated_settings() returns jsonb language sql immutable as $$
  select jsonb_build_object('note','Generated caption trial','a',jsonb_build_object('kind','saved','sourceId','all'),
    'b',jsonb_build_object('kind','generate','flavorId',2,'flavorSlug','test-flavor','studyId',1,
      'definition',pg_temp.arena_test_definition(),'fingerprint',repeat('a',64)))
$$;

-- Absence of the optional production worker schema must fail closed.
update public.captions c set humor_flavor_id=2,caption_request_id=3,llm_prompt_chain_id=4,is_public=false
where right(c.id::text,1) in ('0','2','4','6','8');
do $$
declare
  start_day date:=(clock_timestamp() at time zone 'America/New_York')::date+200;
  experiment uuid:='51000000-0000-4000-8000-000000000003';
  week uuid:='52000000-0000-4000-8000-000000000003';
  job uuid:='53000000-0000-4000-8000-000000000003';
begin
  perform public.arena_create_experiment(experiment,'Generated side',1,10,pg_temp.arena_test_generated_settings());
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,pg_temp.arena_test_week(start_day,job));
    raise exception 'Generated caption was accepted with no authoritative worker tables';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_GENERATION_PROOF_UNAVAILABLE' then raise; end if;
  end;
  if exists(select 1 from public.captions where humor_flavor_id=2 and is_public)
    or exists(select 1 from arena_private.experiment_weeks where id=week) then
    raise exception 'Generated caption was promoted without proof';
  end if;
end $$;

-- Only these columns are used from the optional legacy worker. Text key
-- matches legacy installations where TypeScript's string maps to text.
create table public.studies (id bigint primary key,is_private boolean,created_by_user_id uuid);
create table public.study_image_sets (
  id bigint generated by default as identity primary key,slug text unique,description text,created_by_user_id uuid,modified_by_user_id uuid
);
create table public.study_image_set_image_mappings (
  study_image_set_id bigint not null references public.study_image_sets(id) on delete cascade,
  image_id uuid not null references public.images(id) on delete cascade,created_by_user_id uuid,modified_by_user_id uuid
);
create table public.caption_generation_jobs (id uuid primary key,user_id uuid,idempotency_key text,request jsonb);
create table public.caption_generation_tasks (
  job_id uuid references public.caption_generation_jobs(id) on delete cascade,image_id uuid,
  humor_flavor_id bigint,caption_ids uuid[],status text,steps jsonb,caption_request_id bigint,llm_prompt_chain_id bigint
);
insert into public.studies values(1,false,'00000000-0000-4000-8000-000000000001');

do $$
declare
  start_day date:=(clock_timestamp() at time zone 'America/New_York')::date+200;
  experiment uuid:='51000000-0000-4000-8000-000000000003';
  week uuid:='52000000-0000-4000-8000-000000000003';
  job uuid:='53000000-0000-4000-8000-000000000003';
  job_key uuid:='54000000-0000-4000-8000-000000000003';
  caller uuid:=auth.uid();
  plan jsonb:=pg_temp.arena_test_week(start_day,job);
  definition jsonb:=pg_temp.arena_test_definition();
  set_id bigint; image_ids uuid[]; bad_plan jsonb;
begin
  select array_agg(distinct image_id order by image_id) into image_ids from arena_private.experiment_plan_captions(plan);
  set_id:=public.arena_prepare_experiment_generation(1,image_ids,job_key);
  if set_id is null or public.arena_prepare_experiment_generation(1,image_ids,job_key)<>set_id
    or (select count(*) from public.study_image_set_image_mappings where study_image_set_id=set_id)<>28 then
    raise exception 'The identical image-set request created a second set or did not persist all images';
  end if;
  begin
    perform public.arena_prepare_experiment_generation(1,image_ids[1:27],job_key);
    raise exception 'A set with fewer than 28 images was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_EXPERIMENT_INVALID_GENERATION' then raise; end if;
  end;

  insert into public.caption_generation_jobs values(job,caller,job_key::text,
    jsonb_build_object('studyId',1,'studyImageSetId',set_id,'humorFlavorSlug','test-flavor'));
  insert into public.caption_generation_tasks
    select job,p.image_id,2,array[p.caption_id],'completed',jsonb_build_array(jsonb_build_object(
      'step',(definition->'steps'->0)-array['model','provider'],
      'model',definition->'steps'->0->'model','provider',definition->'steps'->0->'provider')),3,4
    from arena_private.experiment_plan_captions(plan) p where arm='b';
  if not public.arena_verify_experiment_generation(job,job_key,1,set_id,2,'test-flavor',image_ids,definition)
    or public.arena_verify_experiment_generation(job,job_key,1,set_id,2,'test-flavor',image_ids,
      jsonb_set(definition,'{steps,0,llm_system_prompt}','"An unrelated prompt"'))
    or public.arena_verify_experiment_generation(job,gen_random_uuid(),1,set_id,2,'test-flavor',image_ids,definition) then
    raise exception 'Verification failed to distinguish the actual pinned request and task output';
  end if;

  bad_plan:=jsonb_set(plan,'{6,pairs,3,captions,1,jobId}',to_jsonb(gen_random_uuid()));
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,bad_plan);
    raise exception 'Generated caption accepted an unrelated job ID';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_GENERATION_PROOF_INVALID' then raise; end if;
  end;
  if exists(select 1 from public.captions where humor_flavor_id=2 and is_public)
    or exists(select 1 from arena_private.experiment_weeks where id=week) then
    raise exception 'Unverified generation promoted captions or scheduled a week';
  end if;

  -- A late collision rolls back even the visibility promotions made earlier in
  -- the same transaction. A draft date is enough to exercise the unique-day constraint.
  insert into arena_private.rounds(canonical_day,opens_at,closes_at,created_by)
  values(start_day+6,(start_day+6)::timestamp at time zone 'America/New_York',
    (start_day+7)::timestamp at time zone 'America/New_York',caller);
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,plan);
    raise exception 'Late daily collision did not stop generated publication';
  exception when unique_violation then null; end;
  if exists(select 1 from public.captions where humor_flavor_id=2 and is_public)
    or exists(select 1 from arena_private.rounds where canonical_day between start_day and start_day+5) then
    raise exception 'Failed publication leaked generated visibility or partial rounds';
  end if;

  start_day:=start_day+7;
  plan:=pg_temp.arena_test_week(start_day,job);
  perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,plan);
  if (select count(*) from public.captions where humor_flavor_id=2 and is_public)<>28
    or (select count(*) from arena_private.experiment_days where week_id=week)<>7 then
    raise exception 'Verified generation was not promoted and published atomically';
  end if;
  raise notice 'Arena experiment versioning, weekly atomic publication, direct vote attribution, export and generation proof passed';
end $$;
rollback;
