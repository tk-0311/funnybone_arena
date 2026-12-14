begin;

update public.profiles set is_superadmin=true where id='00000000-0000-4000-8000-000000000001';
insert into public.images(id,url,image_description,is_public,is_common_use)
select ('98000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
  'https://example.test/experiment-'||n||'.jpg','Experiment candidate',true,false
from generate_series(1,112) n;
insert into public.captions(id,image_id,content,is_public,humor_flavor_id)
select ('98100000-0000-4000-8000-'||lpad((n*2+side)::text,12,'0'))::uuid,
  ('98000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,'Experiment caption '||n||' side '||side,true,9020+side
from generate_series(1,112) n cross join generate_series(1,2) side;

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
do $$
declare
  experiment_id constant uuid := '99000000-0000-4000-8000-000000000001';
  revised_id constant uuid := '99000000-0000-4000-8000-000000000002';
  settings constant jsonb := '{"note":"","a":{"kind":"saved","sourceId":"flavor:9021"},"b":{"kind":"saved","sourceId":"flavor:9022"}}';
  start_day date := (now() at time zone 'America/New_York')::date + 300;
  candidates jsonb;
  plan jsonb;
begin
  perform public.arena_create_experiment(experiment_id,'Full experiment image queue',4,100,settings);
  for week in 1..4 loop
    candidates := public.arena_experiment_week_candidates(experiment_id,experiment_id,start_day);
    if jsonb_array_length(candidates)<>28
      or candidates->0->>'imageId' <> '98000000-0000-4000-8000-'||lpad(((week-1)*28+1)::text,12,'0')
      or (candidates->0->'a'->0->>'id')=(candidates->0->'b'->0->>'id') then
      raise exception 'Wrong distinct candidates in week %',week;
    end if;
    select jsonb_agg(jsonb_build_object('day',start_day+d.day,'pairs',(
      select jsonb_agg(jsonb_build_object('imageId',c.value->>'imageId','imageUrl',c.value->>'imageUrl',
        'captions',jsonb_build_array(c.value->'a'->0,c.value->'b'->0)) order by c.ordinality)
      from jsonb_array_elements(candidates) with ordinality c(value,ordinality)
      where c.ordinality between 4*d.day+1 and 4*d.day+4
    )) order by d.day) into plan from generate_series(0,6) d(day);
    perform public.arena_publish_experiment_week(experiment_id,experiment_id,
      ('99000000-0000-4000-8000-'||lpad((10+week)::text,12,'0'))::uuid,start_day,plan);
    start_day := start_day+7;
  end loop;
  if public.arena_experiment_week_candidates(experiment_id,experiment_id,start_day)<>'[]'::jsonb then
    raise exception 'Candidates were reused under a fresh-image revision';
  end if;

  perform public.arena_revise_experiment(experiment_id,revised_id,experiment_id,
    settings||'{"note":"Allow repeats in later weeks","allowImageReuse":true}');
  if jsonb_array_length(public.arena_experiment_week_candidates(experiment_id,revised_id,start_day))<>28 then
    raise exception 'A revised test could not use the shared library';
  end if;
  begin
    perform public.arena_experiment_week_candidates(experiment_id,experiment_id,start_day);
    raise exception 'Inactive revision could plan a new week';
  exception when serialization_failure then null;
  end;
  begin
    perform public.arena_experiment_week_candidates(experiment_id,revised_id,start_day-6);
    raise exception 'An occupied date was accepted for a new generation plan';
  exception when unique_violation then null;
  end;
  raise notice 'Arena experiment candidate preflight and four fresh weeks passed';
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$ begin
  begin
    perform public.arena_experiment_week_candidates('99000000-0000-4000-8000-000000000001','99000000-0000-4000-8000-000000000002',current_date+328);
    raise exception 'Non-admin could read experiment caption candidates';
  exception when insufficient_privilege then null;
  end;
end $$;

reset role;
rollback;
