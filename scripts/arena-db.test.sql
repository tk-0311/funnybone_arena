-- Run against the selected development database after the Arena migration.
-- All fixture accounts, content, choices, and changes are rolled back.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';
do $test$
declare
  u1 uuid:=gen_random_uuid(); u2 uuid:=gen_random_uuid(); ua uuid:=gen_random_uuid();
  fixture_images uuid[]:='{}'; fixture_captions uuid[]:='{}'; image uuid; caption uuid;
  day date:=(clock_timestamp() at time zone 'America/New_York')::date;
  round_id uuid; s jsonb; restored jsonb; candidate uuid; other uuid; second_first uuid;
  first_pick uuid; attempt_id uuid; n integer; j integer; before_votes bigint; before_likes bigint;
begin
  if exists(select 1 from arena_private.rounds where canonical_day=day) then
    raise exception 'Run this fixture test before publishing today, or in an isolated database';
  end if;
  if not has_function_privilege('authenticated','public.arena_get_state(uuid)','execute')
    or has_function_privilege('anon','public.arena_get_state(uuid)','execute')
    or has_function_privilege('authenticated','arena_private.require_superadmin()','execute')
    or has_function_privilege('anon','arena_private.require_superadmin()','execute')
    or to_regprocedure('arena_private.require_maintainer()') is not null
    or to_regclass('arena_private.maintainers') is not null then
    raise exception 'Arena privilege boundary failed';
  end if;
  -- New random identities are visible only within this transaction.
  insert into auth.users(id,email,is_anonymous) values
    (u1,u1::text||'@arena-test.invalid',false),(u2,u2::text||'@arena-test.invalid',false),
    (ua,ua::text||'@arena-test.invalid',true);
  -- Supabase's existing signup trigger supplies profiles on the hosted project.
  insert into public.profiles(id,created_by_user_id,modified_by_user_id)
    values(u1,u1,u1),(u2,u2,u2),(ua,ua,ua) on conflict(id) do nothing;
  update public.profiles set is_superadmin=(id in (u1,ua)) where id in (u1,u2,ua);
  for n in 1..4 loop
    image:=gen_random_uuid(); fixture_images:=array_append(fixture_images,image);
    insert into public.images(id,url,image_description,is_public,is_common_use)
      values(image,'https://example.test/arena-'||image||'.jpg','Arena database fixture',true,true);
    for j in 1..2 loop
      caption:=gen_random_uuid(); fixture_captions:=array_append(fixture_captions,caption);
      insert into public.captions(id,image_id,content,is_public)
        values(caption,image,'Arena fixture '||n||' caption '||j,true);
    end loop;
  end loop;
  select count(*) into before_votes from public.caption_votes;
  select sum(like_count) into before_likes from public.captions;

  perform set_config('request.jwt.claim.sub',u2::text,true);
  -- User-controlled metadata cannot grant Arena management access.
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u2,'user_metadata',jsonb_build_object('is_superadmin',true))::text,true);
  set local role authenticated;
  begin
    update public.profiles set is_superadmin=true where id=u2;
    raise exception 'User granted themselves superadmin via profile update';
  exception when insufficient_privilege then
    if sqlerrm<>'SUPERADMIN_FLAG_WRITE_FORBIDDEN' then raise; end if;
  end;
  begin
    insert into public.profiles(id,is_superadmin) values(u2,true);
    raise exception 'User granted themselves superadmin via profile insert';
  exception when insufficient_privilege then
    if sqlerrm<>'SUPERADMIN_FLAG_WRITE_FORBIDDEN' then raise; end if;
  end;
  update public.profiles set modified_by_user_id=u2 where id=u2;
  begin
    perform public.arena_publish_round(day,fixture_captions);
    raise exception 'Non-superadmin published a round';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  begin
    perform public.arena_content_candidates();
    raise exception 'Non-superadmin read the content queue';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  begin
    perform public.arena_export_preferences();
    raise exception 'Non-superadmin exported preferences';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  begin
    perform count(*) from arena_private.attempts;
    raise exception 'Raw attempts are readable';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub',ua::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',ua)::text,true);
  begin
    perform public.arena_content_candidates();
    raise exception 'Anonymous superadmin read the content queue';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if;
  end;
  begin
    perform public.arena_get_state();
    raise exception 'Anonymous sign-in was accepted';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub','',true);
  perform set_config('request.jwt.claims','{}',true);
  begin
    perform public.arena_content_candidates();
    raise exception 'Missing identity read the content queue';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if;
  end;
  begin
    perform public.arena_get_state();
    raise exception 'Missing identity was accepted';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_AUTH_REQUIRED' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub',u1::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u1)::text,true);
  perform public.arena_content_candidates();
  round_id:=public.arena_publish_round(day,fixture_captions);
  begin
    perform public.arena_publish_round(day,fixture_captions);
    raise exception 'Duplicate canonical day was accepted';
  exception when unique_violation then null;
  end;
  s:=public.arena_get_state(round_id);
  if s->'community'<>'null'::jsonb or s->'attempt'<>'null'::jsonb then raise exception 'Results leaked before start'; end if;
  s:=public.arena_start_round(round_id); restored:=public.arena_start_round(round_id);
  if s->'attempt'<>restored->'attempt' then raise exception 'Start is not idempotent'; end if;
  attempt_id:=(s#>>'{attempt,id}')::uuid;
  first_pick:=(s#>>'{entries,0,id}')::uuid;
  begin
    perform public.arena_submit_choice(round_id,2,first_pick);
    raise exception 'Out-of-order pick accepted';
  exception when raise_exception then if sqlerrm<>'ARENA_OUT_OF_ORDER' then raise; end if; end;
  begin
    perform public.arena_submit_choice(round_id,1,(s#>>'{entries,7,id}')::uuid);
    raise exception 'Unencountered entry accepted';
  exception when raise_exception then if sqlerrm<>'ARENA_INVALID_SELECTION' then raise; end if; end;
  for n in 1..7 loop
    candidate:=case when n<=4 then (s#>>array['entries',((n-1)*2)::text,'id'])::uuid
      when n=5 then (s#>>'{attempt,choices,0,selectedEntryId}')::uuid
      when n=6 then (s#>>'{attempt,choices,2,selectedEntryId}')::uuid
      else (s#>>'{attempt,choices,4,selectedEntryId}')::uuid end;
    s:=public.arena_submit_choice(round_id,n,candidate);
    restored:=public.arena_submit_choice(round_id,n,candidate);
    if s->'attempt'<>restored->'attempt' or jsonb_array_length(s#>'{attempt,choices}')<>n then
      raise exception 'Submission retry changed the saved result';
    end if;
    if n<7 and s->'community'<>'null'::jsonb then raise exception 'Early aggregate leak'; end if;
  end loop;
  if (s#>>'{community,total}')::int<>1 or (s#>>'{attempt,championEntryId}')::uuid<>first_pick
    or (select sum((x->>'count')::int) from jsonb_array_elements(s#>'{community,entries}') x)<>1 then
    raise exception 'Champion or completed denominator is incorrect';
  end if;
  other:=(s#>>'{entries,1,id}')::uuid;
  begin
    perform public.arena_submit_choice(round_id,1,other);
    raise exception 'Conflicting retry overwrote pick';
  exception when raise_exception then if sqlerrm<>'ARENA_CONFLICT' then raise; end if; end;
  perform public.arena_record_event(round_id,'results_viewed');
  if jsonb_array_length(public.arena_export_preferences(round_id))<>7 then raise exception 'Export invented or lost comparisons'; end if;

  perform set_config('request.jwt.claim.sub',u2::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u2)::text,true);
  restored:=public.arena_get_state(round_id);
  if restored->'attempt'<>'null'::jsonb or restored->'community'<>'null'::jsonb then raise exception 'Other participant state leaked'; end if;
  begin
    perform public.arena_record_event(round_id,'round_completed');
    raise exception 'Client forged completion';
  exception when raise_exception then if sqlerrm<>'ARENA_INVALID_EVENT' then raise; end if; end;
  begin
    perform public.arena_export_preferences(round_id);
    raise exception 'Participant exported research data';
  exception when insufficient_privilege then null; end;
  s:=public.arena_start_round(round_id);
  second_first:=(s#>>'{entries,1,id}')::uuid;
  s:=public.arena_submit_choice(round_id,1,second_first);
  if (s#>>'{attempt,id}')::uuid=attempt_id or s->'community'<>'null'::jsonb then raise exception 'Participant isolation failed'; end if;
  reset role;
  update public.captions set is_public=false where id=fixture_captions[1];
  set local role authenticated;
  s:=public.arena_get_state(round_id);
  if s#>>'{round,status}'<>'unavailable' or jsonb_array_length(s->'entries')<>0 then raise exception 'Withdrawn content exposed'; end if;
  begin
    perform public.arena_submit_choice(round_id,2,other);
    raise exception 'Pick accepted after withdrawal';
  exception when raise_exception then if sqlerrm<>'ARENA_CONTENT_UNAVAILABLE' then raise; end if; end;
  reset role;
  update public.captions set is_public=true where id=fixture_captions[1];
  update public.captions set content=null where id=fixture_captions[1];
  set local role authenticated;
  s:=public.arena_get_state(round_id);
  if s#>>'{round,status}'<>'unavailable' then raise exception 'Null caption silently accepted'; end if;
  reset role;
  update public.captions set content='Arena fixture 1 caption 1' where id=fixture_captions[1];
  update public.images set url=null where id=fixture_images[1];
  set local role authenticated;
  s:=public.arena_get_state(round_id);
  if s#>>'{round,status}'<>'unavailable' then raise exception 'Null image URL silently accepted'; end if;
  reset role;
  update public.images set url='https://example.test/arena-'||id||'.jpg' where id=fixture_images[1];
  update public.images set url=url||'?changed' where id=fixture_images[1];
  set local role authenticated;
  s:=public.arena_get_state(round_id);
  if s#>>'{round,status}'<>'unavailable' then raise exception 'Image replacement silently accepted'; end if;
  reset role;
  update public.images set url=replace(url,'?changed','') where id=fixture_images[1];
  -- An unfinished round closes without awarding completion; accepted retries still work.
  update arena_private.rounds set canonical_day=day-20000,
    opens_at=(day-20000)::timestamp at time zone 'America/New_York',
    closes_at=(day-19999)::timestamp at time zone 'America/New_York' where id=round_id;
  set local role authenticated;
  s:=public.arena_submit_choice(round_id,1,second_first);
  if s#>>'{round,status}'<>'expired' then raise exception 'Closed retry failed'; end if;
  begin
    perform public.arena_submit_choice(round_id,2,other);
    raise exception 'Closed round accepted a new choice';
  exception when raise_exception then if sqlerrm<>'ARENA_ROUND_EXPIRED' then raise; end if; end;
  reset role;
  -- Privilege changes apply to the same JWT without a token refresh.
  update public.profiles set is_superadmin=false where id=u1;
  perform set_config('request.jwt.claim.sub',u1::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u1)::text,true);
  set local role authenticated;
  begin
    perform public.arena_content_candidates();
    raise exception 'Revoked superadmin read the content queue';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  begin
    perform public.arena_publish_round(day+1,fixture_captions);
    raise exception 'Revoked superadmin published a round';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  begin
    perform public.arena_export_preferences();
    raise exception 'Revoked superadmin exported preferences';
  exception when insufficient_privilege then
    if sqlerrm<>'ARENA_SUPERADMIN_REQUIRED' then raise; end if;
  end;
  reset role;
  update public.profiles set is_superadmin=true where id=u2;
  perform set_config('request.jwt.claim.sub',u2::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u2)::text,true);
  set local role authenticated;
  perform public.arena_content_candidates();
  perform public.arena_export_preferences();
  reset role;
  if (select count(*) from public.caption_votes)<>before_votes
    or (select sum(like_count) from public.captions)<>before_likes then raise exception 'Arena changed existing votes'; end if;
  if extract(epoch from ('2026-03-09'::timestamp at time zone 'America/New_York')-('2026-03-08'::timestamp at time zone 'America/New_York'))<>82800
    or extract(epoch from ('2026-11-02'::timestamp at time zone 'America/New_York')-('2026-11-01'::timestamp at time zone 'America/New_York'))<>90000 then raise exception 'DST boundary failed'; end if;
end $test$;
select 'Arena database checks passed (all fixture changes rolled back).' as result;
rollback;
