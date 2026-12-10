-- Per-card display edits: isolated compatibility database only; fixtures rollback.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
create function pg_temp.arena_original_records(p_round uuid) returns jsonb
language sql security invoker set search_path='' as $$
  select jsonb_build_object('round',to_jsonb(r)-'revision'-'closed_content_na'-'visible_when_closed',
    'entries',(select jsonb_agg(to_jsonb(e)-'is_visible' order by slot) from arena_private.entries e where e.round_id=r.id),
    'attempts',(select jsonb_agg(to_jsonb(a) order by id) from arena_private.attempts a where a.round_id=r.id),
    'choices',(select jsonb_agg(to_jsonb(c) order by c.attempt_id,c.position) from arena_private.choices c
      join arena_private.attempts a on a.id=c.attempt_id where a.round_id=r.id),
    'snapshots',(select jsonb_agg(to_jsonb(s) order by round_id) from arena_private.result_snapshots s where s.round_id=r.id))
  from arena_private.rounds r where r.id=p_round
$$;
do $test$
declare
  today date := (clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid := gen_random_uuid(); player_id uuid := gen_random_uuid();
  anonymous_id uuid := gen_random_uuid(); missing_id uuid := gen_random_uuid();
  closed_id uuid; unavailable_id uuid; reduced_id uuid; empty_id uuid; open_id uuid; future_id uuid; draft_id uuid;
  v_attempt_id uuid; caption_ids uuid[]; alternate_ids uuid[]; entry_ids uuid[];
  payload jsonb; cards jsonb; original_pairs jsonb; original_data jsonb; before_error jsonb;
  invalid_batch jsonb; v_revision integer; n integer; pair_a uuid; pair_b uuid;
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use isolated arena_isolated_test'; end if;
  if exists(select 1 from arena_private.rounds where canonical_day between today-5 and today+1) then
    raise exception 'Closed card fixtures need empty canonical days';
  end if;
  if not has_function_privilege('authenticated','public.arena_update_closed_cards(uuid,jsonb,boolean,integer)','execute')
    or has_function_privilege('anon','public.arena_update_closed_cards(uuid,jsonb,boolean,integer)','execute')
    or has_function_privilege('anon','arena_private.update_closed_cards(uuid,jsonb,boolean,integer)','execute')
    or has_table_privilege('authenticated','arena_private.entries','update')
    or (select prosecdef from pg_proc where oid='public.arena_update_closed_cards(uuid,jsonb,boolean,integer)'::regprocedure)
    or not (select prosecdef from pg_proc where oid='arena_private.update_closed_cards(uuid,jsonb,boolean,integer)'::regprocedure) then
    raise exception 'Closed card privilege boundary failed';
  end if;
  insert into auth.users(id,is_anonymous) values(admin_id,false),(player_id,false),(anonymous_id,true),(missing_id,false);
  insert into public.profiles(id) values(admin_id),(player_id),(anonymous_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  select array_agg(id order by id) into caption_ids from (select id from public.captions order by id limit 8) q;
  select array_agg(id order by id) into alternate_ids from (select id from public.captions order by id offset 8 limit 8) q;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  closed_id:=public.arena_publish_round(today-1,caption_ids);
  unavailable_id:=public.arena_publish_round(today-2,caption_ids);
  reduced_id:=public.arena_publish_round(today-3,alternate_ids);
  open_id:=public.arena_publish_round(today,caption_ids);
  future_id:=public.arena_publish_round(today+1,caption_ids);
  payload:=public.arena_admin_rounds(today-1,today-1)->0;
  if payload->>'cardVisibilityEditable'<>'true' or jsonb_array_length(payload->'cards')<>8
    or exists(select 1 from jsonb_array_elements(payload->'cards') card where card->>'visible'<>'true') then
    raise exception 'Default closed card payload invalid'; end if;
  original_pairs:=payload->'pairs';
  select jsonb_agg(jsonb_build_object('entryId',card->>'entryId','visible',true) order by (card->>'slot')::integer)
    into cards from jsonb_array_elements(payload->'cards') card;
  begin
    perform public.arena_update_closed_cards(closed_id,cards,true,0); raise exception 'Stale closed card batch accepted';
  exception when serialization_failure then if sqlerrm<>'ARENA_CONFLICT' then raise; end if; end;
  begin
    perform public.arena_update_closed_cards(closed_id,cards,null,1); raise exception 'Null round visibility accepted';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_VISIBILITY' then raise; end if; end;
  for invalid_batch in select value from (values
    (null::jsonb),('{}'::jsonb),('null'::jsonb),('[]'::jsonb),
    (cards-0), (cards||jsonb_build_array(cards->0)),
    (jsonb_set(cards,'{1,entryId}',cards#>'{0,entryId}')),
    (jsonb_set(cards,'{0,entryId}',to_jsonb(gen_random_uuid()::text))),
    (jsonb_set(cards,'{0,entryId}','"not-a-uuid"')),
    (jsonb_set(cards,'{0,visible}','"false"')),
    (jsonb_set(cards,'{0,visible}','null')),
    (jsonb_set(cards,'{0,unexpected}','true'))
  ) bad(value) loop
    begin
      perform public.arena_update_closed_cards(closed_id,invalid_batch,false,1); raise exception 'Invalid closed card batch accepted';
    exception when invalid_parameter_value then if sqlerrm<>'ARENA_INVALID_CARDS' then raise; end if; end;
  end loop;
  payload:=public.arena_admin_rounds(today-1,today-1)->0;
  if payload->>'revision'<>'1' or payload->>'visibleWhenClosed'<>'true'
    or exists(select 1 from jsonb_array_elements(payload->'cards') card where card->>'visible'<>'true') then
    raise exception 'Rejected batch partially changed flags'; end if;
  payload:=public.arena_admin_rounds(today,today)->0;
  select jsonb_agg(jsonb_build_object('entryId',card->>'entryId','visible',false)) into invalid_batch
    from jsonb_array_elements(payload->'cards') card;
  begin
    perform public.arena_update_closed_cards(open_id,invalid_batch,false,1); raise exception 'Open cards edited';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_CLOSED' then raise; end if; end;
  payload:=public.arena_admin_rounds(today+1,today+1)->0;
  select jsonb_agg(jsonb_build_object('entryId',card->>'entryId','visible',false)) into invalid_batch
    from jsonb_array_elements(payload->'cards') card;
  begin
    perform public.arena_update_closed_cards(future_id,invalid_batch,false,1); raise exception 'Scheduled cards edited';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_CLOSED' then raise; end if; end;
  reset role;
  update arena_private.rounds set status='unavailable' where id=unavailable_id;
  insert into arena_private.rounds(canonical_day,opens_at,closes_at,created_by,status)
    values(today-4,(today-4)::timestamp at time zone 'America/New_York',(today-3)::timestamp at time zone 'America/New_York',admin_id,'unavailable')
    returning id into empty_id;
  insert into arena_private.rounds(canonical_day,opens_at,closes_at,created_by)
    values(today-5,(today-5)::timestamp at time zone 'America/New_York',(today-4)::timestamp at time zone 'America/New_York',admin_id)
    returning id into draft_id;
  set local role authenticated;
  begin
    perform public.arena_update_closed_cards(draft_id,'[]',false,1); raise exception 'Draft cards edited';
  exception when invalid_parameter_value then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  reset role;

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
  original_data:=pg_temp.arena_original_records(closed_id);
  set local role authenticated;
  cards:=jsonb_set(cards,'{0,visible}','false');
  payload:=public.arena_update_closed_cards(closed_id,cards,true,1);
  v_revision:=(payload->>'revision')::integer;
  if payload#>>'{cards,0,visible}'<>'false' or payload#>>'{cards,1,visible}'<>'true'
    or payload->>'contentIsNA'<>'false' or payload->'pairs'<>original_pairs then raise exception 'Per-card save changed same-image neighbor or original pairs'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  payload:=public.arena_get_state(closed_id);
  if payload#>>'{entries,0,visible}'<>'false' or payload#>>'{entries,1,visible}'<>'true'
    or payload#>>'{entries,0,id}'<>entry_ids[1]::text or payload#>>'{community,total}'<>'1'
    or payload#>>'{attempt,championEntryId}'<>entry_ids[1]::text then raise exception 'Per-card state visibility or saved result invalid'; end if;
  if public.arena_start_round(closed_id)#>>'{entries,0,visible}'<>'false'
    or public.arena_submit_choice(closed_id,1,entry_ids[1])#>>'{entries,0,visible}'<>'false' then
    raise exception 'Saved start/pick bypass omitted per-card visibility'; end if;
  payload:=public.arena_day_recap(today-1);
  if payload#>>'{entries,0,visible}'<>'false' or payload#>>'{ownChampion,visible}'<>'false'
    or payload->>'total'<>'1' or payload#>>'{entries,0,count}'<>'1' then raise exception 'Hidden champion changed recap counts or visibility'; end if;
  payload:=public.arena_top_picks();
  if payload#>>'{entries,0,visible}'<>'false' or payload#>>'{entries,0,entryId}'<>entry_ids[1]::text
    or payload->>'total'<>'1' then raise exception 'Top picks lost hidden champion identity/count'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  payload:=public.arena_admin_metrics(today-1,today-1,closed_id);
  if payload#>>'{selectedRound,entries,0,visible}'<>'false'
    or payload#>>'{selectedRound,entries,1,visible}'<>'true'
    or payload#>>'{selectedRound,completed}'<>'1' or payload#>>'{summary,comparisons}'<>'7' then
    raise exception 'Admin metrics lost independent card visibility/counts'; end if;
  -- One save atomically edits a different card and the closed Arena visibility.
  cards:=jsonb_set(jsonb_set(cards,'{0,visible}','true'),'{1,visible}','false');
  payload:=public.arena_update_closed_cards(closed_id,cards,false,v_revision);
  v_revision:=(payload->>'revision')::integer;
  if payload->>'visibleWhenClosed'<>'false' or payload#>>'{cards,0,visible}'<>'true'
    or payload#>>'{cards,1,visible}'<>'false' then raise exception 'Batch round/card visibility did not save atomically'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_get_state(closed_id); raise exception 'Hidden round became visible from card edits';
  exception when raise_exception then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  reset role;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  payload:=public.arena_update_closed_cards(closed_id,cards,true,v_revision);
  v_revision:=(payload->>'revision')::integer;
  perform public.arena_set_closed_content_na(closed_id,true,v_revision);
  v_revision:=v_revision+1;
  payload:=public.arena_admin_rounds(today-1,today-1)->0;
  if exists(select 1 from jsonb_array_elements(payload->'cards') card where card->>'visible'<>'false') then
    raise exception 'Legacy global mask not reflected in editable card state'; end if;
  select jsonb_agg(jsonb_build_object('entryId',card->>'entryId','visible',false) order by (card->>'slot')::integer)
    into cards from jsonb_array_elements(payload->'cards') card;
  payload:=public.arena_update_closed_cards(closed_id,cards,true,v_revision);
  v_revision:=(payload->>'revision')::integer;
  if payload->>'contentIsNA'<>'false' or exists(select 1 from jsonb_array_elements(payload->'cards') card where card->>'visible'<>'false') then
    raise exception 'Legacy mask conversion restored hidden cards'; end if;
  cards:=jsonb_set(cards,'{0,visible}','true');
  payload:=public.arena_update_closed_cards(closed_id,cards,true,v_revision);
  v_revision:=(payload->>'revision')::integer;
  if payload#>>'{cards,0,visible}'<>'true' or payload#>>'{cards,1,visible}'<>'false' then raise exception 'Individual restore failed'; end if;
  reset role;
  if pg_temp.arena_original_records(closed_id) is distinct from original_data then
    raise exception 'Card edits changed original IDs, content, sources, picks or result snapshots'; end if;

  -- Closed unavailable rounds retain raw cards; cascaded/empty entry sets remain editable.
  set local role authenticated;
  payload:=public.arena_admin_rounds(today-2,today-2)->0;
  if payload->>'cardVisibilityEditable'<>'true' or jsonb_array_length(payload->'cards')<>8 then
    raise exception 'Unavailable closed card snapshots were omitted'; end if;
  select jsonb_agg(jsonb_build_object('entryId',card->>'entryId','visible',false)) into cards from jsonb_array_elements(payload->'cards') card;
  payload:=public.arena_update_closed_cards(unavailable_id,cards,true,1);
  if payload->>'status'<>'unavailable' or payload#>>'{cards,0,visible}'<>'false' then raise exception 'Unavailable card edit failed'; end if;
  reset role;
  delete from public.captions where id=alternate_ids[1];
  set local role authenticated;
  payload:=public.arena_admin_rounds(today-3,today-3)->0;
  if jsonb_array_length(payload->'cards')<>7 then raise exception 'Cascade fixture did not remove one card'; end if;
  select jsonb_agg(jsonb_build_object('entryId',card->>'entryId','visible',true)) into cards from jsonb_array_elements(payload->'cards') card;
  payload:=public.arena_update_closed_cards(reduced_id,cards,true,1);
  if jsonb_array_length(payload->'cards')<>7 then raise exception 'Reduced exact card set could not save'; end if;
  payload:=public.arena_update_closed_cards(empty_id,'[]',false,1);
  if payload->'cards'<>'[]'::jsonb or payload->>'visibleWhenClosed'<>'false' then raise exception 'Empty exact card set could not save'; end if;
  reset role;

  -- Pre-set stored flags never hide an open card on any result surface.
  update arena_private.entries set is_visible=false where round_id=open_id;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  payload:=public.arena_get_state(null);
  if exists(select 1 from jsonb_array_elements(payload->'entries') entry where entry->>'visible'<>'true') then raise exception 'Open state card hidden'; end if;
  payload:=public.arena_day_recap(today);
  if exists(select 1 from jsonb_array_elements(payload->'entries') entry where entry->>'visible'<>'true') then raise exception 'Open recap card hidden'; end if;
  begin
    perform public.arena_update_closed_cards(closed_id,'[]',true,v_revision); raise exception 'Player edited card flags';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  reset role;
  for n in 1..3 loop
    perform set_config('request.jwt.claim.sub',case n when 1 then anonymous_id::text when 2 then missing_id::text else '' end,true);
    set local role authenticated;
    begin
      perform public.arena_update_closed_cards(closed_id,'[]',true,v_revision); raise exception 'Unverified caller edited cards';
    exception when insufficient_privilege then if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if; end;
    reset role;
  end loop;
  update public.profiles set is_superadmin=false where id=admin_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_update_closed_cards(closed_id,'[]',true,v_revision); raise exception 'Revoked superadmin edited cards';
  exception when insufficient_privilege then if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if; end;
  reset role;
  raise notice 'Closed card batch checks passed: exact membership, authorization, atomic flags, independent displays, restore and original-data preservation';
end $test$;
rollback;
