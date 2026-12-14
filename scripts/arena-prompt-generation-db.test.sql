-- Nonchalant caption receipt and experiment publication checks.
begin;
do $$ begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use an isolated arena test database'; end if;
end $$;

update public.profiles set is_superadmin=true where id='00000000-0000-4000-8000-000000000001';

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$ begin
  begin
    perform public.arena_save_prompt_captions(gen_random_uuid(),gen_random_uuid(),1,gen_random_uuid(),'[]');
    raise exception 'Non-admin received access to prompt caption save';
  exception when insufficient_privilege then null; end;
  if has_function_privilege('anon','public.arena_save_prompt_captions(uuid,uuid,integer,uuid,jsonb)','EXECUTE')
    or has_table_privilege(current_user,'arena_private.experiment_prompt_captions','SELECT')
    or has_table_privilege(current_user,'arena_private.experiment_prompt_captions','INSERT') then
    raise exception 'Prompt caption receipt or API grants are too broad';
  end if;
end $$;

reset role;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
do $$
declare
  owner uuid:='00000000-0000-4000-8000-000000000001';
  experiment uuid:=gen_random_uuid(); both_prompt_experiment uuid:=gen_random_uuid();
  week uuid:=gen_random_uuid(); chain_id uuid:=gen_random_uuid(); job_id uuid:=gen_random_uuid();
  step_id uuid:=gen_random_uuid(); alternative_step_id uuid:=gen_random_uuid();
  start_day date:=(clock_timestamp() at time zone 'America/New_York')::date+300;
  source jsonb; settings jsonb; payload jsonb; returned jsonb; lineup jsonb; conflicting_caption_id uuid;
  second_week uuid:=gen_random_uuid(); second_lineup jsonb; second_payload jsonb;
begin
  source:=jsonb_build_object('kind','prompt','chainId',chain_id,'chainRevision',1,'stepId',step_id,'label','Test punchline');
  settings:=jsonb_build_object('note','One Nonchalant pool','a','{"kind":"saved","sourceId":"all"}'::jsonb,'b',source);
  begin
    perform public.arena_create_experiment(experiment,'Invalid revision',1,1,
      jsonb_set(settings,'{b,chainRevision}','2147483648'));
    raise exception 'An out-of-range prompt revision was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_EXPERIMENT_INVALID_SOURCE' then raise; end if;
  end;
  if public.arena_create_experiment(experiment,'Prompt comparison',1,1,settings)<>experiment then
    raise exception 'Prompt source settings were rejected';
  end if;
  if public.arena_create_experiment(both_prompt_experiment,'Both pools generated',1,1,
    jsonb_set(settings,'{a}',jsonb_set(source,'{stepId}',to_jsonb(alternative_step_id))))<>both_prompt_experiment then
    raise exception 'Two prompt sources were rejected';
  end if;
  returned:=public.arena_experiment_week_candidates(both_prompt_experiment,both_prompt_experiment,start_day);
  if jsonb_array_length(returned)<>28 or exists (
    select 1 from jsonb_array_elements(returned) as pair(value)
    where pair.value->'a' is distinct from '[]'::jsonb or pair.value->'b' is distinct from '[]'::jsonb
  ) then raise exception 'Generated pools were constrained to saved captions'; end if;

  select jsonb_agg(jsonb_build_object('id',
    ('30000000-0000-4000-8000-'||lpad((i.n*10+c.n)::text,12,'0'))::uuid,
    'imageId',('10000000-0000-4000-8000-'||lpad(i.n::text,12,'0'))::uuid,
    'content','Generated caption '||i.n||'.'||c.n) order by i.n desc,c.n)
  into payload from generate_series(1,28) i(n) cross join generate_series(1,4) c(n);

  begin
    perform public.arena_save_prompt_captions(job_id,chain_id,1,step_id,
      jsonb_set(payload,'{1,content}',payload#>'{0,content}'));
    raise exception 'Repeated text for one image was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_PROMPT_INVALID_CAPTIONS' then raise; end if;
  end;
  begin
    perform public.arena_save_prompt_captions(job_id,chain_id,1,step_id,
      jsonb_build_array(jsonb_set(payload->0,'{imageId}',to_jsonb(gen_random_uuid()))));
    raise exception 'Invalid image was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_PROMPT_IMAGE_UNAVAILABLE' then raise; end if;
  end;
  if exists(select 1 from arena_private.experiment_prompt_captions) then
    raise exception 'Invalid batch saved a partial receipt';
  end if;

  execute 'set local role authenticated';
  returned:=public.arena_save_prompt_captions(job_id,chain_id,1,step_id,payload);
  if returned is distinct from payload
    or public.arena_save_prompt_captions(job_id,chain_id,1,step_id,payload) is distinct from returned then
    raise exception 'Caption batch identity, order, or retry changed';
  end if;
  execute 'reset role';
  if (select count(*) from arena_private.experiment_prompt_captions where owner_id=owner)<>112
    or exists (select 1 from public.captions c join arena_private.experiment_prompt_captions r on r.caption_id=c.id
      where c.is_public is distinct from false or c.profile_id is distinct from owner
        or c.created_by_user_id is distinct from owner or c.metadata->'arena_prompt' is distinct from r.provenance) then
    raise exception 'Prompt candidates were not saved privately with exact provenance';
  end if;
  begin
    perform public.arena_save_prompt_captions(job_id,chain_id,1,alternative_step_id,payload);
    raise exception 'Conflicting receipt was overwritten';
  exception when unique_violation then
    if SQLERRM<>'ARENA_PROMPT_CAPTION_CONFLICT' then raise; end if;
  end;

  select jsonb_agg(jsonb_build_object('day',start_day+days.n,'pairs',(
    select jsonb_agg(jsonb_build_object('imageId',i.id,'imageUrl',i.url,'captions',jsonb_build_array(
      jsonb_build_object('id',a.id,'content',a.content),jsonb_build_object('id',b.id,'content',b.content,'jobId',job_id)
    )) order by slots.n)
    from generate_series(1,4) slots(n)
    join public.images i on i.id=('10000000-0000-4000-8000-'||lpad((days.n*4+slots.n)::text,12,'0'))::uuid
    join public.captions a on a.id=('20000000-0000-4000-8000-'||lpad(((days.n*4+slots.n)*2-1)::text,12,'0'))::uuid
    join public.captions b on b.id=('30000000-0000-4000-8000-'||lpad(((days.n*4+slots.n)*10+1)::text,12,'0'))::uuid
  )) order by days.n) into lineup from generate_series(0,6) days(n);

  conflicting_caption_id:=(lineup#>>'{6,pairs,3,captions,1,id}')::uuid;
  begin
    perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,
      jsonb_set(lineup,'{6,pairs,3,captions,1,jobId}',to_jsonb(gen_random_uuid())));
    raise exception 'A valid caption with the wrong job was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_PROMPT_PROOF_INVALID' then raise; end if;
  end;
  begin
    update public.captions set content='Edited after saving' where id=conflicting_caption_id;
    perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,
      jsonb_set(lineup,'{6,pairs,3,captions,1,content}','"Edited after saving"'));
    raise exception 'A changed caption with the old receipt was accepted';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_PROMPT_PROOF_INVALID' then raise; end if;
  end;
  begin
    delete from arena_private.experiment_prompt_captions where caption_id=conflicting_caption_id;
    perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,lineup);
    raise exception 'Public caption metadata alone passed the receipt check';
  exception when invalid_parameter_value then
    if SQLERRM<>'ARENA_PROMPT_PROOF_INVALID' then raise; end if;
  end;
  begin
    perform public.arena_publish_round(start_day+6,array[
      '20000000-0000-4000-8000-000000000049'::uuid,'20000000-0000-4000-8000-000000000050'::uuid,
      '20000000-0000-4000-8000-000000000051'::uuid,'20000000-0000-4000-8000-000000000052'::uuid,
      '20000000-0000-4000-8000-000000000053'::uuid,'20000000-0000-4000-8000-000000000054'::uuid,
      '20000000-0000-4000-8000-000000000055'::uuid,'20000000-0000-4000-8000-000000000056'::uuid]);
    begin
      perform public.arena_publish_experiment_week(experiment,experiment,week,start_day,lineup);
      raise exception 'A conflicting final day was accepted';
    exception when unique_violation then
      if SQLERRM<>'ARENA_DAY_EXISTS' then raise; end if;
    end;
    if exists(select 1 from public.captions c join arena_private.experiment_prompt_captions r on r.caption_id=c.id where c.is_public)
      or exists(select 1 from arena_private.rounds where canonical_day between start_day and start_day+5) then
      raise exception 'A failed week partially promoted its captions or rounds';
    end if;
    raise exception 'Restore collision fixture' using errcode='ZX001';
  exception when sqlstate 'ZX001' then null; end;

  execute 'set local role authenticated';
  if public.arena_publish_experiment_week(experiment,experiment,week,start_day,lineup)<>week
    or public.arena_publish_experiment_week(experiment,experiment,week,start_day,lineup)<>week then
    raise exception 'Publication did not return its stable week ID';
  end if;
  execute 'reset role';
  if (select count(*) from arena_private.experiment_days where week_id=week)<>7
    or (select count(*) from public.captions c join arena_private.experiment_prompt_captions r on r.caption_id=c.id where c.is_public)<>28
    or exists(select 1 from arena_private.experiment_plan_captions(lineup) p
      join public.captions c on c.id=p.caption_id where c.is_public is not true) then
    raise exception 'Publication promoted an unselected caption or missed a selected caption';
  end if;

  -- Both arms can share one Nonchalant job when their output steps differ.
  select jsonb_agg(c.value||jsonb_build_object('id',gen_random_uuid(),'content','Alternate '||(c.value->>'content')) order by c.ordinality)
    into second_payload from jsonb_array_elements(payload) with ordinality c(value,ordinality);
  perform public.arena_save_prompt_captions(job_id,chain_id,1,alternative_step_id,second_payload);
  select jsonb_agg(jsonb_build_object('day',start_day+(d.ordinality::integer-1)+7,'pairs',(
    select jsonb_agg(jsonb_set(p.value,'{captions,0}',(
      select jsonb_build_object('id',c.value->>'id','content',c.value->>'content','jobId',job_id)
      from jsonb_array_elements(second_payload) with ordinality c(value,ordinality)
      where c.value->>'imageId'=p.value->>'imageId' order by c.ordinality limit 1
    )) order by p.ordinality) from jsonb_array_elements(d.value->'pairs') with ordinality p(value,ordinality)
  )) order by d.ordinality) into second_lineup from jsonb_array_elements(lineup) with ordinality d(value,ordinality);
  if public.arena_publish_experiment_week(both_prompt_experiment,both_prompt_experiment,second_week,start_day+7,second_lineup)<>second_week then
    raise exception 'Prompt vs prompt publication did not return its stable week ID';
  end if;
  if (select count(*) from arena_private.experiment_days where week_id=second_week)<>7
    or (select count(*) from public.captions c join arena_private.experiment_prompt_captions r on r.caption_id=c.id where c.is_public)<>56 then
    raise exception 'Two different steps from one prompt job could not run against each other';
  end if;
end $$;

select 'Arena prompt generation checks passed; all fixtures rolled back.' as result;
rollback;
