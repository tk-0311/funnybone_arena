-- Favorites / Arena history. All application calls use the current user's JWT.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

-- Aggregate snapshots contain no participant identities or caption/image copies.
-- Counts are inserted once after closing and never updated by application RPCs.
create table arena_private.result_snapshots (
  round_id uuid primary key references arena_private.rounds(id) on delete cascade,
  total bigint not null check(total>=0),
  champion_counts jsonb not null check(jsonb_typeof(champion_counts)='object'),
  finalized_at timestamptz not null default clock_timestamp()
);
alter table arena_private.result_snapshots enable row level security;
revoke all on arena_private.result_snapshots from public,anon,authenticated;

create index arena_completed_profile_idx on arena_private.attempts(profile_id,round_id)
  where completed_at is not null;

-- Internal-only verification. A final flag alone is insufficient: require all
-- seven accepted choices, the matching final champion, and the official window.
create function arena_private.verified_completions(p_profile uuid,p_round uuid)
returns table(round_id uuid,profile_id uuid,champion_entry_id uuid,completed_at timestamptz,canonical_day date)
language sql stable security invoker set search_path='' as $$
  select a.round_id,a.profile_id,a.champion_entry_id,a.completed_at,r.canonical_day
  from arena_private.attempts a join arena_private.rounds r on r.id=a.round_id
  join arena_private.entries e on e.id=a.champion_entry_id and e.round_id=a.round_id
  where (p_profile is null or a.profile_id=p_profile)
    and (p_round is null or a.round_id=p_round)
    and r.status in ('published','unavailable')
    and a.completed_at>=r.opens_at and a.completed_at<r.closes_at
    and a.completed_at<=statement_timestamp()
    and (select count(*) from arena_private.choices c where c.attempt_id=a.id
      and c.accepted_at>=r.opens_at and c.accepted_at<=a.completed_at and c.accepted_at<r.closes_at)=7
    and exists(select 1 from arena_private.choices c where c.attempt_id=a.id
      and c.position=7 and c.selected_entry_id=a.champion_entry_id)
$$;
revoke all on function arena_private.verified_completions(uuid,uuid) from public,anon,authenticated;

create function arena_private.day_recap(p_day date) returns jsonb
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

  -- Recheck current privacy/content eligibility even when frozen counts exist.
  -- Withheld historical content is never copied out of a snapshot.
  v_available:=v_round.status='published' and coalesce(arena_private.available(v_round.id),false);
  if not v_available then
    v_status:='unavailable'; v_total:=0;
  elsif v_status='locked' then
    null;
  elsif v_total=0 then v_status:='empty';
  else
    v_status:='ready';
    with ranked as (
      select e.*,coalesce((v_counts->>e.id::text)::bigint,0) as wins,
        rank() over(order by coalesce((v_counts->>e.id::text)::bigint,0) desc) as place,
        count(*) over(partition by coalesce((v_counts->>e.id::text)::bigint,0))>1 as tied
      from arena_private.entries e where e.round_id=v_round.id
    ), serialized as (
      select *,jsonb_build_object('entryId',id,'captionId',caption_id,'imageId',image_id,
        'imageUrl',image_url,'imageDescription',image_description,'caption',caption_text,
        'count',wins,'rank',place,'tied',tied) as payload from ranked
    )
    select coalesce(jsonb_agg(payload order by wins desc,slot) filter(where wins>0 and place<=3),'[]'::jsonb),
      (select payload from serialized where id=v_own and wins>0)
      into v_entries,v_champion from serialized;
  end if;
  return jsonb_build_object('serverNow',v_now,'today',v_today,
    'expiresAt',(v_today+1)::timestamp at time zone 'America/New_York',
    'day',p_day,'roundId',v_round.id,'status',v_status,'finalized',v_finalized,
    'total',v_total,'entries',v_entries,'ownChampion',v_champion,'ownCompleted',v_own is not null);
end $$;
revoke all on function arena_private.day_recap(date) from public,anon,authenticated;
grant execute on function arena_private.day_recap(date) to authenticated;

create function arena_private.history(p_month date default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_user uuid := arena_private.require_user();
  v_now timestamptz := clock_timestamp();
  v_today date := (v_now at time zone 'America/New_York')::date;
  v_month date;
  v_first date;
  v_days jsonb;
  v_total integer;
  v_current integer;
  v_best integer;
  v_week integer;
  v_yesterday jsonb;
begin
  if p_month is not null and not isfinite(p_month) then
    raise exception 'ARENA_INVALID_DATE' using errcode='22023';
  end if;
  v_month:=date_trunc('month',coalesce(p_month,v_today)::timestamp)::date;
  if v_month>date_trunc('month',v_today::timestamp)::date then
    raise exception 'ARENA_INVALID_DATE' using errcode='22023';
  end if;
  select coalesce(min(canonical_day),v_today) into v_first from arena_private.rounds
    where status in ('published','unavailable') and opens_at<=v_now;
  with completed as materialized (
    select distinct canonical_day as day from arena_private.verified_completions(v_user,null)
    where canonical_day<=v_today
  ), islands as (
    select day,day-(row_number() over(order by day))::integer as island from completed
  ), runs as (
    select count(*)::integer as length,max(day) as last_day from islands group by island
  )
  select (select coalesce(jsonb_agg(day order by day),'[]'::jsonb) from completed
      where day>=v_month and day<(v_month+interval '1 month')::date),
    (select count(*)::integer from completed),
    coalesce((select length from runs where last_day>=v_today-1 order by last_day desc limit 1),0),
    coalesce((select max(length) from runs),0),
    (select count(*)::integer from completed where day>=date_trunc('week',v_today::timestamp)::date)
    into v_days,v_total,v_current,v_best,v_week;
  v_yesterday:=arena_private.day_recap(v_today-1);
  return jsonb_build_object('serverNow',v_now,'today',v_today,
    'expiresAt',(v_today+1)::timestamp at time zone 'America/New_York',
    'month',v_month,'firstDay',v_first,'completedDays',v_days,
    'progress',jsonb_build_object('currentStreak',v_current,'bestStreak',v_best,
      'totalCompleted',v_total,'weeklyCompleted',v_week),
    'yesterday',jsonb_build_object('day',v_today-1,'status',v_yesterday->>'status',
      'total',(v_yesterday->>'total')::bigint,'ownRank',v_yesterday#>'{ownChampion,rank}',
      'ownCompleted',(v_yesterday->>'ownCompleted')::boolean));
end $$;
revoke all on function arena_private.history(date) from public,anon,authenticated;
grant execute on function arena_private.history(date) to authenticated;

create function public.arena_history(p_month date default null) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.history(p_month) $$;
create function public.arena_day_recap(p_day date) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.day_recap(p_day) $$;
revoke all on function public.arena_history(date),public.arena_day_recap(date) from public,anon,authenticated;
grant execute on function public.arena_history(date),public.arena_day_recap(date) to authenticated;
comment on table arena_private.result_snapshots is 'Insert-once closed-day champion counts. Not exposed through the Data API; current content visibility is rechecked by day_recap.';
comment on function public.arena_history(date) is 'Current caller completion calendar and verified streaks. Month defaults to current New York month.';
comment on function public.arena_day_recap(date) is 'Opened-day Top 3 places with cutoff ties and own champion. Closed days use immutable aggregate snapshots; current day requires own completion.';

create or replace function arena_private.submit_choice(p_round_id uuid,p_position integer,p_selected_entry_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_user uuid := arena_private.require_user(); v_round arena_private.rounds; v_attempt arena_private.attempts;
  v_existing arena_private.choices; v_first uuid; v_second uuid; v_swap uuid; v_count integer; v_now timestamptz;
begin
  select * into v_attempt from arena_private.attempts where profile_id=v_user and round_id=p_round_id for update;
  if v_attempt.id is null then raise exception 'ARENA_NOT_STARTED'; end if;
  select * into v_existing from arena_private.choices where attempt_id=v_attempt.id and position=p_position;
  if v_existing.attempt_id is not null then
    if v_existing.selected_entry_id=p_selected_entry_id then return arena_private.get_state(p_round_id); end if;
    raise exception 'ARENA_CONFLICT';
  end if;
  select * into v_round from arena_private.rounds where id=p_round_id for share;
  v_now := clock_timestamp();
  if v_round.status<>'published' or not coalesce(arena_private.available(p_round_id),false) then raise exception 'ARENA_CONTENT_UNAVAILABLE'; end if;
  if v_now<v_round.opens_at or v_now>=v_round.closes_at then raise exception 'ARENA_ROUND_EXPIRED'; end if;
  select count(*) into v_count from arena_private.choices where attempt_id=v_attempt.id;
  if p_position is null or p_position<>v_count+1 or p_position not between 1 and 7 then raise exception 'ARENA_OUT_OF_ORDER'; end if;
  if p_position<=4 then
    select id into v_first from arena_private.entries where round_id=p_round_id and slot=(p_position-1)*2+1;
    select id into v_second from arena_private.entries where round_id=p_round_id and slot=(p_position-1)*2+2;
  elsif p_position<=6 then
    select selected_entry_id into v_first from arena_private.choices where attempt_id=v_attempt.id and position=(p_position-5)*2+1;
    select selected_entry_id into v_second from arena_private.choices where attempt_id=v_attempt.id and position=(p_position-5)*2+2;
  else
    select selected_entry_id into v_first from arena_private.choices where attempt_id=v_attempt.id and position=5;
    select selected_entry_id into v_second from arena_private.choices where attempt_id=v_attempt.id and position=6;
  end if;
  if p_selected_entry_id is null or p_selected_entry_id not in (v_first,v_second) then raise exception 'ARENA_INVALID_SELECTION'; end if;
  if v_attempt.flips[p_position] then v_swap:=v_first; v_first:=v_second; v_second:=v_swap; end if;
  insert into arena_private.choices values(v_attempt.id,p_position,v_first,v_second,p_selected_entry_id,
    case when p_position<=4 then 'same_image' else 'different_images' end,v_now);
  if p_position=7 then
    update arena_private.attempts set completed_at=v_now,champion_entry_id=p_selected_entry_id where id=v_attempt.id;
    insert into arena_private.events values(p_round_id,v_user,'round_completed',v_now) on conflict do nothing;
  end if;
  return arena_private.get_state(p_round_id);
end $$;

notify pgrst,'reload schema';
commit;
