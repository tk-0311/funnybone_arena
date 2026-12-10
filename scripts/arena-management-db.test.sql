-- Deployed Arena management fixtures: disposable compatibility DB only, all rollback.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
set local timezone='Pacific/Auckland';
do $test$
declare
  today date := (clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid := gen_random_uuid(); player_id uuid := gen_random_uuid();
  anonymous_id uuid := gen_random_uuid(); missing_id uuid := gen_random_uuid();
  caption_ids uuid[]; alternate_ids uuid[]; bad_ids uuid[];
  yesterday_id uuid; today_id uuid; future_id uuid; collision_id uuid;
  entry_ids uuid[]; v_attempt_id uuid; pair_a uuid; pair_b uuid;
  payload jsonb; expected_pairs jsonb; altered_pairs jsonb; history jsonb;
  n integer; before_entries uuid[];
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use the isolated arena_isolated_test database'; end if;
  if exists(select 1 from arena_private.rounds where canonical_day between today-1 and today+3) then
    raise exception 'Management fixtures need empty canonical days';
  end if;
  if has_function_privilege('anon','public.arena_admin_rounds(date,date)','execute')
    or has_function_privilege('anon','public.arena_update_round(uuid,date,uuid[],integer,jsonb)','execute')
    or has_function_privilege('anon','public.arena_set_round_visibility(uuid,boolean,integer)','execute')
    or has_function_privilege('authenticated','arena_private.admin_round_payload(uuid)','execute')
    or not has_function_privilege('authenticated','public.arena_admin_rounds(date,date)','execute')
    or (select prosecdef from pg_proc where oid='public.arena_update_round(uuid,date,uuid[],integer,jsonb)'::regprocedure) then
    raise exception 'Management function grants/invoker boundary failed';
  end if;
  insert into auth.users(id,is_anonymous) values(admin_id,false),(player_id,false),(anonymous_id,true),(missing_id,false);
  insert into public.profiles(id) values(admin_id),(player_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  select array_agg(id order by id) into caption_ids from (select id from public.captions order by id limit 8) q;
  select array_agg(id order by id) into alternate_ids from (select id from public.captions order by id offset 8 limit 8) q;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  yesterday_id:=public.arena_publish_round(today-1,caption_ids);
  today_id:=public.arena_publish_round(today,caption_ids);
  future_id:=public.arena_publish_round(today+1,caption_ids);
  collision_id:=public.arena_publish_round(today+3,caption_ids);
  payload:=public.arena_admin_rounds(today-1,today+3);
  if jsonb_array_length(payload)<>4 or payload#>>'{0,status}'<>'closed'
    or payload#>>'{1,status}'<>'open' or payload#>>'{2,status}'<>'scheduled'
    or payload#>>'{0,editable}'<>'false' or payload#>>'{2,editable}'<>'true'
    or payload#>>'{2,revision}'<>'1' or payload#>>'{0,visibleWhenClosed}'<>'true'
    or jsonb_array_length(payload#>'{2,pairs}')<>4
    or jsonb_array_length(payload#>'{2,pairs,0,captions}')<>2 then
    raise exception 'Management round payload is invalid: %',payload;
  end if;
  expected_pairs:=payload#>'{2,pairs}';
  begin
    perform public.arena_admin_rounds(today,today+366); raise exception 'Oversize range accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  begin
    perform public.arena_admin_rounds(today,today-1); raise exception 'Reversed range accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  begin
    perform public.arena_admin_rounds(null,today); raise exception 'Null range accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  begin
    perform public.arena_admin_rounds(today,'infinity'); raise exception 'Infinite range accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE_RANGE' then raise; end if; end;
  perform public.arena_admin_rounds('2000-01-01','2000-12-31');
  if public.arena_admin_rounds(today+4,today+5)<>'[]'::jsonb then raise exception 'Empty range invented rounds'; end if;
  begin
    perform public.arena_update_round(future_id,today+2,caption_ids,0,expected_pairs); raise exception 'Stale update accepted';
  exception when serialization_failure then if sqlerrm<>'ARENA_CONFLICT' then raise; end if; end;
  altered_pairs:=jsonb_set(expected_pairs,'{0,captions,0,content}','"Changed after review"');
  begin
    perform public.arena_update_round(future_id,today+2,caption_ids,1,altered_pairs); raise exception 'Stale reviewed text accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_CONTENT_CHANGED' then raise; end if; end;
  altered_pairs:=jsonb_set(expected_pairs,'{0,imageUrl}','"https://example.test/replaced.jpg"');
  begin
    perform public.arena_update_round(future_id,today+2,caption_ids,1,altered_pairs); raise exception 'Stale reviewed image accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_CONTENT_CHANGED' then raise; end if; end;
  bad_ids:=caption_ids; bad_ids[2]:=caption_ids[3]; bad_ids[3]:=caption_ids[2];
  begin
    perform public.arena_update_round(future_id,today+2,bad_ids,1,expected_pairs); raise exception 'Cross-image pair accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_CONTENT' then raise; end if; end;
  begin
    perform public.arena_update_round(future_id,today+2,null,1,expected_pairs); raise exception 'Null captions accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_CONTENT' then raise; end if; end;
  begin
    perform public.arena_update_round(future_id,today-1,caption_ids,1,expected_pairs); raise exception 'Moving into past accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_DATE' then raise; end if; end;
  begin
    perform public.arena_update_round(future_id,today+3,caption_ids,1,expected_pairs); raise exception 'Collision accepted';
  exception when unique_violation then null; end;
  reset role;
  select array_agg(id order by slot) into before_entries from arena_private.entries where round_id=future_id;
  if (select revision from arena_private.rounds where id=future_id)<>1
    or (select canonical_day from arena_private.rounds where id=future_id)<>today+1 then raise exception 'Rejected edit changed round'; end if;
  select jsonb_agg(jsonb_build_object('imageId',a.image_id,'imageUrl',i.url,'captions',
    jsonb_build_array(jsonb_build_object('id',a.id,'content',a.content),jsonb_build_object('id',b.id,'content',b.content))) order by g.n)
    into expected_pairs from generate_series(1,4) g(n)
    join public.captions a on a.id=alternate_ids[(g.n-1)*2+1]
    join public.captions b on b.id=alternate_ids[(g.n-1)*2+2] join public.images i on i.id=a.image_id;
  set local role authenticated;
  payload:=public.arena_update_round(future_id,today+2,alternate_ids,1,expected_pairs);
  if payload->>'id'<>future_id::text or payload->>'day'<>(today+2)::text
    or payload->>'revision'<>'2' or payload->'pairs'<>expected_pairs then raise exception 'Edited payload incorrect: %',payload; end if;
  reset role;
  if (select count(*) from arena_private.entries where round_id=future_id)<>8
    or exists(select 1 from arena_private.entries where round_id=future_id and id=any(before_entries)) then
    raise exception 'New unplayed lineup not persisted'; end if;

  -- A started round is immutable even before its first accepted choice.
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  perform public.arena_start_round(today_id);
  reset role;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_update_round(today_id,today,alternate_ids,1,expected_pairs); raise exception 'Started round edited';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_LOCKED' then raise; end if; end;
  begin
    perform public.arena_update_round(yesterday_id,today+1,alternate_ids,1,expected_pairs); raise exception 'Closed round edited';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_LOCKED' then raise; end if; end;
  reset role;

  -- A genuine past completion stays in personal progress when its public view is hidden.
  select array_agg(id order by slot) into entry_ids from arena_private.entries where round_id=yesterday_id;
  insert into arena_private.attempts(round_id,profile_id,flips,started_at,completed_at,champion_entry_id)
    values(yesterday_id,player_id,array_fill(false,array[7]),
      (today-1)::timestamp at time zone 'America/New_York'+interval '1 hour',
      (today-1)::timestamp at time zone 'America/New_York'+interval '1 hour 1 minute',entry_ids[1]) returning id into v_attempt_id;
  for n in 1..7 loop
    if n<=4 then pair_a:=entry_ids[(n-1)*2+1]; pair_b:=entry_ids[(n-1)*2+2];
    elsif n=5 then pair_a:=entry_ids[1]; pair_b:=entry_ids[3];
    elsif n=6 then pair_a:=entry_ids[5]; pair_b:=entry_ids[7];
    else pair_a:=entry_ids[1]; pair_b:=entry_ids[5]; end if;
    insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type,accepted_at)
      values(v_attempt_id,n,pair_a,pair_b,pair_a,case when n<=4 then 'same_image' else 'different_images' end,
        (today-1)::timestamp at time zone 'America/New_York'+interval '1 hour'+make_interval(secs=>n));
  end loop;
  set local role authenticated;
  payload:=public.arena_set_round_visibility(yesterday_id,false,1);
  if payload->>'visibleWhenClosed'<>'false' or payload->>'revision'<>'2'
    or payload->>'id'<>yesterday_id::text then raise exception 'Visibility write failed'; end if;
  begin
    perform public.arena_set_round_visibility(yesterday_id,true,1); raise exception 'Stale visibility write accepted';
  exception when serialization_failure then if sqlerrm<>'ARENA_CONFLICT' then raise; end if; end;
  begin
    perform public.arena_set_round_visibility(yesterday_id,null,2); raise exception 'Null visibility accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_VISIBILITY' then raise; end if; end;
  reset role;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_get_state(yesterday_id); raise exception 'Hidden direct round URL leaked';
  exception when raise_exception then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  begin
    perform public.arena_start_round(yesterday_id); raise exception 'Hidden saved attempt leaked';
  exception when raise_exception then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  begin
    perform public.arena_submit_choice(yesterday_id,1,entry_ids[1]); raise exception 'Hidden idempotent choice leaked';
  exception when raise_exception then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  payload:=public.arena_day_recap(today-1);
  if payload->>'status'<>'not_published' or payload->'roundId'<>'null'::jsonb
    or payload->'entries'<>'[]'::jsonb or payload->'ownChampion'<>'null'::jsonb
    or payload->>'ownCompleted'<>'false' or payload->>'total'<>'0' then raise exception 'Hidden recap leaked: %',payload; end if;
  payload:=public.arena_top_picks();
  if payload->'roundId'<>'null'::jsonb or payload->'entries'<>'[]'::jsonb
    or payload->>'status'<>'empty' then raise exception 'Hidden top picks leaked'; end if;
  history:=public.arena_history();
  if history#>>'{progress,totalCompleted}'<>'1'
    or history#>>'{yesterday,status}'<>'not_published'
    or (history->'completedDays') ? (today-1)::text
    or history->>'firstDay'<>today::text then raise exception 'Hidden calendar leaked or progress erased: %',history; end if;
  -- Normal players, anonymous identities, missing profiles and signed-out calls cannot manage.
  begin
    perform public.arena_admin_rounds(today-1,today+3); raise exception 'Player listed management rounds';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  begin
    perform public.arena_set_round_visibility(yesterday_id,true,2); raise exception 'Player changed visibility';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  begin
    perform public.arena_update_round(future_id,today+2,alternate_ids,2,expected_pairs); raise exception 'Player edited round';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  reset role;
  for n in 1..3 loop
    perform set_config('request.jwt.claim.sub',case n when 1 then anonymous_id::text when 2 then missing_id::text else '' end,true);
    set local role authenticated;
    begin
      perform public.arena_admin_rounds(today-1,today+3); raise exception 'Unverified identity listed rounds';
    exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
    reset role;
  end loop;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  payload:=public.arena_admin_rounds(today-1,today+3);
  if payload#>>'{0,id}'<>yesterday_id::text or payload#>>'{0,visibleWhenClosed}'<>'false'
    or jsonb_array_length(payload#>'{0,pairs}')<>4 then raise exception 'Admin lost hidden round'; end if;
  payload:=public.arena_admin_metrics(today-1,today+3,yesterday_id);
  if payload#>>'{selectedRound,completed}'<>'1' or jsonb_array_length(payload#>'{selectedRound,entries}')<>8 then
    raise exception 'Visibility erased admin metrics'; end if;
  perform public.arena_set_round_visibility(yesterday_id,true,2);
  reset role;
  if (select count(*) from arena_private.choices where arena_private.choices.attempt_id=v_attempt_id)<>7
    or (select count(*) from arena_private.attempts where id=v_attempt_id)<>1 then raise exception 'Visibility deleted saved picks'; end if;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  payload:=public.arena_day_recap(today-1);
  if payload->>'status'<>'ready' or payload->>'total'<>'1' or payload->>'ownCompleted'<>'true' then
    raise exception 'Re-enabled recap did not restore persisted results: %',payload; end if;
  reset role;
  update public.profiles set is_superadmin=false where id=admin_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_admin_rounds(today-1,today+3); raise exception 'Revoked superadmin retained management access';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  reset role;
  raise notice 'Arena deployed management database assertions passed';
end $test$;
rollback;
