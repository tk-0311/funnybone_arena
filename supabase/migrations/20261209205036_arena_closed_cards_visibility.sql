-- Closed Arena display edits are saved per card in one revision-checked batch.
-- Retain every original entry/source, accepted pick, count and result snapshot.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
alter table arena_private.entries add column is_visible boolean not null default true;
comment on column arena_private.entries.is_visible is
  'Reversible closed-card display flag shared by admin and participant views; original content/results remain intact.';

create or replace function arena_private.admin_round_payload(p_round_id uuid) returns jsonb
language sql volatile security invoker set search_path='' as $$
  with cutoff as materialized (select clock_timestamp() as as_of)
  select jsonb_build_object(
    'id',r.id,'day',r.canonical_day,'opensAt',r.opens_at,'closesAt',r.closes_at,
    'status',case when r.status<>'published' or not coalesce(arena_private.available(r.id),false) then 'unavailable'
      when r.opens_at>cutoff.as_of then 'scheduled'
      when r.closes_at<=cutoff.as_of then 'closed' else 'open' end,
    'revision',r.revision,'visibleWhenClosed',r.visible_when_closed,
    'contentIsNA',r.closed_content_na and r.closes_at<=cutoff.as_of,
    'contentNAEditable',r.closes_at<=cutoff.as_of,
    'cardVisibilityEditable',r.closes_at<=cutoff.as_of,
    'cards',coalesce((select jsonb_agg(jsonb_build_object(
      'entryId',e.id,'slot',e.slot,'captionId',e.caption_id,'imageId',e.image_id,
      'imageUrl',e.image_url,'caption',e.caption_text,
      'visible',r.closes_at>cutoff.as_of or (e.is_visible and not r.closed_content_na)) order by e.slot)
      from arena_private.entries e where e.round_id=r.id),'[]'::jsonb),
    'editable',r.status='published' and r.closes_at>cutoff.as_of
      and not exists(select 1 from arena_private.attempts a where a.round_id=r.id),
    'pairs',coalesce((select jsonb_agg(pair order by pair_slot) from (
      select (e.slot-1)/2 as pair_slot,jsonb_build_object('imageId',(array_agg(e.image_id order by e.slot))[1],
        'imageUrl',(array_agg(e.image_url order by e.slot))[1],
        'captions',jsonb_agg(jsonb_build_object('id',e.caption_id,'content',e.caption_text) order by e.slot)) as pair
      from arena_private.entries e where e.round_id=r.id group by (e.slot-1)/2
    ) pairs),'[]'::jsonb))
  from arena_private.rounds r cross join cutoff where r.id=p_round_id and r.status<>'draft'
$$;

create function arena_private.update_closed_cards(
  p_round_id uuid,p_cards jsonb,p_visible_when_closed boolean,p_expected_revision integer
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_round arena_private.rounds; v_count integer;
begin
  perform arena_private.require_superadmin();
  if p_visible_when_closed is null then raise exception 'ARENA_INVALID_VISIBILITY' using errcode='22023'; end if;
  if jsonb_typeof(p_cards) is distinct from 'array' then raise exception 'ARENA_INVALID_CARDS' using errcode='22023'; end if;
  if jsonb_array_length(p_cards)>8 then raise exception 'ARENA_INVALID_CARDS' using errcode='22023'; end if;
  if exists(select 1 from jsonb_array_elements(p_cards) card
    where jsonb_typeof(card) is distinct from 'object'
      or jsonb_typeof(card->'entryId') is distinct from 'string'
      or jsonb_typeof(card->'visible') is distinct from 'boolean'
      or (card->>'entryId') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
    raise exception 'ARENA_INVALID_CARDS' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_array_elements(p_cards) card
    where (select count(*) from jsonb_object_keys(card))<>2)
    or (select count(distinct (card->>'entryId')::uuid) from jsonb_array_elements(p_cards) card)<>jsonb_array_length(p_cards) then
    raise exception 'ARENA_INVALID_CARDS' using errcode='22023';
  end if;
  select * into v_round from arena_private.rounds where id=p_round_id and status<>'draft' for update;
  perform arena_private.require_superadmin();
  if v_round.id is null then raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023'; end if;
  if p_expected_revision is distinct from v_round.revision then raise exception 'ARENA_CONFLICT' using errcode='40001'; end if;
  if v_round.closes_at>clock_timestamp() then raise exception 'ARENA_ROUND_NOT_CLOSED' using errcode='22023'; end if;
  -- Lock the current entry set before validating exact membership. A source
  -- cascade that committed during the wait is observed and requires a refresh.
  perform e.id from arena_private.entries e where e.round_id=p_round_id order by e.id for update;
  select count(*) into v_count from arena_private.entries where round_id=p_round_id;
  if v_count<>jsonb_array_length(p_cards)
    or exists(select 1 from jsonb_array_elements(p_cards) card where not exists(
      select 1 from arena_private.entries e where e.round_id=p_round_id and e.id=(card->>'entryId')::uuid)) then
    raise exception 'ARENA_INVALID_CARDS' using errcode='22023';
  end if;
  perform arena_private.require_superadmin();
  if v_round.closes_at>clock_timestamp() then raise exception 'ARENA_ROUND_NOT_CLOSED' using errcode='22023'; end if;
  update arena_private.entries e set is_visible=(card->>'visible')::boolean
    from jsonb_array_elements(p_cards) card where e.round_id=p_round_id and e.id=(card->>'entryId')::uuid;
  -- The batch carries the effective current selections, including all-false
  -- legacy N/A states. Preserve those selections while clearing the old mask.
  update arena_private.rounds set visible_when_closed=p_visible_when_closed,
    closed_content_na=false,revision=revision+1 where id=p_round_id;
  return arena_private.admin_round_payload(p_round_id);
end $$;

create function public.arena_update_closed_cards(
  p_round_id uuid,p_cards jsonb,p_visible_when_closed boolean,p_expected_revision integer
) returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.update_closed_cards(p_round_id,p_cards,p_visible_when_closed,p_expected_revision)
$$;
revoke all on function arena_private.update_closed_cards(uuid,jsonb,boolean,integer),
  public.arena_update_closed_cards(uuid,jsonb,boolean,integer) from public,anon,authenticated;
grant execute on function arena_private.update_closed_cards(uuid,jsonb,boolean,integer),
  public.arena_update_closed_cards(uuid,jsonb,boolean,integer) to authenticated;

create or replace function arena_private.get_state(p_round_id uuid default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_user uuid := arena_private.require_user();
  v_now timestamptz := clock_timestamp();
  v_round arena_private.rounds;
  v_attempt arena_private.attempts;
  v_entries jsonb := '[]';
  v_choices jsonb := '[]';
  v_community jsonb := null;
  v_available boolean;
  v_next timestamptz;
begin
  select min(opens_at) into v_next from arena_private.rounds where status='published' and opens_at>v_now;
  if p_round_id is null then
    select * into v_round from arena_private.rounds
      where status in ('published','unavailable') and opens_at<=v_now and closes_at>v_now for share;
  else
    select * into v_round from arena_private.rounds where id=p_round_id and status<>'draft' and opens_at<=v_now
      and (visible_when_closed or closes_at>v_now) for share;
  end if;
  v_now:=clock_timestamp();
  if v_round.id is not null and not v_round.visible_when_closed and v_round.closes_at<=v_now then
    v_round.id:=null;
  end if;
  if v_round.id is null then
    if p_round_id is not null then raise exception 'ARENA_ROUND_NOT_FOUND'; end if;
    return jsonb_build_object('contentIsNA',false,'serverNow',v_now,'nextOpensAt',v_next,'round',null,'entries','[]'::jsonb,'attempt',null,'community',null);
  end if;
  select * into v_attempt from arena_private.attempts where round_id=v_round.id and profile_id=v_user;
  v_available := v_round.status='published' and coalesce(arena_private.available(v_round.id),false);
  if v_available then
    select jsonb_agg(jsonb_build_object(
      'id',e.id,'slot',e.slot,'imageId',e.image_id,'caption',e.caption_text,
      'visible',v_round.closes_at>v_now or (e.is_visible and not v_round.closed_content_na),
      'captionId',case when v_attempt.completed_at is not null then e.caption_id else null end,
      'imageUrl',e.image_url,'imageDescription',e.image_description
    ) order by e.slot) into v_entries
    from arena_private.entries e join public.images i on i.id=e.image_id where e.round_id=v_round.id;
  end if;
  if v_attempt.id is not null then
    select coalesce(jsonb_agg(jsonb_build_object(
      'position',position,'entryA',entry_a,'entryB',entry_b,'selectedEntryId',selected_entry_id,
      'acceptedAt',accepted_at,'comparisonType',comparison_type,'neitherFunny',neither_funny
    ) order by position),'[]') into v_choices from arena_private.choices where attempt_id=v_attempt.id;
  end if;
  if v_available and v_attempt.completed_at is not null then
    -- One statement gives the denominator and all counts the same MVCC snapshot.
    select jsonb_build_object('total',sum(t.champions),'updatedAt',v_now,
      'entries',jsonb_agg(jsonb_build_object('entryId',t.id,'count',t.champions) order by t.slot)) into v_community
    from (select e.id,e.slot,count(a.id) as champions from arena_private.entries e
      left join arena_private.attempts a on a.round_id=e.round_id and a.champion_entry_id=e.id and a.completed_at is not null
      where e.round_id=v_round.id group by e.id,e.slot) t;
  end if;
  return jsonb_build_object('contentIsNA',coalesce(v_round.closed_content_na and v_round.closes_at<=v_now,false),
    'serverNow',v_now,'nextOpensAt',v_next,
    'round',jsonb_build_object('id',v_round.id,'day',v_round.canonical_day,'opensAt',v_round.opens_at,'closesAt',v_round.closes_at,
      'status',case when not v_available then 'unavailable' when v_now>=v_round.closes_at then 'expired' else 'open' end),
    'entries',v_entries,'attempt',case when v_attempt.id is null or not v_available then null else jsonb_build_object(
      'id',v_attempt.id,'flips',v_attempt.flips,'choices',v_choices,'completedAt',v_attempt.completed_at,'championEntryId',v_attempt.champion_entry_id) end,
    'community',v_community);
end $$;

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
    and status in ('published','unavailable') and opens_at<=v_now
    and (visible_when_closed or closes_at>v_now) for update;
  v_now:=clock_timestamp();
  v_today:=(v_now at time zone 'America/New_York')::date;
  if v_round.id is not null and not v_round.visible_when_closed and v_round.closes_at<=v_now then
    v_round.id:=null;
  end if;
  if v_round.id is null then
    return jsonb_build_object('contentIsNA',false,'serverNow',v_now,'today',v_today,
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
      'visible',v_round.closes_at>v_now or (is_visible and not v_round.closed_content_na),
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
  return jsonb_build_object('contentIsNA',coalesce(v_round.closed_content_na and v_round.closes_at<=v_now,false),
    'serverNow',v_now,'today',v_today,
    'expiresAt',(v_today+1)::timestamp at time zone 'America/New_York',
    'day',p_day,'roundId',v_round.id,'status',v_status,'finalized',v_finalized,
    'total',v_total,'entries',v_entries,'ownChampion',v_champion,'ownCompleted',v_own is not null);
end $$;

create or replace function arena_private.top_picks() returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_user uuid := arena_private.require_user();
  v_now timestamptz := clock_timestamp();
  v_today date := (v_now at time zone 'America/New_York')::date;
  v_day date := v_today-1;
  v_period text := 'yesterday';
  v_round arena_private.rounds;
  v_total bigint := 0;
  v_entries jsonb := '[]';
  v_status text := 'empty';
  v_available boolean;
  v_content_na boolean := false;
begin
  -- Only this verified caller's completed official attempt unlocks today's counts.
  if exists (
    select 1 from arena_private.attempts a
    join arena_private.rounds r on r.id=a.round_id
    where a.profile_id=v_user and a.completed_at is not null
      and r.canonical_day=v_today and r.status in ('published','unavailable')
      and r.opens_at<=v_now and r.closes_at>v_now
  ) then
    v_day := v_today;
    v_period := 'today';
  end if;

  select * into v_round from arena_private.rounds
    where canonical_day=v_day and status in ('published','unavailable') and opens_at<=v_now
      and (visible_when_closed or closes_at>v_now);

  if v_round.id is not null then
      -- Visibility, denominator and counts use one snapshot, including concurrent
      -- content withdrawals. Zero-count entries are never ranked.
      with eligible as materialized (
        select exists(select 1 from arena_private.rounds r where r.id=v_round.id
          and r.status='published' and (r.visible_when_closed or r.closes_at>v_now)
          and coalesce(arena_private.available(r.id),false)) as available,
          coalesce((select r.closed_content_na and r.closes_at<=v_now
            from arena_private.rounds r where r.id=v_round.id
              and (r.visible_when_closed or r.closes_at>v_now)),false) as content_is_na,
          coalesce((select r.closes_at>v_now from arena_private.rounds r where r.id=v_round.id),false) as round_open
      ), completed as materialized (
        select champion_entry_id from arena_private.attempts
        where round_id=v_round.id and completed_at is not null and (select available from eligible)
      ), counts as (
        select champion_entry_id,count(*) as wins from completed group by champion_entry_id
      ), ranked as (
        select e.*,c.wins,rank() over(order by c.wins desc) as place,
          count(*) over(partition by c.wins)>1 as tied
        from counts c join arena_private.entries e on e.id=c.champion_entry_id
        where e.round_id=v_round.id
      ), top_three as (
        select * from ranked order by wins desc,slot limit 3
      )
      select (select available from eligible),(select content_is_na from eligible),(select count(*) from completed),
        coalesce((select jsonb_agg(jsonb_build_object(
          'entryId',id,'captionId',caption_id,'imageId',image_id,
          'imageUrl',image_url,'imageDescription',image_description,'caption',caption_text,
          'visible',(select round_open from eligible) or (is_visible and not (select content_is_na from eligible)),
          'count',wins,'rank',place,'tied',tied
        ) order by wins desc,slot) from top_three),'[]'::jsonb)
      into v_available,v_content_na,v_total,v_entries;
      if not v_available then v_status := 'unavailable';
      elsif v_total>0 then v_status := 'ready'; end if;
  end if;

  return jsonb_build_object(
    'contentIsNA',v_content_na,
    'serverNow',v_now,'expiresAt',(v_today+1)::timestamp at time zone 'America/New_York',
    'period',v_period,'day',v_day,'roundId',v_round.id,
    'status',v_status,'total',v_total,'entries',v_entries
  );
end $$;

create or replace function arena_private.admin_metrics(
  p_start_day date,
  p_end_day date,
  p_round_id uuid default null
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_now timestamptz := statement_timestamp();
  v_payload jsonb;
begin
  perform arena_private.require_superadmin();
  if p_start_day is null or p_end_day is null or not isfinite(p_start_day)
    or not isfinite(p_end_day) or p_end_day<p_start_day or p_end_day-p_start_day>365 then
    raise exception 'ARENA_INVALID_DATE_RANGE' using errcode='22023';
  end if;

  -- Every count, result denominator and content-visibility check shares one snapshot.
  -- Dates filter the round's canonical New York day, not each event's timestamp.
  with rounds as materialized (
    select r.id, r.canonical_day, r.opens_at, r.closes_at,r.closed_content_na,
      case when r.status='published' then coalesce(arena_private.available(r.id),false) else false end as content_available
    from arena_private.rounds r
    where r.canonical_day between p_start_day and p_end_day and r.status<>'draft'
  ), attempts as materialized (
    select a.* from arena_private.attempts a join rounds r on r.id=a.round_id
  ), choices as materialized (
    select c.*,a.round_id from arena_private.choices c join attempts a on a.id=c.attempt_id
  ), events as materialized (
    select e.round_id,e.name from arena_private.events e join rounds r on r.id=e.round_id
    where e.name in ('arena_opened','results_viewed')
  ), attempt_stats as (
    select a.round_id,count(*) as started,
      count(*) filter(where a.completed_at is not null) as completed,
      avg(extract(epoch from (a.completed_at-a.started_at)))
        filter(where a.completed_at is not null and a.completed_at>=a.started_at) as duration
    from attempts a group by a.round_id
  ), choice_stats as (
    select c.round_id,count(*) as comparisons from choices c group by c.round_id
  ), event_stats as (
    -- events has a (profile_id,round_id,name) primary key: these are deduplicated players per round.
    select e.round_id,count(*) filter(where e.name='arena_opened') as opened,
      count(*) filter(where e.name='results_viewed') as results_viewed
    from events e group by e.round_id
  ), daily as materialized (
    select r.id,r.canonical_day,
      case when not r.content_available then 'unavailable'
        when r.opens_at>v_now then 'scheduled'
        when r.closes_at<=v_now then 'closed' else 'open' end as status,
      coalesce(e.opened,0) as opened,coalesce(a.started,0) as started,
      coalesce(a.completed,0) as completed,coalesce(c.comparisons,0) as comparisons,
      coalesce(e.results_viewed,0) as results_viewed,a.duration
    from rounds r left join attempt_stats a on a.round_id=r.id
    left join choice_stats c on c.round_id=r.id left join event_stats e on e.round_id=r.id
  ), selected as materialized (
    select r.* from rounds r where p_round_id is null or r.id=p_round_id
    order by (r.opens_at<=v_now) desc,r.canonical_day desc,r.id limit 1
  ), champion_stats as (
    select a.champion_entry_id,count(*) as champions
    from attempts a join selected s on s.id=a.round_id
    where a.completed_at is not null group by a.champion_entry_id
  ), entry_choices as (
    select shown.entry_id,
      count(*) filter(where c.comparison_type='same_image') as same_shown,
      count(*) filter(where c.comparison_type='same_image' and c.selected_entry_id=shown.entry_id) as same_wins,
      count(*) filter(where c.comparison_type='different_images') as different_shown,
      count(*) filter(where c.comparison_type='different_images' and c.selected_entry_id=shown.entry_id) as different_wins
    from choices c join selected s on s.id=c.round_id
    cross join lateral (values(c.entry_a),(c.entry_b)) as shown(entry_id)
    group by shown.entry_id
  ), entries as (
    select e.slot,jsonb_build_object('entryId',e.id,'slot',e.slot,'captionId',e.caption_id,
      'imageId',e.image_id,'imageUrl',e.image_url,'caption',e.caption_text,
      'visible',s.closes_at>v_now or (e.is_visible and not s.closed_content_na),
      'championCount',coalesce(c.champions,0),'sameImageShown',coalesce(x.same_shown,0),
      'sameImageWins',coalesce(x.same_wins,0),'differentImageShown',coalesce(x.different_shown,0),
      'differentImageWins',coalesce(x.different_wins,0)) as entry
    from arena_private.entries e join selected s on s.id=e.round_id and s.content_available
    left join champion_stats c on c.champion_entry_id=e.id left join entry_choices x on x.entry_id=e.id
  )
  select jsonb_build_object(
    'generatedAt',v_now,'startDay',p_start_day,'endDay',p_end_day,
    'summary',jsonb_build_object(
      'rounds',(select count(*) from rounds),
      'opened',(select count(*) from events where name='arena_opened'),
      'uniquePlayers',(select count(distinct profile_id) from attempts),
      'started',(select count(*) from attempts),
      'completed',(select count(*) from attempts where completed_at is not null),
      'comparisons',(select count(*) from choices),
      'sameImageComparisons',(select count(*) from choices where comparison_type='same_image'),
      'differentImageComparisons',(select count(*) from choices where comparison_type='different_images'),
      'resultsViewed',(select count(*) from events where name='results_viewed'),
      'averageCompletionSeconds',(select avg(extract(epoch from (completed_at-started_at)))
        from attempts where completed_at is not null and completed_at>=started_at)
    ),
    'daily',(select coalesce(jsonb_agg(jsonb_build_object(
      'roundId',id,'day',canonical_day,'status',status,'opened',opened,'started',started,
      'completed',completed,'comparisons',comparisons,'resultsViewed',results_viewed,
      'averageCompletionSeconds',duration) order by canonical_day desc,id),'[]'::jsonb) from daily),
    'selectedRound',(select jsonb_build_object('roundId',d.id,'day',d.canonical_day,
      'status',d.status,'completed',d.completed,
      'contentIsNA',s.closed_content_na and s.closes_at<=v_now,
      'entries',(select coalesce(jsonb_agg(entry order by slot),'[]'::jsonb) from entries))
      from daily d join selected s on s.id=d.id)
  ) into v_payload;

  if p_round_id is not null and v_payload->'selectedRound'='null'::jsonb then
    raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023';
  end if;
  return v_payload;
end $$;
revoke all on function arena_private.admin_round_payload(uuid) from public,anon,authenticated;
revoke all on function arena_private.get_state(uuid),arena_private.day_recap(date),arena_private.top_picks(),arena_private.admin_metrics(date,date,uuid)
  from public,anon,authenticated;
grant execute on function arena_private.get_state(uuid),arena_private.day_recap(date),arena_private.top_picks(),arena_private.admin_metrics(date,date,uuid)
  to authenticated;
notify pgrst,'reload schema';
commit;
