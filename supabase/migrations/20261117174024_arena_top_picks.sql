-- A read-only, personalized discovery endpoint. Callers cannot choose a day or user.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create function arena_private.top_picks() returns jsonb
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
    where canonical_day=v_day and status in ('published','unavailable') and opens_at<=v_now;

  if v_round.id is not null then
      -- Visibility, denominator and counts use one snapshot, including concurrent
      -- content withdrawals. Zero-count entries are never ranked.
      with eligible as materialized (
        select exists(select 1 from arena_private.rounds r where r.id=v_round.id
          and r.status='published' and coalesce(arena_private.available(r.id),false)) as available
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

revoke all on function arena_private.top_picks() from public,anon,authenticated;
grant execute on function arena_private.top_picks() to authenticated;

create function public.arena_top_picks() returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.top_picks() $$;
revoke all on function public.arena_top_picks() from public,anon,authenticated;
grant execute on function public.arena_top_picks() to authenticated;
comment on function public.arena_top_picks() is
  'Top three champion picks: yesterday until the caller completes today, then today. No caller-controlled period.';
notify pgrst, 'reload schema';
commit;
