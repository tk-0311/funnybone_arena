-- Deployed Arena management. Runtime calls use the signed-in superadmin JWT.
-- Existing closed rounds remain visible until an administrator changes the flag.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

alter table arena_private.rounds
  add column revision integer not null default 1 check(revision>0),
  add column visible_when_closed boolean not null default true;
comment on column arena_private.rounds.visible_when_closed is
  'Participant discovery and result visibility after closing. Does not remove picks or admin metrics.';

-- This serializer is only called inside the authorized management functions.
create function arena_private.admin_round_payload(p_round_id uuid) returns jsonb
language sql volatile security invoker set search_path='' as $$
  select jsonb_build_object(
    'id',r.id,'day',r.canonical_day,'opensAt',r.opens_at,'closesAt',r.closes_at,
    'status',case when r.status<>'published' or not coalesce(arena_private.available(r.id),false) then 'unavailable'
      when r.opens_at>clock_timestamp() then 'scheduled'
      when r.closes_at<=clock_timestamp() then 'closed' else 'open' end,
    'revision',r.revision,'visibleWhenClosed',r.visible_when_closed,
    'editable',r.status='published' and r.closes_at>clock_timestamp()
      and not exists(select 1 from arena_private.attempts a where a.round_id=r.id),
    'pairs',coalesce((select jsonb_agg(pair order by pair_slot) from (
      select (e.slot-1)/2 as pair_slot,jsonb_build_object('imageId',(array_agg(e.image_id order by e.slot))[1],
        'imageUrl',(array_agg(e.image_url order by e.slot))[1],
        'captions',jsonb_agg(jsonb_build_object('id',e.caption_id,'content',e.caption_text) order by e.slot)) as pair
      from arena_private.entries e where e.round_id=r.id group by (e.slot-1)/2
    ) pairs),'[]'::jsonb))
  from arena_private.rounds r where r.id=p_round_id and r.status<>'draft'
$$;
revoke all on function arena_private.admin_round_payload(uuid) from public,anon,authenticated;

create function arena_private.admin_rounds(p_start_day date,p_end_day date) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform arena_private.require_superadmin();
  if p_start_day is null or p_end_day is null or not isfinite(p_start_day) or not isfinite(p_end_day)
    or p_end_day<p_start_day or p_end_day-p_start_day>365 then
    raise exception 'ARENA_INVALID_DATE_RANGE' using errcode='22023';
  end if;
  return (select coalesce(jsonb_agg(arena_private.admin_round_payload(r.id) order by r.canonical_day),'[]'::jsonb)
    from arena_private.rounds r where r.status<>'draft' and r.canonical_day between p_start_day and p_end_day);
end $$;

create function arena_private.update_round(
  p_round_id uuid,p_day date,p_caption_ids uuid[],p_expected_revision integer,p_expected_pairs jsonb
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_round arena_private.rounds;
  v_valid integer; v_images integer; v_pairs jsonb;
begin
  perform arena_private.require_superadmin();
  select * into v_round from arena_private.rounds where id=p_round_id and status<>'draft' for update;
  perform arena_private.require_superadmin();
  if v_round.id is null then raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023'; end if;
  if p_expected_revision is distinct from v_round.revision then raise exception 'ARENA_CONFLICT' using errcode='40001'; end if;
  -- start_round takes a share lock before creating an attempt. Both paths must
  -- finish their authorization and recheck state after any lock wait.
  if v_round.status<>'published' or v_round.closes_at<=clock_timestamp()
    or exists(select 1 from arena_private.attempts where round_id=p_round_id) then
    raise exception 'ARENA_ROUND_LOCKED' using errcode='22023';
  end if;
  if p_day is null or not isfinite(p_day)
    or ((p_day+1)::timestamp at time zone 'America/New_York')<=clock_timestamp() then
    raise exception 'ARENA_INVALID_DATE' using errcode='22023';
  end if;
  if p_caption_ids is null or cardinality(p_caption_ids)<>8 or array_position(p_caption_ids,null) is not null
    or array_ndims(p_caption_ids)<>1 or array_lower(p_caption_ids,1)<>1
    or (select count(distinct id) from unnest(p_caption_ids) as x(id))<>8 then
    raise exception 'ARENA_INVALID_CONTENT' using errcode='22023';
  end if;
  perform c.id from public.captions c join public.images i on i.id=c.image_id
    where c.id=any(p_caption_ids) order by c.id for share of c,i;
  select count(*),count(distinct c.image_id) into v_valid,v_images from unnest(p_caption_ids) ids(id)
    join public.captions c on c.id=ids.id join public.images i on i.id=c.image_id
    where c.is_public is true and length(btrim(c.content))>0
      and (i.is_public is true or i.is_common_use is true) and i.url ~ '^https://';
  if v_valid<>8 or v_images<>4 then raise exception 'ARENA_INVALID_CONTENT' using errcode='22023'; end if;
  if exists(select 1 from generate_series(1,4) g(n)
    join public.captions a on a.id=p_caption_ids[(g.n-1)*2+1]
    join public.captions b on b.id=p_caption_ids[(g.n-1)*2+2]
    where a.image_id<>b.image_id or btrim(a.content)=btrim(b.content)) then
    raise exception 'ARENA_INVALID_CONTENT' using errcode='22023';
  end if;
  -- Compare exactly what was reviewed while the current content is locked.
  select jsonb_agg(jsonb_build_object('imageId',a.image_id,'imageUrl',i.url,
    'captions',jsonb_build_array(jsonb_build_object('id',a.id,'content',a.content),
      jsonb_build_object('id',b.id,'content',b.content))) order by g.n) into v_pairs
    from generate_series(1,4) g(n)
    join public.captions a on a.id=p_caption_ids[(g.n-1)*2+1]
    join public.captions b on b.id=p_caption_ids[(g.n-1)*2+2]
    join public.images i on i.id=a.image_id;
  if v_pairs is distinct from p_expected_pairs then raise exception 'ARENA_CONTENT_CHANGED' using errcode='22023'; end if;
  -- Content locks can wait across a day boundary as well. Recheck the edit
  -- window after all lock waits and immediately before changing the lineup.
  if v_round.closes_at<=clock_timestamp() then raise exception 'ARENA_ROUND_LOCKED' using errcode='22023'; end if;
  if ((p_day+1)::timestamp at time zone 'America/New_York')<=clock_timestamp() then
    raise exception 'ARENA_INVALID_DATE' using errcode='22023';
  end if;
  -- Unique canonical-day constraints reject collisions atomically. Preserve the
  -- round identity and its telemetry. Only unplayed entry lineups can change.
  update arena_private.rounds set canonical_day=p_day,
    opens_at=p_day::timestamp at time zone 'America/New_York',
    closes_at=(p_day+1)::timestamp at time zone 'America/New_York',revision=revision+1 where id=p_round_id;
  delete from arena_private.entries where round_id=p_round_id;
  insert into arena_private.entries(round_id,slot,caption_id,image_id,caption_text,image_url,image_description,source_snapshot)
    select p_round_id,ids.n,c.id,c.image_id,c.content,i.url,coalesce(i.image_description,'Arena photo'),jsonb_build_object(
      'captionRequestId',c.caption_request_id,'promptChainId',c.llm_prompt_chain_id,'humorFlavorId',c.humor_flavor_id,
      'provenanceStatus','chain_reference_only','capturedAt',clock_timestamp())
    from unnest(p_caption_ids) with ordinality as ids(id,n) join public.captions c on c.id=ids.id
    join public.images i on i.id=c.image_id;
  return arena_private.admin_round_payload(p_round_id);
end $$;

create function arena_private.set_round_visibility(
  p_round_id uuid,p_visible_when_closed boolean,p_expected_revision integer
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_round arena_private.rounds;
begin
  perform arena_private.require_superadmin();
  if p_visible_when_closed is null then raise exception 'ARENA_INVALID_VISIBILITY' using errcode='22023'; end if;
  select * into v_round from arena_private.rounds where id=p_round_id and status<>'draft' for update;
  perform arena_private.require_superadmin();
  if v_round.id is null then raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023'; end if;
  if p_expected_revision is distinct from v_round.revision then raise exception 'ARENA_CONFLICT' using errcode='40001'; end if;
  update arena_private.rounds set visible_when_closed=p_visible_when_closed,revision=revision+1 where id=p_round_id;
  return arena_private.admin_round_payload(p_round_id);
end $$;

create function public.arena_admin_rounds(p_start_day date,p_end_day date) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.admin_rounds(p_start_day,p_end_day) $$;
create function public.arena_update_round(
  p_round_id uuid,p_day date,p_caption_ids uuid[],p_expected_revision integer,p_expected_pairs jsonb
) returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.update_round(p_round_id,p_day,p_caption_ids,p_expected_revision,p_expected_pairs)
$$;
create function public.arena_set_round_visibility(
  p_round_id uuid,p_visible_when_closed boolean,p_expected_revision integer
) returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.set_round_visibility(p_round_id,p_visible_when_closed,p_expected_revision)
$$;
revoke all on function arena_private.admin_rounds(date,date),arena_private.update_round(uuid,date,uuid[],integer,jsonb),
  arena_private.set_round_visibility(uuid,boolean,integer),public.arena_admin_rounds(date,date),
  public.arena_update_round(uuid,date,uuid[],integer,jsonb),public.arena_set_round_visibility(uuid,boolean,integer)
  from public,anon,authenticated;
grant execute on function arena_private.admin_rounds(date,date),arena_private.update_round(uuid,date,uuid[],integer,jsonb),
  arena_private.set_round_visibility(uuid,boolean,integer),public.arena_admin_rounds(date,date),
  public.arena_update_round(uuid,date,uuid[],integer,jsonb),public.arena_set_round_visibility(uuid,boolean,integer) to authenticated;

-- Participant entry points enforce closed visibility in the database, including
-- direct round URLs and yesterday/history discovery. Admin metrics stay intact.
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
    return jsonb_build_object('serverNow',v_now,'nextOpensAt',v_next,'round',null,'entries','[]'::jsonb,'attempt',null,'community',null);
  end if;
  select * into v_attempt from arena_private.attempts where round_id=v_round.id and profile_id=v_user;
  v_available := v_round.status='published' and coalesce(arena_private.available(v_round.id),false);
  if v_available then
    select jsonb_agg(jsonb_build_object(
      'id',e.id,'slot',e.slot,'imageId',e.image_id,'caption',e.caption_text,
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
  return jsonb_build_object('serverNow',v_now,'nextOpensAt',v_next,
    'round',jsonb_build_object('id',v_round.id,'day',v_round.canonical_day,'opensAt',v_round.opens_at,'closesAt',v_round.closes_at,
      'status',case when not v_available then 'unavailable' when v_now>=v_round.closes_at then 'expired' else 'open' end),
    'entries',v_entries,'attempt',case when v_attempt.id is null or not v_available then null else jsonb_build_object(
      'id',v_attempt.id,'flips',v_attempt.flips,'choices',v_choices,'completedAt',v_attempt.completed_at,'championEntryId',v_attempt.champion_entry_id) end,
    'community',v_community);
end $$;

create or replace function arena_private.start_round(p_round_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_user(); v_round arena_private.rounds;
begin
  select * into v_round from arena_private.rounds where id=p_round_id for share;
  if v_round.id is null then raise exception 'ARENA_ROUND_NOT_FOUND'; end if;
  if exists(select 1 from arena_private.attempts where profile_id=v_user and round_id=p_round_id) then
    return arena_private.get_state(p_round_id);
  end if;
  if v_round.status<>'published' or not coalesce(arena_private.available(p_round_id),false) then raise exception 'ARENA_CONTENT_UNAVAILABLE'; end if;
  if clock_timestamp()<v_round.opens_at or clock_timestamp()>=v_round.closes_at then raise exception 'ARENA_ROUND_EXPIRED'; end if;
  insert into arena_private.attempts(round_id,profile_id,flips)
    values(p_round_id,v_user,array(select random()<0.5 from generate_series(1,7)))
    on conflict(profile_id,round_id) do nothing;
  insert into arena_private.events values(p_round_id,v_user,'round_started',clock_timestamp()) on conflict do nothing;
  return arena_private.get_state(p_round_id);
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
          and coalesce(arena_private.available(r.id),false)) as available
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
      select (select available from eligible),(select count(*) from completed),
        coalesce((select jsonb_agg(jsonb_build_object(
          'entryId',id,'captionId',caption_id,'imageId',image_id,
          'imageUrl',image_url,'imageDescription',image_description,'caption',caption_text,
          'count',wins,'rank',place,'tied',tied
        ) order by wins desc,slot) from top_three),'[]'::jsonb)
      into v_available,v_total,v_entries;
      if not v_available then v_status := 'unavailable';
      elsif v_total>0 then v_status := 'ready'; end if;
  end if;

  return jsonb_build_object(
    'serverNow',v_now,'expiresAt',(v_today+1)::timestamp at time zone 'America/New_York',
    'period',v_period,'day',v_day,'roundId',v_round.id,
    'status',v_status,'total',v_total,'entries',v_entries
  );
end $$;

create or replace function arena_private.history(p_month date default null) returns jsonb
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
    where status in ('published','unavailable') and opens_at<=v_now
      and (visible_when_closed or closes_at>v_now);
  with completed as materialized (
    select distinct canonical_day as day from arena_private.verified_completions(v_user,null)
    where canonical_day<=v_today
  ), islands as (
    select day,day-(row_number() over(order by day))::integer as island from completed
  ), runs as (
    select count(*)::integer as length,max(day) as last_day from islands group by island
  )
  select (select coalesce(jsonb_agg(day order by day),'[]'::jsonb) from completed
      where day>=v_month and day<(v_month+interval '1 month')::date
        and exists(select 1 from arena_private.rounds r where r.canonical_day=completed.day
          and (r.visible_when_closed or r.closes_at>v_now))),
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

create or replace function arena_private.record_event(p_round_id uuid,p_name text) returns void
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_user();
begin
  if p_name not in ('arena_opened','results_viewed') or p_name is null then raise exception 'ARENA_INVALID_EVENT'; end if;
  if not exists(select 1 from arena_private.rounds where id=p_round_id and status='published' and opens_at<=clock_timestamp()
    and (visible_when_closed or closes_at>clock_timestamp())) then raise exception 'ARENA_ROUND_NOT_FOUND'; end if;
  if p_name='results_viewed' and not exists(select 1 from arena_private.attempts where round_id=p_round_id and profile_id=v_user and completed_at is not null) then raise exception 'ARENA_RESULTS_LOCKED'; end if;
  insert into arena_private.events values(p_round_id,v_user,p_name,clock_timestamp()) on conflict do nothing;
end $$;

notify pgrst,'reload schema';
commit;
