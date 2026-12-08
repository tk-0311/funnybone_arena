-- Read-only Arena reporting for Chucklesome. App requests keep the caller's JWT.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create function arena_private.admin_metrics(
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
    select r.id, r.canonical_day, r.opens_at, r.closes_at,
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
      'entries',(select coalesce(jsonb_agg(entry order by slot),'[]'::jsonb) from entries))
      from daily d join selected s on s.id=d.id)
  ) into v_payload;

  if p_round_id is not null and v_payload->'selectedRound'='null'::jsonb then
    raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023';
  end if;
  return v_payload;
end $$;

create function public.arena_admin_metrics(
  p_start_day date,
  p_end_day date,
  p_round_id uuid default null
) returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.admin_metrics(p_start_day,p_end_day,p_round_id)
$$;

revoke all on function arena_private.admin_metrics(date,date,uuid) from public,anon,authenticated;
revoke all on function public.arena_admin_metrics(date,date,uuid) from public,anon,authenticated;
grant execute on function arena_private.admin_metrics(date,date,uuid) to authenticated;
grant execute on function public.arena_admin_metrics(date,date,uuid) to authenticated;
comment on function public.arena_admin_metrics(date,date,uuid) is
  'Superadmin-only Arena aggregates over at most 366 canonical New York round days. No participant identities; unavailable content stays hidden.';
notify pgrst, 'reload schema';
commit;
