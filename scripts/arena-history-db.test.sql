-- Isolated-only history, snapshots, authorization and progress regressions.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
set local timezone='Pacific/Auckland';

create function pg_temp.complete_arena(p_round uuid,p_profile uuid,p_slot integer) returns void
language plpgsql as $$
declare
  e uuid[]; q uuid[]:='{}'; s uuid[]:='{}'; attempt uuid; moment timestamptz; opens timestamptz; n integer; a uuid; b uuid; winner uuid;
begin
  select array_agg(id order by slot) into e from arena_private.entries where round_id=p_round;
  select opens_at,least(opens_at+interval '1 hour',statement_timestamp()-interval '1 second')
    into opens,moment from arena_private.rounds where id=p_round;
  insert into arena_private.attempts(round_id,profile_id,flips,started_at,completed_at,champion_entry_id)
    values(p_round,p_profile,array_fill(false,array[7]),opens,moment,e[p_slot]) returning id into attempt;
  for n in 1..7 loop
    if n<=4 then
      a:=e[(n-1)*2+1];b:=e[(n-1)*2+2];
      winner:=case when e[p_slot] in(a,b) then e[p_slot] else a end;
      q:=array_append(q,winner);
    elsif n<=6 then
      a:=q[(n-5)*2+1];b:=q[(n-5)*2+2];
      winner:=case when e[p_slot] in(a,b) then e[p_slot] else a end;
      s:=array_append(s,winner);
    else a:=s[1];b:=s[2];winner:=e[p_slot]; end if;
    insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type,accepted_at)
      values(attempt,n,a,b,winner,case when n<=4 then 'same_image' else 'different_images' end,opens+(moment-opens)*n/8);
  end loop;
end $$;

do $test$
declare
  today date:=(clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid:=gen_random_uuid();viewer_id uuid:=gen_random_uuid();other_id uuid:=gen_random_uuid();anonymous_id uuid:=gen_random_uuid();
  voters uuid[]:='{}';round_ids uuid[]:='{}';caption_ids uuid[];entry_ids uuid[];
  fixture_round uuid;voter uuid;day date;payload jsonb;before_payload jsonb;history jsonb;snapshot jsonb;next_snapshot jsonb;
  n integer;chosen_slot integer;weekly integer;expected_month_count integer;month_start date;
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use isolated arena_isolated_test'; end if;
  if exists(select 1 from arena_private.rounds) then raise exception 'History fixtures require empty Arena rounds'; end if;
  if not has_function_privilege('authenticated','public.arena_history(date)','execute')
    or not has_function_privilege('authenticated','public.arena_day_recap(date)','execute')
    or has_function_privilege('anon','public.arena_history(date)','execute')
    or has_function_privilege('anon','public.arena_day_recap(date)','execute')
    or has_function_privilege('authenticated','arena_private.verified_completions(uuid,uuid)','execute')
    or has_table_privilege('authenticated','arena_private.result_snapshots','select,insert,update,delete')
    or has_table_privilege('anon','arena_private.result_snapshots','select,insert,update,delete') then
    raise exception 'History privilege boundary failed';
  end if;
  if not (select relrowsecurity from pg_class where oid='arena_private.result_snapshots'::regclass)
    or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and p.proname in('arena_history','arena_day_recap') and p.prosecdef)
    or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='arena_private' and p.proname in('history','day_recap','verified_completions')
        and not coalesce(p.proconfig@>array['search_path=""'],false)) then
    raise exception 'History RLS, public invoker or fixed-search-path audit failed';
  end if;
  insert into auth.users(id,email,is_anonymous) values
    (admin_id,admin_id::text||'@history-test.invalid',false),
    (viewer_id,viewer_id::text||'@history-test.invalid',false),
    (other_id,other_id::text||'@history-test.invalid',false),
    (anonymous_id,anonymous_id::text||'@history-test.invalid',true);
  insert into public.profiles(id) values(admin_id),(viewer_id),(other_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  for n in 1..7 loop
    voter:=gen_random_uuid();voters:=array_append(voters,voter);
    insert into auth.users(id,email,is_anonymous) values(voter,voter::text||'@history-test.invalid',false);
    insert into public.profiles(id) values(voter);
  end loop;
  select array_agg(id order by id) into caption_ids from(select id from public.captions order by id limit 8)c;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  for n in 0..18 loop
    day:=today-18+n;
    set local role authenticated;
    fixture_round:=public.arena_publish_round(day,caption_ids);
    reset role;
    round_ids:=array_append(round_ids,fixture_round);
    if n between 0 and 6 or n between 13 and 17 then
      perform pg_temp.complete_arena(fixture_round,viewer_id,case when n=17 then 5 else 1 end);
    end if;
  end loop;
  -- Yesterday: counts 3,2,1,1,1. All three tied third-place entries must be shown.
  fixture_round:=round_ids[18];
  for n in 1..7 loop
    chosen_slot:=case when n<=3 then 1 when n<=5 then 2 when n=6 then 3 else 4 end;
    perform pg_temp.complete_arena(fixture_round,voters[n],chosen_slot);
  end loop;
  -- Raw completion flags and unfinished attempts are deliberately not official.
  select array_agg(id order by slot) into entry_ids from arena_private.entries where round_id=round_ids[10];
  insert into arena_private.attempts(round_id,profile_id,flips,completed_at,champion_entry_id)
    select round_ids[10],viewer_id,array_fill(false,array[7]),opens_at+interval '1 hour',entry_ids[1]
    from arena_private.rounds where id=round_ids[10];
  perform pg_temp.complete_arena(round_ids[11],viewer_id,1);
  update arena_private.attempts a set completed_at=r.opens_at-interval '1 second'
    from arena_private.rounds r where a.round_id=r.id and r.id=round_ids[11] and a.profile_id=viewer_id;
  insert into arena_private.attempts(round_id,profile_id,flips)
    values(round_ids[19],viewer_id,array_fill(false,array[7]));
  perform pg_temp.complete_arena(round_ids[19],voters[1],1);
  perform pg_temp.complete_arena(round_ids[19],voters[2],1);
  perform pg_temp.complete_arena(round_ids[19],voters[3],2);

  perform set_config('request.jwt.claim.sub',viewer_id::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',viewer_id,'user_metadata',jsonb_build_object('is_superadmin',true,'arena_complete',true))::text,true);
  set local role authenticated;
  payload:=public.arena_day_recap(today);
  if payload->>'status' is distinct from 'locked' or payload->>'total' is distinct from '0'
    or jsonb_array_length(payload->'entries')<>0 or payload->>'ownCompleted' is distinct from 'false' then
    raise exception 'Today unlocked with another caller completion or editable metadata: %',payload;
  end if;
  payload:=public.arena_day_recap(today-1);
  if payload->>'status' is distinct from 'ready' or payload->>'finalized' is distinct from 'true'
    or (payload->>'total')::integer<>8 or jsonb_array_length(payload->'entries')<>5
    or (payload#>>'{entries,2,rank}')::integer<>3 or payload#>>'{entries,4,tied}' is distinct from 'true'
    or (payload#>>'{ownChampion,rank}')::integer<>3 or (payload#>>'{ownChampion,count}')::integer<>1
    or payload->>'ownCompleted' is distinct from 'true' then
    raise exception 'Closed recap count, own champion or all cutoff ties incorrect: %',payload;
  end if;
  before_payload:=payload;
  payload:=public.arena_day_recap(today-5);
  if payload->>'status' is distinct from 'ready' or payload#>>'{ownChampion,rank}' is distinct from '1' then
    raise exception 'Own champion missing in other historical day';
  end if;
  -- The caller can have a champion outside the community podium.
  reset role;
  perform pg_temp.complete_arena(round_ids[14],voters[1],2);
  perform pg_temp.complete_arena(round_ids[14],voters[2],3);
  perform pg_temp.complete_arena(round_ids[14],voters[3],4);
  perform pg_temp.complete_arena(round_ids[14],voters[4],5);
  -- Snapshot of today-5 already exists, so use today-4 for the outside-podium case.
  perform pg_temp.complete_arena(round_ids[15],voters[1],2);
  perform pg_temp.complete_arena(round_ids[15],voters[2],3);
  perform pg_temp.complete_arena(round_ids[15],voters[3],4);
  perform pg_temp.complete_arena(round_ids[15],voters[4],5);
  perform pg_temp.complete_arena(round_ids[15],voters[5],2);
  perform pg_temp.complete_arena(round_ids[15],voters[6],3);
  perform pg_temp.complete_arena(round_ids[15],voters[7],4);
  set local role authenticated;
  payload:=public.arena_day_recap(today-4);
  if (payload#>>'{ownChampion,rank}')::integer<>4 or jsonb_array_length(payload->'entries')<>3 then
    raise exception 'Own champion outside podium was omitted or incorrectly ranked: %',payload;
  end if;
  if (payload->>'expiresAt')::timestamptz is distinct from ((today+1)::timestamp at time zone 'America/New_York') then
    raise exception 'Recap expiry ignores New York boundary';
  end if;
  history:=public.arena_history(today);
  if history->>'month' is distinct from date_trunc('month',today::timestamp)::date::text
    or history->>'firstDay' is distinct from (today-18)::text
    or (history#>>'{progress,totalCompleted}')::integer<>12
    or (history#>>'{progress,currentStreak}')::integer<>5
    or (history#>>'{progress,bestStreak}')::integer<>7
    or (history#>>'{yesterday,ownRank}')::integer<>3 then
    raise exception 'History completion verification, streak or bounds incorrect: %',history;
  end if;
  if history::text like '%'||other_id::text||'%' or payload::text like '%'||voters[1]::text||'%' then
    raise exception 'Other participant identity leaked';
  end if;
  reset role;
  select count(*)::integer into weekly from arena_private.verified_completions(viewer_id,null)
    where canonical_day>=date_trunc('week',today::timestamp)::date;
  select count(*)::integer into expected_month_count from arena_private.verified_completions(viewer_id,null)
    where canonical_day>=date_trunc('month',today::timestamp)::date;
  if (history#>>'{progress,weeklyCompleted}')::integer<>weekly
    or jsonb_array_length(history->'completedDays')<>expected_month_count then
    raise exception 'Weekly or month completion counts incorrect';
  end if;
  select to_jsonb(s) into snapshot from arena_private.result_snapshots s where s.round_id=round_ids[18];
  -- Privacy withdrawal cannot expose frozen captions/images or change progress.
  update public.captions set is_public=false where id=caption_ids[1];
  set local role authenticated;
  payload:=public.arena_day_recap(today-1);
  history:=public.arena_history();
  if payload->>'status' is distinct from 'unavailable' or payload->>'total' is distinct from '0'
    or payload->>'ownCompleted' is distinct from 'true' or payload->'ownChampion'<>'null'::jsonb
    or jsonb_array_length(payload->'entries')<>0
    or (history#>>'{progress,totalCompleted}')::integer<>12 then raise exception 'Withdrawn content or progress regression'; end if;
  reset role;
  update public.captions set is_public=true where id=caption_ids[1];
  -- Simulate later erasure of another participant; frozen aggregate totals stay.
  delete from arena_private.attempts where round_id=round_ids[18] and profile_id=voters[1];
  set local role authenticated;
  payload:=public.arena_day_recap(today-1);
  if payload->'entries' is distinct from before_payload->'entries' or payload->>'total'<>'8' then
    raise exception 'Final results were recalculated after finalization';
  end if;
  reset role;
  select to_jsonb(s) into next_snapshot from arena_private.result_snapshots s where s.round_id=round_ids[18];
  if next_snapshot is distinct from snapshot then raise exception 'Snapshot idempotency failed'; end if;

  -- Complete today to verify caller-specific history updates.
  delete from arena_private.attempts where round_id=round_ids[19] and profile_id=viewer_id;
  -- The fixture helper supplies the same seven stored bracket choices and a
  -- completion within today's canonical window, independent of wall-clock hour.
  perform pg_temp.complete_arena(round_ids[19],viewer_id,3);
  set local role authenticated;
  payload:=public.arena_day_recap(today);
  history:=public.arena_history();
  if payload->>'status' is distinct from 'ready' or payload->>'finalized' is distinct from 'false'
    or (payload->>'total')::integer<>4 or (payload#>>'{ownChampion,rank}')::integer<>2
    or (history#>>'{progress,totalCompleted}')::integer<>13
    or (history#>>'{progress,currentStreak}')::integer<>6 then raise exception 'Today completion gating or progress failed: %',payload; end if;
  perform set_config('request.jwt.claim.sub',other_id::text,true);
  if (public.arena_history()#>>'{progress,totalCompleted}')::integer<>0
    or public.arena_day_recap(today)->>'status' is distinct from 'locked' then raise exception 'Caller isolation failed'; end if;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  if public.arena_day_recap(today)->>'status' is distinct from 'locked' then raise exception 'Superadmin bypassed gating'; end if;
  payload:=public.arena_day_recap(today-8);
  if payload->>'status' is distinct from 'empty' or payload->>'finalized' is distinct from 'true'
    or payload->>'total'<>'0' or jsonb_array_length(payload->'entries')<>0 then raise exception 'Empty result invented podium'; end if;
  payload:=public.arena_day_recap(today-30);
  if payload->>'status' is distinct from 'not_published' or payload->'roundId'<>'null'::jsonb then raise exception 'Unpublished day exposed data'; end if;
  begin perform public.arena_day_recap(today+1);raise exception 'Future day allowed';exception when invalid_parameter_value then null;end;
  begin perform public.arena_history((today+interval '1 month')::date);raise exception 'Future month allowed';exception when invalid_parameter_value then null;end;
  begin perform public.arena_day_recap(null);raise exception 'Null day allowed';exception when invalid_parameter_value then null;end;
  begin perform count(*) from arena_private.result_snapshots;raise exception 'Raw snapshot access granted';exception when insufficient_privilege then null;end;
  begin perform count(*) from arena_private.attempts;raise exception 'Raw attempt access granted';exception when insufficient_privilege then null;end;
  perform set_config('request.jwt.claim.sub',anonymous_id::text,true);
  begin perform public.arena_history();raise exception 'Anonymous user allowed';exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise;end if;end;
  perform set_config('request.jwt.claim.sub','',true);
  begin perform public.arena_day_recap(today-1);raise exception 'Missing user allowed';exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise;end if;end;
  reset role;
  set local role anon;
  begin perform public.arena_history();raise exception 'Anon role allowed';exception when insufficient_privilege then null;end;
  reset role;

  -- Canonical local-date streaks are independent of 23/25-hour DST intervals.
  if extract(epoch from ((date '2026-03-09')::timestamp at time zone 'America/New_York')-
      ((date '2026-03-08')::timestamp at time zone 'America/New_York'))/3600<>23
    or extract(epoch from ((date '2026-11-02')::timestamp at time zone 'America/New_York')-
      ((date '2026-11-01')::timestamp at time zone 'America/New_York'))/3600<>25 then
    raise exception 'DST canonical boundary assertion failed';
  end if;
end $test$;
rollback;
select 'Arena history database checks passed; all fixtures rolled back.' as result;
