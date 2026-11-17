-- Ranking fixtures are only for the isolated compatibility database. All roll back.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
set local timezone='Pacific/Auckland';
do $test$
declare
  today date := (clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid := gen_random_uuid(); viewer_id uuid := gen_random_uuid(); anonymous_id uuid := gen_random_uuid();
  voters uuid[] := '{}'; v_caption_ids uuid[]; yesterday_id uuid; today_id uuid; future_id uuid;
  yesterday_entries uuid[]; today_entries uuid[]; payload jsonb; second_payload jsonb;
  voter uuid; champion uuid; n integer;
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use the isolated arena_isolated_test database'; end if;
  if exists(select 1 from arena_private.rounds where canonical_day in (today-1,today,today+1)) then
    raise exception 'Top-picks fixtures require empty canonical days';
  end if;
  if not has_function_privilege('authenticated','public.arena_top_picks()','execute')
    or has_function_privilege('anon','public.arena_top_picks()','execute')
    or has_function_privilege('anon','arena_private.top_picks()','execute')
    or to_regprocedure('public.arena_top_picks(date)') is not null then
    raise exception 'Top-picks privilege boundary failed';
  end if;
  insert into auth.users(id,email,is_anonymous) values
    (admin_id,admin_id::text||'@arena-picks-test.invalid',false),
    (viewer_id,viewer_id::text||'@arena-picks-test.invalid',false),
    (anonymous_id,anonymous_id::text||'@arena-picks-test.invalid',true);
  insert into public.profiles(id) values(admin_id),(viewer_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  for n in 1..8 loop
    voter:=gen_random_uuid(); voters:=array_append(voters,voter);
    insert into auth.users(id,email,is_anonymous) values(voter,voter::text||'@arena-picks-test.invalid',false);
    insert into public.profiles(id) values(voter);
  end loop;
  select array_agg(id order by id) into v_caption_ids from (select id from public.captions order by id limit 8) c;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  yesterday_id:=public.arena_publish_round(today-1,v_caption_ids);
  today_id:=public.arena_publish_round(today,v_caption_ids);
  future_id:=public.arena_publish_round(today+1,v_caption_ids);
  reset role;
  select array_agg(id order by slot) into yesterday_entries from arena_private.entries where round_id=yesterday_id;
  select array_agg(id order by slot) into today_entries from arena_private.entries where round_id=today_id;
  -- Completed fixtures represent champions; unfinished attempts must not affect shares.
  for n in 1..8 loop
    champion:=yesterday_entries[case when n<=4 then 1 when n<=6 then 2 else 3 end];
    insert into arena_private.attempts(round_id,profile_id,flips,completed_at,champion_entry_id)
      values(yesterday_id,voters[n],array_fill(false,array[7]),clock_timestamp(),champion);
  end loop;
  for n in 1..3 loop
    insert into arena_private.attempts(round_id,profile_id,flips,completed_at,champion_entry_id)
      values(today_id,voters[n],array_fill(false,array[7]),clock_timestamp(),today_entries[case when n<=2 then 1 else 2 end]);
  end loop;
  insert into arena_private.attempts(round_id,profile_id,flips)
    values(yesterday_id,viewer_id,array_fill(false,array[7])),(today_id,viewer_id,array_fill(false,array[7]));

  perform set_config('request.jwt.claim.sub',viewer_id::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',viewer_id,'user_metadata',jsonb_build_object('arena_complete',true))::text,true);
  set local role authenticated;
  payload:=public.arena_top_picks();
  if payload->>'period' is distinct from 'yesterday' or payload->>'day' is distinct from (today-1)::text
    or payload->>'roundId' is distinct from yesterday_id::text or (payload->>'total')::int<>8
    or payload->>'status' is distinct from 'ready' or jsonb_array_length(payload->'entries')<>3 then
    raise exception 'Unfinished viewer did not get yesterday only: %',payload;
  end if;
  if (payload#>>'{entries,0,count}')::int<>4 or (payload#>>'{entries,0,rank}')::int<>1
    or (payload#>>'{entries,1,rank}')::int<>2 or (payload#>>'{entries,2,rank}')::int<>2
    or payload#>>'{entries,1,tied}' is distinct from 'true'
    or payload#>>'{entries,2,tied}' is distinct from 'true' then
    raise exception 'Champion counts, denominator or tied ranks are incorrect';
  end if;
  if (payload->>'expiresAt')::timestamptz is distinct from ((today+1)::timestamp at time zone 'America/New_York') then
    raise exception 'Expiration depends on the session timezone';
  end if;
  if payload ? 'attempt' or payload ? 'choices' or position(viewer_id::text in payload::text)>0
    or position(today_id::text in payload::text)>0 or position(future_id::text in payload::text)>0 then
    raise exception 'Private identity, attempt, or current/future round leaked';
  end if;
  begin
    perform count(*) from arena_private.attempts;
    raise exception 'Top picks granted raw attempt access';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  if public.arena_top_picks()->>'period' is distinct from 'yesterday' then
    raise exception 'Superadmin bypassed completion gating';
  end if;
  perform set_config('request.jwt.claim.sub',voters[1]::text,true);
  payload:=public.arena_top_picks();
  if payload->>'period' is distinct from 'today' or payload->>'roundId' is distinct from today_id::text
    or (payload->>'total')::int<>3 or jsonb_array_length(payload->'entries')<>2 then
    raise exception 'A completed caller did not unlock today or zero-count entries were invented';
  end if;
  perform set_config('request.jwt.claim.sub',viewer_id::text,true);
  if public.arena_top_picks()->>'period' is distinct from 'yesterday' then
    raise exception 'Another caller completion was reused';
  end if;
  reset role;

  update public.captions set is_public=false where id=v_caption_ids[1];
  set local role authenticated;
  payload:=public.arena_top_picks();
  if payload->>'status' is distinct from 'unavailable' or payload->>'total' is distinct from '0'
    or jsonb_array_length(payload->'entries')<>0 then raise exception 'Withdrawn content leaked'; end if;
  reset role;
  update public.captions set is_public=true where id=v_caption_ids[1];
  update arena_private.attempts set completed_at=clock_timestamp(),champion_entry_id=today_entries[3]
    where round_id=today_id and profile_id=viewer_id;
  insert into arena_private.attempts(round_id,profile_id,flips,completed_at,champion_entry_id)
    values(today_id,voters[4],array_fill(false,array[7]),clock_timestamp(),today_entries[4]);
  set local role authenticated;
  payload:=public.arena_top_picks();
  second_payload:=public.arena_top_picks();
  if payload->>'period' is distinct from 'today' or (payload->>'total')::int<>5
    or jsonb_array_length(payload->'entries')<>3 or payload->'entries' is distinct from second_payload->'entries'
    or payload#>>'{entries,2,tied}' is distinct from 'true' then
    raise exception 'Completion switch or deterministic top-three tie cutoff failed';
  end if;
  reset role;
  update public.captions set content=null where id=v_caption_ids[1];
  set local role authenticated;
  payload:=public.arena_top_picks();
  if payload->>'period' is distinct from 'today' or payload->>'status' is distinct from 'unavailable'
    or jsonb_array_length(payload->'entries')<>0 then raise exception 'Unavailable completed round fell back or exposed content'; end if;
  reset role;
  update public.captions set content='Fixture caption 1' where id=v_caption_ids[1];
  update arena_private.attempts set completed_at=null,champion_entry_id=null where round_id=yesterday_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  payload:=public.arena_top_picks();
  if payload->>'status' is distinct from 'empty' or payload->>'total' is distinct from '0'
    or jsonb_array_length(payload->'entries')<>0 then raise exception 'Empty results invented picks'; end if;
  reset role;
  update arena_private.rounds set status='draft' where id=yesterday_id;
  set local role authenticated;
  payload:=public.arena_top_picks();
  if payload->'roundId' is distinct from 'null'::jsonb or jsonb_array_length(payload->'entries')<>0 then
    raise exception 'Draft yesterday round was exposed';
  end if;
  perform set_config('request.jwt.claim.sub',anonymous_id::text,true);
  begin
    perform public.arena_top_picks(); raise exception 'Anonymous account received picks';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
  perform set_config('request.jwt.claim.sub','',true);
  perform set_config('request.jwt.claims','{}',true);
  begin
    perform public.arena_top_picks(); raise exception 'Missing identity received picks';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
  reset role;
  set local role anon;
  begin
    perform public.arena_top_picks(); raise exception 'Anon role invoked the RPC';
  exception when insufficient_privilege then null; end;
  reset role;
end $test$;
rollback;
select 'Arena top-picks database checks passed; all fixtures rolled back.' as result;
