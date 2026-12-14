-- Isolated compatibility database only. All fixtures roll back.
begin;
set local statement_timeout='30s';

do $test$
declare
  owner_id uuid:=gen_random_uuid();
  another_admin uuid:=gen_random_uuid();
  player_id uuid:=gen_random_uuid();
  replay_key uuid:=gen_random_uuid();
  accepted_job uuid:=gen_random_uuid();
begin
  if current_database()<>'arena_isolated_test' then
    raise exception 'Use the isolated arena_isolated_test database';
  end if;
  create table public.caption_generation_jobs (
    id uuid primary key,
    user_id uuid not null,
    idempotency_key text,
    request jsonb not null
  );
  insert into auth.users(id,is_anonymous) values(owner_id,false),(another_admin,false),(player_id,false);
  insert into public.profiles(id,is_superadmin) values(owner_id,true),(another_admin,true),(player_id,false);
  insert into arena_private.experiment_generation_batches(owner_id,idempotency_key,study_id,study_image_set_id,image_ids)
    values(owner_id,replay_key,10,11,array[gen_random_uuid()]);
  insert into public.caption_generation_jobs values
    (gen_random_uuid(),another_admin,replay_key::text,'{"studyId":10,"studyImageSetId":11}'),
    (gen_random_uuid(),owner_id,replay_key::text,'{"studyId":10,"studyImageSetId":12}');

  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  set local role authenticated;
  if public.arena_find_experiment_generation(10,11,replay_key) is not null then
    raise exception 'A different owner or study set supplied the generation job';
  end if;
  reset role;

  insert into public.caption_generation_jobs values
    (accepted_job,owner_id,replay_key::text,'{"studyId":10,"studyImageSetId":11}');
  set local role authenticated;
  if public.arena_find_experiment_generation(10,11,replay_key) is distinct from accepted_job then
    raise exception 'The already-accepted job could not be resumed';
  end if;
  begin
    perform public.arena_find_experiment_generation(10,12,replay_key);
    raise exception 'The batch key was accepted for the wrong study image set';
  exception when invalid_parameter_value then
    if sqlerrm<>'ARENA_EXPERIMENT_INVALID_GENERATION' then raise; end if;
  end;
  reset role;

  perform set_config('request.jwt.claim.sub',another_admin::text,true);
  set local role authenticated;
  begin
    perform public.arena_find_experiment_generation(10,11,replay_key);
    raise exception 'A different admin resumed the owner’s job';
  exception when invalid_parameter_value then
    if sqlerrm<>'ARENA_EXPERIMENT_INVALID_GENERATION' then raise; end if;
  end;
  reset role;

  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_find_experiment_generation(10,11,replay_key);
    raise exception 'A player queried the experiment job lookup';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  reset role;

  if has_function_privilege('anon','public.arena_find_experiment_generation(bigint,bigint,uuid)','execute')
    or has_function_privilege('anon','arena_private.find_experiment_generation(bigint,bigint,uuid)','execute') then
    raise exception 'Anonymous users can execute the generation recovery RPC';
  end if;
  raise notice 'Arena generation recovery database assertions passed';
end $test$;
rollback;
