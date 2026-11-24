-- Deterministic regressions for the history cutoff and eligibility/payload races.
-- The available() override exists only inside this rolled-back test transaction.
begin;
set local statement_timeout='30s';
set local lock_timeout='5s';

create function pg_temp.complete_atomic_fixture(p_round uuid,p_profile uuid,p_slot integer,p_completed timestamptz default null)
returns void language plpgsql as $$
declare
  entries uuid[];quarters uuid[]:='{}';semis uuid[]:='{}';attempt uuid;opens timestamptz;moment timestamptz;
  n integer;a uuid;b uuid;winner uuid;
begin
  select array_agg(e.id order by e.slot) into entries from arena_private.entries e where e.round_id=p_round;
  select r.opens_at,coalesce(p_completed,r.opens_at+interval '1 hour') into opens,moment from arena_private.rounds r where r.id=p_round;
  insert into arena_private.attempts(round_id,profile_id,flips,started_at,completed_at,champion_entry_id)
    values(p_round,p_profile,array_fill(false,array[7]),opens,moment,entries[p_slot]) returning id into attempt;
  for n in 1..7 loop
    if n<=4 then
      a:=entries[(n-1)*2+1];b:=entries[(n-1)*2+2];
      winner:=case when entries[p_slot] in(a,b) then entries[p_slot] else a end;
      quarters:=array_append(quarters,winner);
    elsif n<=6 then
      a:=quarters[(n-5)*2+1];b:=quarters[(n-5)*2+2];
      winner:=case when entries[p_slot] in(a,b) then entries[p_slot] else a end;
      semis:=array_append(semis,winner);
    else a:=semis[1];b:=semis[2];winner:=entries[p_slot];end if;
    insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type,accepted_at)
      values(attempt,n,a,b,winner,case when n<=4 then 'same_image' else 'different_images' end,opens+(moment-opens)*n/8);
  end loop;
end $$;

do $test$
declare
  today date:=(clock_timestamp() at time zone 'America/New_York')::date;
  admin_id uuid:=gen_random_uuid();viewer_id uuid:=gen_random_uuid();future_id uuid:=gen_random_uuid();
  captions uuid[];today_round uuid;yesterday_round uuid;payload jsonb;original_caption text;
  finished timestamptz;future_finished timestamptz;problems text[]:='{}';
begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use isolated arena_isolated_test';end if;
  if exists(select 1 from arena_private.rounds) then raise exception 'Atomic fixtures require empty Arena rounds';end if;
  insert into auth.users(id,email,is_anonymous) values
    (admin_id,admin_id::text||'@atomic-test.invalid',false),
    (viewer_id,viewer_id::text||'@atomic-test.invalid',false),
    (future_id,future_id::text||'@atomic-test.invalid',false);
  insert into public.profiles(id) values(admin_id),(viewer_id),(future_id);
  update public.profiles set is_superadmin=true where id=admin_id;
  select array_agg(id order by id) into captions from(select id from public.captions order by id limit 8)c;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  set local role authenticated;
  today_round:=public.arena_publish_round(today,captions);
  yesterday_round:=public.arena_publish_round(today-1,captions);
  reset role;

  -- The completion is intentionally later than the enclosing DO's statement
  -- timestamp, just as a pre-close pick may commit while a recap waits for its
  -- round lock. The verification invocation must capture its current cutoff.
  perform pg_sleep(0.02);
  finished:=clock_timestamp();
  if finished<=statement_timestamp() then raise exception 'Delayed fixture did not advance clock';end if;
  perform pg_temp.complete_atomic_fixture(today_round,viewer_id,1,finished);
  perform set_config('request.jwt.claim.sub',viewer_id::text,true);
  set local role authenticated;
  payload:=public.arena_day_recap(today);
  if payload->>'status' is distinct from 'ready' or payload->>'ownCompleted' is distinct from 'true'
    or payload->>'total' is distinct from '1' then
    problems:=array_append(problems,'current completion cutoff incorrectly uses enclosing statement start');
  end if;
  reset role;
  -- Keeping the cutoff fresh must not admit fabricated future completion flags.
  select clock_timestamp()+(closes_at-clock_timestamp())/2 into future_finished from arena_private.rounds where id=today_round;
  perform pg_temp.complete_atomic_fixture(today_round,future_id,2,future_finished);
  if exists(select 1 from arena_private.verified_completions(future_id,today_round)) then
    problems:=array_append(problems,'future completion flag admitted');
  end if;

  perform pg_temp.complete_atomic_fixture(yesterday_round,viewer_id,1);
  select caption_text into original_caption from arena_private.entries where round_id=yesterday_round and slot=1;
  perform set_config('arena_test.withdraw_round',yesterday_round::text,true);
  perform set_config('arena_test.withdraw_fired','false',true);
  -- A controlled mutation occurs AFTER eligibility is measured. The old
  -- two-statement implementation serializes the changed private text from its
  -- next snapshot; an atomic query returns only the pre-mutation entry payload.
  execute $definition$
    create or replace function arena_private.available(p_round uuid) returns boolean
    language plpgsql volatile security invoker set search_path='' as $body$
    declare answer boolean;
    begin
      select count(*)=8 and count(distinct e.image_id)=4
        and bool_and(coalesce(c.image_id=e.image_id and c.is_public is true
          and c.content=e.caption_text and (i.is_public is true or i.is_common_use is true)
          and i.url=e.image_url,false)) into answer
      from arena_private.entries e join public.captions c on c.id=e.caption_id
      join public.images i on i.id=e.image_id where e.round_id=p_round;
      if p_round::text=current_setting('arena_test.withdraw_round',true)
        and current_setting('arena_test.withdraw_fired',true)='false' then
        perform set_config('arena_test.withdraw_fired','true',true);
        update public.captions set is_public=false where id=(select caption_id from arena_private.entries where round_id=p_round and slot=1);
        update arena_private.entries set caption_text='WITHDRAWN_PRIVATE_AFTER_ELIGIBILITY' where round_id=p_round and slot=1;
      end if;
      return answer;
    end $body$;
  $definition$;
  perform set_config('request.jwt.claim.sub',viewer_id::text,true);
  -- Stay in the trusted test role for the side-effecting test-only function.
  -- Real application calls remain independently checked by require_user().
  payload:=public.arena_day_recap(today-1);
  if current_setting('arena_test.withdraw_fired',true) is distinct from 'true' then
    raise exception 'Privacy probe never ran';
  end if;
  if payload->>'status' is distinct from 'ready'
    or payload#>>'{entries,0,caption}' is distinct from original_caption
    or position('WITHDRAWN_PRIVATE_AFTER_ELIGIBILITY' in payload::text)>0 then
    problems:=array_append(problems,'eligibility and serialized content used different snapshots');
  end if;
  payload:=public.arena_day_recap(today-1);
  if payload->>'status' is distinct from 'unavailable' or jsonb_array_length(payload->'entries')<>0
    or payload->'ownChampion' is distinct from 'null'::jsonb or payload->>'total' is distinct from '0' then
    problems:=array_append(problems,'next request did not honor committed withdrawal');
  end if;
  if cardinality(problems)>0 then raise exception 'Atomic history regressions: %',array_to_string(problems,'; ');end if;
end $test$;
rollback;
select 'Arena atomic-history database checks passed; test-only override and fixtures rolled back.' as result;
