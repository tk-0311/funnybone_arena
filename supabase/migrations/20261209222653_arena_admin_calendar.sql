-- Dates only: the calendar can discover every deployed year without loading lineups.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create function arena_private.admin_calendar() returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_today date := (statement_timestamp() at time zone 'America/New_York')::date;
  v_week_end date := v_today + (7 - extract(isodow from v_today)::integer);
begin
  perform arena_private.require_superadmin();
  return jsonb_build_object(
    'today',v_today,
    'days',(select coalesce(jsonb_agg(r.canonical_day order by r.canonical_day),'[]'::jsonb)
      from arena_private.rounds r
      where r.status<>'draft' and r.canonical_day<=v_week_end)
  );
end $$;

create function public.arena_admin_calendar() returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.admin_calendar()
$$;

revoke all on function arena_private.admin_calendar(),public.arena_admin_calendar()
  from public,anon,authenticated;
grant execute on function arena_private.admin_calendar(),public.arena_admin_calendar()
  to authenticated;
comment on function public.arena_admin_calendar() is
  'Superadmin-only dates for all non-draft Arena deployments through the current New York week. Includes hidden and unavailable deployments; never returns lineups or participant data.';
notify pgrst, 'reload schema';
commit;
