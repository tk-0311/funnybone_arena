-- Closed content N/A fixtures run only in disposable Postgres and roll back.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
set local timezone='Pacific/Auckland';
do $test$
declare
  today date := (clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid := gen_random_uuid(); player_id uuid := gen_random_uuid();
  anonymous_id uuid := gen_random_uuid(); missing_id uuid := gen_random_uuid();
  closed_id uuid; unavailable_id uuid; open_id uuid; future_id uuid; draft_id uuid;
  v_attempt_id uuid; caption_ids uuid[]; entry_ids uuid[]; pair_a uuid; pair_b uuid;
  payload jsonb; original_pairs jsonb; original_records jsonb; current_records jsonb;
  n integer;
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use isolated arena_isolated_test'; end if;
  if exists(select 1 from arena_private.rounds where canonical_day between today-3 and today+1) then
    raise exception 'Content N/A fixtures need empty canonical days';
  end if;
  if not has_function_privilege('authenticated','public.arena_set_closed_content_na(uuid,boolean,integer)','execute')
    or has_function_privilege('anon','public.arena_set_closed_content_na(uuid,boolean,integer)','execute')
    or has_function_privilege('anon','arena_private.set_closed_content_na(uuid,boolean,integer)','execute')
    or has_function_privilege('authenticated','arena_private.admin_round_payload(uuid)','execute')
    or has_table_privilege('authenticated','arena_private.rounds','update')
    or (select prosecdef from pg_proc where oid='public.arena_set_closed_content_na(uuid,boolean,integer)'::regprocedure)
    or not (select prosecdef from pg_proc where oid='arena_private.set_closed_content_na(uuid,boolean,integer)'::regprocedure) then
    raise exception 'Content N/A privilege boundary failed';
  end if;
  insert into auth.users(id,is_anonymous) values(admin_id,false),(player_id,false),(anonymous_id,true),(missing_id,false);
  insert into public.profiles(id) values(admin_id),(player_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  select array_agg(id order by id) into caption_ids from (select id from public.captions order by id limit 8) q;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  closed_id:=public.arena_publish_round(today-1,caption_ids);
  unavailable_id:=public.arena_publish_round(today-2,caption_ids);
  open_id:=public.arena_publish_round(today,caption_ids);
  future_id:=public.arena_publish_round(today+1,caption_ids);
  payload:=public.arena_admin_rounds(today-2,today+1);
  if payload#>>'{0,contentIsNA}'<>'false' or payload#>>'{0,contentNAEditable}'<>'true'
    or payload#>>'{1,contentNAEditable}'<>'true' or payload#>>'{2,contentNAEditable}'<>'false'
    or payload#>>'{3,contentNAEditable}'<>'false' then raise exception 'Default/effective content N/A flags are invalid'; end if;
  original_pairs:=payload#>'{1,pairs}';
  begin
    perform public.arena_set_closed_content_na(open_id,true,1); raise exception 'Open Arena changed to N/A';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_CLOSED' then raise; end if; end;
  begin
    perform public.arena_set_closed_content_na(future_id,true,1); raise exception 'Scheduled Arena changed to N/A';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_CLOSED' then raise; end if; end;
  begin
    perform public.arena_set_closed_content_na(closed_id,null,1); raise exception 'Null N/A flag accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_CONTENT_NA' then raise; end if; end;
  begin
    perform public.arena_set_closed_content_na(closed_id,true,0); raise exception 'Stale N/A edit accepted';
  exception when serialization_failure then if sqlerrm<>'ARENA_CONFLICT' then raise; end if; end;
  begin
    perform public.arena_set_closed_content_na(gen_random_uuid(),true,1); raise exception 'Missing Arena accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  reset role;
  update arena_private.rounds set status='unavailable' where id=unavailable_id;
  insert into arena_private.rounds(canonical_day,opens_at,closes_at,created_by)
    values(today-3,(today-3)::timestamp at time zone 'America/New_York',(today-2)::timestamp at time zone 'America/New_York',admin_id)
    returning id into draft_id;
  -- Even a hypothetical pre-set flag cannot turn open content into N/A.
  update arena_private.rounds set closed_content_na=true where id=future_id;
  set local role authenticated;
  payload:=public.arena_admin_rounds(today+1,today+1);
  if payload#>>'{0,contentIsNA}'<>'false' then raise exception 'Scheduled content N/A became effective'; end if;
  begin
    perform public.arena_set_closed_content_na(draft_id,true,1); raise exception 'Draft Arena accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  reset role;
  update arena_private.rounds set closed_content_na=false where id=future_id;

  -- Snapshot all original content, references and a real closed completion.
  select array_agg(id order by slot) into entry_ids from arena_private.entries where round_id=closed_id;
  insert into arena_private.attempts(round_id,profile_id,flips,started_at,completed_at,champion_entry_id)
    values(closed_id,player_id,array_fill(false,array[7]),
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
  perform public.arena_day_recap(today-1);
  reset role;
  select jsonb_build_object('round',to_jsonb(r)-'revision'-'closed_content_na',
    'entries',(select jsonb_agg(to_jsonb(e) order by slot) from arena_private.entries e where round_id=closed_id),
    'attempts',(select jsonb_agg(to_jsonb(a) order by id) from arena_private.attempts a where round_id=closed_id),
    'choices',(select jsonb_agg(to_jsonb(c) order by position) from arena_private.choices c where attempt_id=v_attempt_id),
    'snapshots',(select jsonb_agg(to_jsonb(s) order by round_id) from arena_private.result_snapshots s where round_id=closed_id))
    into original_records from arena_private.rounds r where r.id=closed_id;
  set local role authenticated;
  payload:=public.arena_set_closed_content_na(closed_id,true,1);
  if payload->>'contentIsNA'<>'true' or payload->>'contentNAEditable'<>'true'
    or payload->>'revision'<>'2' or payload->>'id'<>closed_id::text or payload->'pairs'<>original_pairs then
    raise exception 'Closed Arena N/A edit altered snapshots or failed: %',payload;
  end if;
  payload:=public.arena_admin_rounds(today-1,today-1);
  if payload#>>'{0,contentIsNA}'<>'true' or payload#>'{0,pairs}'<>original_pairs then
    raise exception 'Closed N/A state did not persist in admin list'; end if;
  begin
    perform public.arena_set_round_visibility(closed_id,false,1); raise exception 'Visibility bypassed N/A revision';
  exception when serialization_failure then if sqlerrm<>'ARENA_CONFLICT' then raise; end if; end;
  payload:=public.arena_set_closed_content_na(closed_id,false,2);
  if payload->>'contentIsNA'<>'false' or payload->>'revision'<>'3' or payload->'pairs'<>original_pairs then
    raise exception 'Restoring closed content failed'; end if;
  payload:=public.arena_set_closed_content_na(unavailable_id,true,1);
  if payload->>'status'<>'unavailable' or payload->>'contentIsNA'<>'true'
    or payload->>'contentNAEditable'<>'true' then raise exception 'Unavailable closed Arena cannot use N/A'; end if;
  perform public.arena_set_closed_content_na(unavailable_id,false,2);
  reset role;
  select jsonb_build_object('round',to_jsonb(r)-'revision'-'closed_content_na',
    'entries',(select jsonb_agg(to_jsonb(e) order by slot) from arena_private.entries e where round_id=closed_id),
    'attempts',(select jsonb_agg(to_jsonb(a) order by id) from arena_private.attempts a where round_id=closed_id),
    'choices',(select jsonb_agg(to_jsonb(c) order by position) from arena_private.choices c where attempt_id=v_attempt_id),
    'snapshots',(select jsonb_agg(to_jsonb(s) order by round_id) from arena_private.result_snapshots s where round_id=closed_id))
    into current_records from arena_private.rounds r where r.id=closed_id;
  if current_records is distinct from original_records then
    raise exception 'Content N/A changed original IDs, content, sources, votes or result snapshots'; end if;
  if (select revision from arena_private.rounds where id=open_id)<>1
    or (select revision from arena_private.rounds where id=future_id)<>1 then raise exception 'Rejected N/A edit changed revision'; end if;

  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_set_closed_content_na(closed_id,true,3); raise exception 'Player changed closed content';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  reset role;
  for n in 1..3 loop
    perform set_config('request.jwt.claim.sub',case n when 1 then anonymous_id::text when 2 then missing_id::text else '' end,true);
    set local role authenticated;
    begin
      perform public.arena_set_closed_content_na(closed_id,true,3); raise exception 'Unverified identity changed closed content';
    exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
    reset role;
  end loop;
  update public.profiles set is_superadmin=false where id=admin_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_set_closed_content_na(closed_id,true,3); raise exception 'Revoked superadmin changed content';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  reset role;
  raise notice 'Closed Arena content N/A checks passed: authorization, closure, conflicts, restore and original data preservation';
end $test$;
rollback;
