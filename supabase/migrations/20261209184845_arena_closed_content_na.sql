-- Reversible admin display setting for closed Arena image/caption tiles.
-- No entry, caption, image, attempt, choice or result snapshot is overwritten.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

alter table arena_private.rounds add column closed_content_na boolean not null default false;
comment on column arena_private.rounds.closed_content_na is
  'Admin display flag for closed rounds. Original entry snapshots and results remain intact; participant views are unchanged.';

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
revoke all on function arena_private.admin_round_payload(uuid) from public,anon,authenticated;

create function arena_private.set_closed_content_na(
  p_round_id uuid,p_is_na boolean,p_expected_revision integer
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_round arena_private.rounds;
begin
  perform arena_private.require_superadmin();
  if p_is_na is null then raise exception 'ARENA_INVALID_CONTENT_NA' using errcode='22023'; end if;
  select * into v_round from arena_private.rounds where id=p_round_id and status<>'draft' for update;
  -- Revalidate permissions and the closed boundary after waiting for the row.
  perform arena_private.require_superadmin();
  if v_round.id is null then raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023'; end if;
  if p_expected_revision is distinct from v_round.revision then raise exception 'ARENA_CONFLICT' using errcode='40001'; end if;
  if v_round.closes_at>clock_timestamp() then raise exception 'ARENA_ROUND_NOT_CLOSED' using errcode='22023'; end if;
  update arena_private.rounds set closed_content_na=p_is_na,revision=revision+1 where id=p_round_id;
  return arena_private.admin_round_payload(p_round_id);
end $$;

create function public.arena_set_closed_content_na(
  p_round_id uuid,p_is_na boolean,p_expected_revision integer
) returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.set_closed_content_na(p_round_id,p_is_na,p_expected_revision)
$$;
revoke all on function arena_private.set_closed_content_na(uuid,boolean,integer),
  public.arena_set_closed_content_na(uuid,boolean,integer) from public,anon,authenticated;
grant execute on function arena_private.set_closed_content_na(uuid,boolean,integer),
  public.arena_set_closed_content_na(uuid,boolean,integer) to authenticated;

notify pgrst,'reload schema';
commit;
