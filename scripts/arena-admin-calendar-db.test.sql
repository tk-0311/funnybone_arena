-- Isolated compatibility DB only. No fixture state survives this transaction.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
set local timezone='Pacific/Auckland';
do $test$
declare
  v_today date := (statement_timestamp() at time zone 'America/New_York')::date;
  v_week_end date := v_today + (7 - extract(isodow from v_today)::integer);
  v_week_start date := v_week_end-6;
  admin_id uuid := gen_random_uuid();
  player_id uuid := gen_random_uuid();
  anonymous_id uuid := gen_random_uuid();
  missing_id uuid := gen_random_uuid();
  experiment_id uuid := gen_random_uuid();
  revision_id uuid := gen_random_uuid();
  week_id uuid := gen_random_uuid();
  payload jsonb;
  expected_days jsonb;
  n integer;
begin
  if current_database()<>'arena_isolated_test' then
    raise exception 'Use the isolated arena_isolated_test database';
  end if;
  if exists(select 1 from arena_private.rounds) then
    raise exception 'Calendar fixtures require an empty isolated Arena history';
  end if;
  if has_function_privilege('anon','public.arena_admin_calendar()','execute')
    or has_function_privilege('anon','arena_private.admin_calendar()','execute')
    or not has_function_privilege('authenticated','public.arena_admin_calendar()','execute')
    or not has_function_privilege('authenticated','arena_private.admin_calendar()','execute')
    or (select prosecdef from pg_proc where oid='public.arena_admin_calendar()'::regprocedure)
    or not (select prosecdef from pg_proc where oid='arena_private.admin_calendar()'::regprocedure)
    or has_table_privilege('authenticated','arena_private.rounds','select') then
    raise exception 'Calendar privilege boundary failed';
  end if;
  insert into auth.users(id,is_anonymous)
    values(admin_id,false),(player_id,false),(anonymous_id,true),(missing_id,false);
  insert into public.profiles(id) values(admin_id),(player_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id in(admin_id,anonymous_id);
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  payload:=public.arena_admin_calendar();
  if payload<>jsonb_build_object(
    'today',v_today,'days','[]'::jsonb,'scheduledExperimentDays','[]'::jsonb
  ) then
    raise exception 'Empty calendar invented deployments: %',payload;
  end if;
  reset role;

  -- Include history older than both the initial window and the previous year,
  -- a hidden unavailable deployment, and the Sunday still inside this week.
  insert into arena_private.rounds(canonical_day,opens_at,closes_at,status,created_by,visible_when_closed)
    select q.day,q.day::timestamp at time zone 'America/New_York',
      (q.day+1)::timestamp at time zone 'America/New_York',q.status,admin_id,q.visible
    from (values
      (v_week_start-800,'published',true),
      (v_week_start-400,'unavailable',false),
      (v_week_start-31,'published',false),
      (v_week_start-30,'draft',true),
      (v_week_start,'published',true),
      (v_week_end,'published',true),
      (v_week_end+1,'published',true),
      (v_week_end+2,'published',true),
      (v_week_end+3,'draft',true),
      (v_week_end+4,'unavailable',true),
      (v_week_end+8,'published',true)
    ) q(day,status,visible);
  insert into arena_private.experiments(id,name,target_weeks,minimum_voters)
    values(experiment_id,'Scheduled test experiment',1,1);
  insert into arena_private.experiment_revisions(id,experiment_id,number,settings)
    values(revision_id,experiment_id,1,'{}'::jsonb);
  insert into arena_private.experiment_weeks(id,experiment_id,revision_id,start_day,days)
    values(week_id,experiment_id,revision_id,v_week_end+2,'[]'::jsonb);
  insert into arena_private.experiment_days(round_id,week_id,day)
    select id,week_id,canonical_day from arena_private.rounds
    where canonical_day in (v_week_end+2,v_week_end+3,v_week_end+4,v_week_end+8);
  expected_days:=jsonb_build_array(v_week_start-800,v_week_start-400,v_week_start-31,v_week_start,v_week_end);
  set local role authenticated;
  payload:=public.arena_admin_calendar();
  if payload<>jsonb_build_object(
    'today',v_today,'days',expected_days,
    'scheduledExperimentDays',jsonb_build_array(v_week_end+2,v_week_end+8)
  ) then
    raise exception 'Calendar lost history, order or scheduled experiment visibility boundaries: %',payload;
  end if;
  reset role;

  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_admin_calendar();
    raise exception 'Ordinary player read the admin calendar';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  -- The private helper is equally protected even though execute is granted.
  begin
    perform arena_private.admin_calendar();
    raise exception 'Ordinary player bypassed calendar authorization';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  reset role;
  for n in 1..3 loop
    perform set_config('request.jwt.claim.sub',case n when 1 then anonymous_id::text when 2 then missing_id::text else '' end,true);
    set local role authenticated;
    begin
      perform public.arena_admin_calendar();
      raise exception 'Unverified identity read the admin calendar';
    exception when insufficient_privilege then
      if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if;
    end;
    reset role;
  end loop;

  update public.profiles set is_superadmin=false where id=admin_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_admin_calendar();
    raise exception 'Revoked superadmin retained calendar access';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  reset role;
  raise notice 'Arena admin calendar database assertions passed';
end $test$;
rollback;
