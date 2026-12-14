-- Keep scheduled experiment dates separate for existing calendar clients.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

create or replace function arena_private.admin_calendar() returns jsonb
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
      where r.status<>'draft' and r.canonical_day<=v_week_end),
    'scheduledExperimentDays',(select coalesce(jsonb_agg(r.canonical_day order by r.canonical_day),'[]'::jsonb)
      from arena_private.experiment_days d
      join arena_private.rounds r on r.id=d.round_id
      where r.status='published' and r.canonical_day>v_week_end)
  );
end $$;

comment on function public.arena_admin_calendar() is
  'Superadmin-only calendar dates through the current New York week, plus separate dates for published experiments scheduled beyond it.';
notify pgrst, 'reload schema';
commit;
