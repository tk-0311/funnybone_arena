-- Shared closed-content display flags: disposable fixtures, all changes rollback.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
set local timezone='Pacific/Auckland';
create function pg_temp.arena_without_card_flags(p_payload jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v_payload jsonb := p_payload;
begin
  -- Compare original content/counts independently of the new per-card display flag.
  if jsonb_typeof(v_payload->'entries')='array' then
    v_payload:=jsonb_set(v_payload,'{entries}',coalesce((select jsonb_agg(entry-'visible')
      from jsonb_array_elements(v_payload->'entries') entry),'[]'::jsonb));
  end if;
  if jsonb_typeof(v_payload->'ownChampion')='object' then
    v_payload:=jsonb_set(v_payload,'{ownChampion}',(v_payload->'ownChampion')-'visible');
  end if;
  if jsonb_typeof(v_payload#>'{selectedRound,entries}')='array' then
    v_payload:=jsonb_set(v_payload,'{selectedRound,entries}',coalesce((select jsonb_agg(entry-'visible')
      from jsonb_array_elements(v_payload#>'{selectedRound,entries}') entry),'[]'::jsonb));
  end if;
  return v_payload;
end $$;
do $test$
declare
  today date := (clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid := gen_random_uuid(); player_id uuid := gen_random_uuid();
  caption_ids uuid[]; entry_ids uuid[]; current_entry_ids uuid[];
  closed_id uuid; unavailable_id uuid; open_id uuid; v_attempt_id uuid;
  pair_a uuid; pair_b uuid; payload jsonb; original_state jsonb; original_recap jsonb; original_top jsonb;
  original_records jsonb; current_records jsonb; original_metrics jsonb; n integer;
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use isolated arena_isolated_test'; end if;
  if exists(select 1 from arena_private.rounds where canonical_day between today-2 and today) then
    raise exception 'Shared N/A fixtures need empty canonical days';
  end if;
  insert into auth.users(id,is_anonymous) values(admin_id,false),(player_id,false);
  insert into public.profiles(id) values(admin_id),(player_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  select array_agg(id order by id) into caption_ids from (select id from public.captions order by id limit 8) q;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  unavailable_id:=public.arena_publish_round(today-2,caption_ids);
  closed_id:=public.arena_publish_round(today-1,caption_ids);
  open_id:=public.arena_publish_round(today,caption_ids);
  reset role;
  select array_agg(id order by slot) into entry_ids from arena_private.entries where round_id=closed_id;
  select array_agg(id order by slot) into current_entry_ids from arena_private.entries where round_id=open_id;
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
  update arena_private.rounds set status='unavailable' where id=unavailable_id;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  original_state:=public.arena_get_state(closed_id);
  original_recap:=public.arena_day_recap(today-1);
  original_top:=public.arena_top_picks();
  perform public.arena_day_recap(today-2);
  if original_state->>'contentIsNA'<>'false' or original_recap->>'contentIsNA'<>'false'
    or original_top->>'contentIsNA'<>'false' then raise exception 'Default participant N/A flag invalid'; end if;
  reset role;
  select jsonb_build_object('round',to_jsonb(r)-'revision'-'closed_content_na',
    'entries',(select jsonb_agg(to_jsonb(e) order by slot) from arena_private.entries e where round_id=closed_id),
    'attempts',(select jsonb_agg(to_jsonb(a) order by id) from arena_private.attempts a where round_id=closed_id),
    'choices',(select jsonb_agg(to_jsonb(c) order by position) from arena_private.choices c where attempt_id=v_attempt_id),
    'snapshots',(select jsonb_agg(to_jsonb(s) order by round_id) from arena_private.result_snapshots s where round_id=closed_id))
    into original_records from arena_private.rounds r where r.id=closed_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  original_metrics:=public.arena_admin_metrics(today-2,today,closed_id);
  if original_metrics#>>'{selectedRound,contentIsNA}'<>'false' then raise exception 'Default admin metrics N/A flag invalid'; end if;
  perform public.arena_set_closed_content_na(closed_id,true,1);
  payload:=public.arena_admin_metrics(today-2,today,closed_id);
  if payload#>>'{selectedRound,contentIsNA}'<>'true'
    or pg_temp.arena_without_card_flags(jsonb_set(payload,'{selectedRound,contentIsNA}','false')-'generatedAt')
    is distinct from pg_temp.arena_without_card_flags(original_metrics-'generatedAt') then
    raise exception 'Admin metrics N/A changed counts or raw entries'; end if;
  perform public.arena_set_closed_content_na(unavailable_id,true,1);
  payload:=public.arena_admin_metrics(today-2,today,unavailable_id);
  if payload#>>'{selectedRound,contentIsNA}'<>'true' or payload#>>'{selectedRound,status}'<>'unavailable' then
    raise exception 'Unavailable admin metrics N/A flag missing'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  payload:=public.arena_get_state(closed_id);
  if payload->>'contentIsNA'<>'true' or pg_temp.arena_without_card_flags(payload-'contentIsNA'-'serverNow'-'community')
    is distinct from pg_temp.arena_without_card_flags(original_state-'contentIsNA'-'serverNow'-'community')
    or (payload->'community')-'updatedAt' is distinct from (original_state->'community')-'updatedAt' then
    raise exception 'Closed state flag missing or original bracket/results changed'; end if;
  if exists(select 1 from jsonb_array_elements(payload->'entries') entry where entry->>'visible'<>'false') then
    raise exception 'Legacy global mask did not hide each closed card'; end if;
  payload:=public.arena_start_round(closed_id);
  if payload->>'contentIsNA'<>'true' then raise exception 'Saved start bypass omitted N/A flag'; end if;
  payload:=public.arena_submit_choice(closed_id,1,entry_ids[1]);
  if payload->>'contentIsNA'<>'true' then raise exception 'Idempotent choice bypass omitted N/A flag'; end if;
  payload:=public.arena_day_recap(today-1);
  if payload->>'contentIsNA'<>'true' or pg_temp.arena_without_card_flags(payload-'contentIsNA'-'serverNow')
    is distinct from pg_temp.arena_without_card_flags(original_recap-'contentIsNA'-'serverNow') then raise exception 'Recap N/A altered counts, content or own champion'; end if;
  payload:=public.arena_top_picks();
  if payload->>'contentIsNA'<>'true' or pg_temp.arena_without_card_flags(payload-'contentIsNA'-'serverNow')
    is distinct from pg_temp.arena_without_card_flags(original_top-'contentIsNA'-'serverNow') then raise exception 'Top picks N/A altered original results'; end if;
  payload:=public.arena_get_state(unavailable_id);
  if payload->>'contentIsNA'<>'true' or payload#>>'{round,status}'<>'unavailable'
    or payload->'entries'<>'[]'::jsonb then raise exception 'Unavailable closed state flag missing'; end if;
  payload:=public.arena_day_recap(today-2);
  if payload->>'contentIsNA'<>'true' or payload->>'status'<>'unavailable'
    or payload->'entries'<>'[]'::jsonb then raise exception 'Unavailable closed recap flag missing'; end if;
  reset role;
  update arena_private.rounds set status='unavailable' where id=closed_id;
  set local role authenticated;
  payload:=public.arena_top_picks();
  if payload->>'contentIsNA'<>'true' or payload->>'status'<>'unavailable' then raise exception 'Unavailable top picks flag missing'; end if;
  reset role;
  update arena_private.rounds set status='published' where id=closed_id;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  perform public.arena_set_round_visibility(closed_id,false,2);
  reset role;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  begin
    perform public.arena_get_state(closed_id); raise exception 'N/A bypassed hidden direct round';
  exception when raise_exception then if sqlerrm<>'ARENA_ROUND_NOT_FOUND' then raise; end if; end;
  payload:=public.arena_day_recap(today-1);
  if payload->>'contentIsNA'<>'false' or payload->'roundId'<>'null'::jsonb then raise exception 'Hidden recap has effective N/A'; end if;
  payload:=public.arena_top_picks();
  if payload->>'contentIsNA'<>'false' or payload->'roundId'<>'null'::jsonb then raise exception 'Hidden top picks has effective N/A'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  perform public.arena_set_round_visibility(closed_id,true,3);
  perform public.arena_set_closed_content_na(closed_id,false,4);
  payload:=public.arena_admin_metrics(today-2,today,closed_id);
  if payload#>>'{selectedRound,contentIsNA}'<>'false'
    or payload-'generatedAt' is distinct from original_metrics-'generatedAt' then raise exception 'Restored admin metrics differ'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub',player_id::text,true);
  set local role authenticated;
  payload:=public.arena_day_recap(today-1);
  if payload->>'contentIsNA'<>'false' or payload->'entries' is distinct from original_recap->'entries'
    or payload->'ownChampion' is distinct from original_recap->'ownChampion' then raise exception 'Restored player content differs'; end if;
  reset role;
  select jsonb_build_object('round',to_jsonb(r)-'revision'-'closed_content_na',
    'entries',(select jsonb_agg(to_jsonb(e) order by slot) from arena_private.entries e where round_id=closed_id),
    'attempts',(select jsonb_agg(to_jsonb(a) order by id) from arena_private.attempts a where round_id=closed_id),
    'choices',(select jsonb_agg(to_jsonb(c) order by position) from arena_private.choices c where attempt_id=v_attempt_id),
    'snapshots',(select jsonb_agg(to_jsonb(s) order by round_id) from arena_private.result_snapshots s where round_id=closed_id))
    into current_records from arena_private.rounds r where r.id=closed_id;
  if current_records is distinct from original_records then raise exception 'Shared N/A changed original data'; end if;

  -- A hypothetical preset flag on an open round is ineffective in every surface.
  update arena_private.rounds set closed_content_na=true where id=open_id;
  set local role authenticated;
  payload:=public.arena_get_state(null);
  if payload->>'contentIsNA'<>'false' or payload#>>'{round,status}'<>'open' then raise exception 'Open state exposed effective N/A'; end if;
  payload:=public.arena_day_recap(today);
  if payload->>'contentIsNA'<>'false' then raise exception 'Open recap exposed effective N/A'; end if;
  perform public.arena_start_round(open_id);
  for n in 1..7 loop
    pair_a:=case when n<=4 then current_entry_ids[(n-1)*2+1] when n=6 then current_entry_ids[5] else current_entry_ids[1] end;
    payload:=public.arena_submit_choice(open_id,n,pair_a,false);
  end loop;
  payload:=public.arena_top_picks();
  if payload->>'period'<>'today' or payload->>'contentIsNA'<>'false' or payload->>'total'<>'1' then raise exception 'Open completed top picks exposed effective N/A'; end if;
  reset role;
  raise notice 'Player closed-content N/A checks passed: shared flag, raw result preservation, inherited endpoints, visibility and open gating';
end $test$;
rollback;
