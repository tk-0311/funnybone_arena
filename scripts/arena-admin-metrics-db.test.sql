-- Analytics fixtures live only in the disposable compatibility DB and roll back.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
set local timezone='Pacific/Auckland';
do $test$
declare
  today date := (clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid := gen_random_uuid(); player_id uuid := gen_random_uuid();
  partial_id uuid := gen_random_uuid(); viewer_id uuid := gen_random_uuid();
  anonymous_id uuid := gen_random_uuid(); no_profile_id uuid := gen_random_uuid();
  v_caption_ids uuid[]; yesterday_id uuid; today_id uuid; future_id uuid; draft_id uuid;
  v_entries uuid[]; attempt_id uuid; fixture_round_id uuid; chosen uuid; pair_a uuid; pair_b uuid;
  payload jsonb; item jsonb; normal_text text; n integer; r integer;
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use the isolated arena_isolated_test database'; end if;
  if exists(select 1 from arena_private.rounds where canonical_day between today-1 and today+2) then
    raise exception 'Analytics fixtures need empty canonical days';
  end if;
  if not has_function_privilege('authenticated','public.arena_admin_metrics(date,date,uuid)','execute')
    or has_function_privilege('anon','public.arena_admin_metrics(date,date,uuid)','execute')
    or has_function_privilege('anon','arena_private.admin_metrics(date,date,uuid)','execute') then
    raise exception 'Analytics privilege boundary failed';
  end if;
  if (select prosecdef from pg_proc where oid='public.arena_admin_metrics(date,date,uuid)'::regprocedure)
    or not (select prosecdef from pg_proc where oid='arena_private.admin_metrics(date,date,uuid)'::regprocedure) then
    raise exception 'Public analytics endpoint must be invoker and private helper definer';
  end if;
  insert into auth.users(id,email,is_anonymous) values
    (admin_id,admin_id::text||'@arena-metrics-test.invalid',false),
    (player_id,player_id::text||'@arena-metrics-test.invalid',false),
    (partial_id,partial_id::text||'@arena-metrics-test.invalid',false),
    (viewer_id,viewer_id::text||'@arena-metrics-test.invalid',false),
    (anonymous_id,anonymous_id::text||'@arena-metrics-test.invalid',true),
    (no_profile_id,no_profile_id::text||'@arena-metrics-test.invalid',false);
  insert into public.profiles(id) values(admin_id),(player_id),(partial_id),(viewer_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  select array_agg(id order by id) into v_caption_ids from (select id from public.captions order by id limit 8) q;
  select content into normal_text from public.captions where id=v_caption_ids[1];
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  yesterday_id:=public.arena_publish_round(today-1,v_caption_ids);
  today_id:=public.arena_publish_round(today,v_caption_ids);
  future_id:=public.arena_publish_round(today+1,v_caption_ids);
  reset role;
  insert into arena_private.rounds(canonical_day,opens_at,closes_at,created_by)
    values(today+2,(today+2)::timestamp at time zone 'America/New_York',
      (today+3)::timestamp at time zone 'America/New_York',admin_id) returning id into draft_id;

  for r in 1..2 loop
    fixture_round_id:=case when r=1 then yesterday_id else today_id end;
    select array_agg(id order by slot) into v_entries from arena_private.entries where arena_private.entries.round_id=fixture_round_id;
    insert into arena_private.attempts(round_id,profile_id,flips,started_at,completed_at,champion_entry_id)
      values(fixture_round_id,player_id,array_fill(false,array[7]),clock_timestamp()-make_interval(secs=>case when r=1 then 140 else 70 end),
        clock_timestamp(),v_entries[1]) returning id into attempt_id;
    -- Exactly seven accepted choices from one valid bracket path.
    for n in 1..7 loop
      if n<=4 then pair_a:=v_entries[(n-1)*2+1]; pair_b:=v_entries[(n-1)*2+2];
      elsif n=5 then pair_a:=v_entries[1]; pair_b:=v_entries[3];
      elsif n=6 then pair_a:=v_entries[5]; pair_b:=v_entries[7];
      else pair_a:=v_entries[1]; pair_b:=v_entries[5]; end if;
      chosen:=pair_a;
      insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type)
        values(attempt_id,n,pair_a,pair_b,chosen,case when n<=4 then 'same_image' else 'different_images' end);
    end loop;
    insert into arena_private.events(round_id,profile_id,name) values
      (fixture_round_id,player_id,'arena_opened'),(fixture_round_id,player_id,'results_viewed');
  end loop;
  select array_agg(id order by slot) into v_entries from arena_private.entries where arena_private.entries.round_id=today_id;
  insert into arena_private.attempts(round_id,profile_id,flips)
    values(today_id,partial_id,array_fill(false,array[7])) returning id into attempt_id;
  insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type)
    values(attempt_id,1,v_entries[1],v_entries[2],v_entries[2],'same_image');
  insert into arena_private.events(round_id,profile_id,name) values
    (today_id,partial_id,'arena_opened'),(today_id,viewer_id,'arena_opened');
  insert into arena_private.events(round_id,profile_id,name) values(today_id,player_id,'arena_opened') on conflict do nothing;

  set local role authenticated;
  payload:=public.arena_admin_metrics(today-1,today+2);
  if (payload#>>'{summary,rounds}')::int<>3 or (payload#>>'{summary,opened}')::int<>4
    or (payload#>>'{summary,uniquePlayers}')::int<>2 or (payload#>>'{summary,started}')::int<>3
    or (payload#>>'{summary,completed}')::int<>2 or (payload#>>'{summary,comparisons}')::int<>15
    or (payload#>>'{summary,sameImageComparisons}')::int<>9
    or (payload#>>'{summary,differentImageComparisons}')::int<>6
    or (payload#>>'{summary,resultsViewed}')::int<>2
    or abs((payload#>>'{summary,averageCompletionSeconds}')::numeric-105)>0.1 then
    raise exception 'Analytics summary counts or duration are incorrect: %',payload->'summary';
  end if;
  if jsonb_array_length(payload->'daily')<>3 or payload#>>'{daily,0,status}'<>'scheduled'
    or payload#>>'{daily,0,day}'<>(today+1)::text or payload#>>'{daily,1,status}'<>'open'
    or payload#>>'{daily,2,status}'<>'closed' or (payload#>>'{daily,1,started}')::int<>2
    or (payload#>>'{daily,1,completed}')::int<>1 or (payload#>>'{daily,1,comparisons}')::int<>8
    or payload#>>'{selectedRound,roundId}'<>today_id::text then
    raise exception 'Daily order, counts, New York status or default selected round is incorrect: %',payload;
  end if;
  if jsonb_array_length(payload#>'{selectedRound,entries}')<>8
    or (payload#>>'{selectedRound,entries,0,championCount}')::int<>1
    or (payload#>>'{selectedRound,entries,0,sameImageShown}')::int<>2
    or (payload#>>'{selectedRound,entries,0,sameImageWins}')::int<>1
    or (payload#>>'{selectedRound,entries,0,differentImageShown}')::int<>2
    or (payload#>>'{selectedRound,entries,0,differentImageWins}')::int<>2
    or (payload#>>'{selectedRound,entries,1,sameImageWins}')::int<>1
    or (payload#>>'{selectedRound,entries,7,championCount}')::int<>0 then
    raise exception 'Per-entry counts confused champions with actual matchup exposure: %',payload->'selectedRound';
  end if;
  if position(player_id::text in payload::text)>0 or position(partial_id::text in payload::text)>0
    or position(viewer_id::text in payload::text)>0 or position(attempt_id::text in payload::text)>0 then
    raise exception 'Analytics exposed participant or attempt identities';
  end if;
  payload:=public.arena_admin_metrics(today-1,today+1,yesterday_id);
  if payload#>>'{selectedRound,roundId}'<>yesterday_id::text
    or (payload#>>'{selectedRound,completed}')::int<>1 then raise exception 'Explicit round selection failed'; end if;
  payload:=public.arena_admin_metrics(today+1,today+1);
  if payload#>>'{selectedRound,roundId}'<>future_id::text
    or payload#>>'{selectedRound,status}'<>'scheduled'
    or (payload#>>'{summary,started}')::int<>0
    or payload#>'{summary,averageCompletionSeconds}'<>'null'::jsonb then
    raise exception 'Future-only empty round selection failed: %',payload;
  end if;
  payload:=public.arena_admin_metrics(today+10,today+20);
  if payload->'selectedRound'<>'null'::jsonb or jsonb_array_length(payload->'daily')<>0
    or (payload#>>'{summary,rounds}')::int<>0 then raise exception 'Empty range invented data'; end if;
  perform public.arena_admin_metrics('2000-01-01','2000-12-31'); -- exactly 366 inclusive days is allowed.
  begin
    perform public.arena_admin_metrics(today,today+366); raise exception 'Oversized range was allowed';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  begin
    perform public.arena_admin_metrics(today,today-1); raise exception 'Reversed range was allowed';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  begin
    perform public.arena_admin_metrics(null,today); raise exception 'Null range was allowed';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  begin
    perform public.arena_admin_metrics(today,'infinity'); raise exception 'Infinite range was allowed';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  begin
    perform public.arena_admin_metrics(today,today,yesterday_id); raise exception 'Out-of-range round was allowed';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  begin
    perform public.arena_admin_metrics(today-1,today+2,draft_id); raise exception 'Draft round was allowed';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  begin
    perform count(*) from arena_private.attempts; raise exception 'Analytics granted raw attempt access';
  exception when insufficient_privilege then null; end;
  reset role;

  update public.captions set is_public=false where id=v_caption_ids[1];
  set local role authenticated;
  payload:=public.arena_admin_metrics(today-1,today+1,today_id);
  if payload#>>'{selectedRound,status}'<>'unavailable'
    or jsonb_array_length(payload#>'{selectedRound,entries}')<>0
    or (payload#>>'{summary,comparisons}')::int<>15
    or (payload#>>'{selectedRound,completed}')::int<>1 then
    raise exception 'Withdrawn content leaked or erased honest activity metrics';
  end if;
  reset role;
  update public.captions set is_public=true,content='Changed after publication' where id=v_caption_ids[1];
  set local role authenticated;
  if public.arena_admin_metrics(today,today)#>>'{selectedRound,status}'<>'unavailable' then
    raise exception 'Changed caption content was disclosed';
  end if;
  reset role;
  update public.captions set content=normal_text where id=v_caption_ids[1];
  update arena_private.rounds set status='unavailable' where id=today_id;
  set local role authenticated;
  payload:=public.arena_admin_metrics(today,today);
  if payload#>>'{selectedRound,status}'<>'unavailable' or jsonb_array_length(payload#>'{selectedRound,entries}')<>0 then
    raise exception 'Explicit unavailable status disclosed entries';
  end if;
  reset role;
  update arena_private.rounds set status='published' where id=today_id;
  update public.profiles set is_superadmin=false where id=admin_id;
  set local role authenticated;
  begin
    perform public.arena_admin_metrics(today,today); raise exception 'Revoked superadmin kept access';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',player_id,'user_metadata',jsonb_build_object('is_superadmin',true))::text,true);
  begin
    perform public.arena_admin_metrics(today,today); raise exception 'Ordinary user/metadata spoof got analytics';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  begin
    perform arena_private.admin_metrics(today,today); raise exception 'Private helper bypassed superadmin gate';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',anonymous_id::text,true);
  begin
    perform public.arena_admin_metrics(today,today); raise exception 'Anonymous account got analytics';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',no_profile_id::text,true);
  begin
    perform public.arena_admin_metrics(today,today); raise exception 'Missing profile got analytics';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
  perform set_config('request.jwt.claim.sub','',true);
  begin
    perform public.arena_admin_metrics(today,today); raise exception 'Missing identity got analytics';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
  reset role;
  set local role anon;
  begin
    perform public.arena_admin_metrics(today,today); raise exception 'Anon role got analytics';
  exception when insufficient_privilege then null; end;
  reset role;
end $test$;
rollback;
select 'Arena admin metrics database checks passed; all fixtures rolled back.' as result;
