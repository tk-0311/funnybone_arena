-- Follow-up: capture completion cutoff after lock waits and make recap privacy
-- eligibility/content serialization atomic. Public RPC contracts are unchanged.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create or replace function arena_private.verified_completions(p_profile uuid,p_round uuid)
returns table(round_id uuid,profile_id uuid,champion_entry_id uuid,completed_at timestamptz,canonical_day date)
language sql volatile security invoker set search_path='' as $$
  -- Capture once when verification executes, including after a round-lock wait.
  with cutoff as materialized (select clock_timestamp() as as_of)
  select a.round_id,a.profile_id,a.champion_entry_id,a.completed_at,r.canonical_day
  from arena_private.attempts a join arena_private.rounds r on r.id=a.round_id
  join arena_private.entries e on e.id=a.champion_entry_id and e.round_id=a.round_id
  where (p_profile is null or a.profile_id=p_profile)
    and (p_round is null or a.round_id=p_round)
    and r.status in ('published','unavailable')
    and a.completed_at>=r.opens_at and a.completed_at<r.closes_at
    and a.completed_at<=(select as_of from cutoff)
    and (select count(*) from arena_private.choices c where c.attempt_id=a.id
      and c.accepted_at>=r.opens_at and c.accepted_at<=a.completed_at and c.accepted_at<r.closes_at)=7
    and exists(select 1 from arena_private.choices c where c.attempt_id=a.id
      and c.position=7 and c.selected_entry_id=a.champion_entry_id)
$$;

create or replace function arena_private.day_recap(p_day date) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_user uuid := arena_private.require_user();
  v_now timestamptz := clock_timestamp();
  v_today date := (v_now at time zone 'America/New_York')::date;
  v_round arena_private.rounds;
  v_snapshot arena_private.result_snapshots;
  v_own uuid;
  v_counts jsonb := '{}';
  v_total bigint := 0;
  v_entries jsonb := '[]';
  v_champion jsonb := null;
  v_status text := 'not_published';
  v_available boolean := false;
  v_finalized boolean := false;
begin
  if p_day is null or not isfinite(p_day) or p_day>v_today then
    raise exception 'ARENA_INVALID_DATE' using errcode='22023';
  end if;
  -- The round lock coordinates with the submit_choice share lock installed below.
  -- Any pre-close pick must commit before we freeze its day; later picks recheck
  -- the deadline after acquiring their share lock and cannot enter the snapshot.
  select * into v_round from arena_private.rounds where canonical_day=p_day
    and status in ('published','unavailable') and opens_at<=v_now for update;
  v_now:=clock_timestamp();
  v_today:=(v_now at time zone 'America/New_York')::date;
  if v_round.id is null then
    return jsonb_build_object('serverNow',v_now,'today',v_today,
      'expiresAt',(v_today+1)::timestamp at time zone 'America/New_York',
      'day',p_day,'roundId',null,'status',v_status,'finalized',false,'total',0,
      'entries','[]'::jsonb,'ownChampion',null,'ownCompleted',false);
  end if;
  select c.champion_entry_id into v_own
    from arena_private.verified_completions(v_user,v_round.id) c;

  if v_round.closes_at<=v_now then
    insert into arena_private.result_snapshots(round_id,total,champion_counts)
      select v_round.id,coalesce(sum(wins),0),coalesce(jsonb_object_agg(champion_entry_id::text,wins),'{}'::jsonb)
      from (select champion_entry_id,count(*) as wins
        from arena_private.verified_completions(null,v_round.id) group by champion_entry_id) counts
      -- The denominator is the sum of wins, not the number of distinct champions.
      on conflict(round_id) do nothing;
    select * into v_snapshot from arena_private.result_snapshots where round_id=v_round.id;
    v_total:=v_snapshot.total; v_counts:=v_snapshot.champion_counts; v_finalized:=true;
  elsif v_own is null then
    v_status:='locked';
  else
    select coalesce(sum(wins),0),coalesce(jsonb_object_agg(champion_entry_id::text,wins),'{}'::jsonb)
      into v_total,v_counts
      from (select champion_entry_id,count(*) as wins
        from arena_private.verified_completions(null,v_round.id) group by champion_entry_id) counts;
  end if;

  -- Eligibility and frozen entry payloads share exactly one SQL/MVCC snapshot.
  -- A concurrent withdrawal may affect the next request, but cannot mix a prior
  -- eligibility decision with newly changed or withdrawn entry content.
  with eligible as materialized (
    select exists(select 1 from arena_private.rounds r where r.id=v_round.id
      and r.status='published' and coalesce(arena_private.available(r.id),false)) as available
  ), ranked as materialized (
    select e.*,coalesce((v_counts->>e.id::text)::bigint,0) as wins,
      rank() over(order by coalesce((v_counts->>e.id::text)::bigint,0) desc) as place,
      count(*) over(partition by coalesce((v_counts->>e.id::text)::bigint,0))>1 as tied
    from arena_private.entries e where e.round_id=v_round.id
      and (select available from eligible)
  ), serialized as materialized (
    select *,jsonb_build_object('entryId',id,'captionId',caption_id,'imageId',image_id,
      'imageUrl',image_url,'imageDescription',image_description,'caption',caption_text,
      'count',wins,'rank',place,'tied',tied) as payload from ranked
  )
  select (select available from eligible),
    coalesce((select jsonb_agg(payload order by wins desc,slot)
      from serialized where wins>0 and place<=3),'[]'::jsonb),
    (select payload from serialized where id=v_own and wins>0)
    into v_available,v_entries,v_champion;
  if not v_available then
    v_status:='unavailable'; v_total:=0;
  elsif v_status='locked' then
    null;
  elsif v_total=0 then v_status:='empty';
  else v_status:='ready'; end if;
  return jsonb_build_object('serverNow',v_now,'today',v_today,
    'expiresAt',(v_today+1)::timestamp at time zone 'America/New_York',
    'day',p_day,'roundId',v_round.id,'status',v_status,'finalized',v_finalized,
    'total',v_total,'entries',v_entries,'ownChampion',v_champion,'ownCompleted',v_own is not null);
end $$;

-- CREATE OR REPLACE preserves the existing ACLs; repeat the internal restriction
-- explicitly so verification never becomes an independently callable endpoint.
revoke all on function arena_private.verified_completions(uuid,uuid) from public,anon,authenticated;
revoke all on function arena_private.day_recap(date) from public,anon,authenticated;
grant execute on function arena_private.day_recap(date) to authenticated;
notify pgrst,'reload schema';
commit;
