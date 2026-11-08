-- Arena iteration 1. Canonical source is the matching versioned migration.
-- Application callers use authenticated JWTs. No service-role key is required.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
create schema arena_private;
revoke all on schema arena_private from public, anon, authenticated;

create table arena_private.maintainers (
  profile_id uuid primary key references public.profiles(id) on delete cascade
);
create table arena_private.rounds (
  id uuid primary key default gen_random_uuid(),
  canonical_day date not null unique,
  opens_at timestamptz not null,
  closes_at timestamptz not null,
  status text not null default 'draft' check (status in ('draft','published','unavailable')),
  created_by uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default clock_timestamp(),
  check (opens_at = (canonical_day::timestamp at time zone 'America/New_York')),
  check (closes_at = ((canonical_day + 1)::timestamp at time zone 'America/New_York'))
);
create index arena_round_creator_idx on arena_private.rounds(created_by);
create table arena_private.entries (
  id uuid primary key default gen_random_uuid(),
  round_id uuid not null references arena_private.rounds(id) on delete cascade,
  slot smallint not null check (slot between 1 and 8),
  caption_id uuid not null references public.captions(id) on delete cascade,
  image_id uuid not null references public.images(id) on delete cascade,
  caption_text text not null check (length(btrim(caption_text)) > 0),
  image_url text not null check (image_url ~ '^https://'),
  image_description text not null,
  source_snapshot jsonb not null default '{}'::jsonb,
  unique(round_id,slot), unique(round_id,caption_id)
);
create index arena_entry_caption_idx on arena_private.entries(caption_id);
create index arena_entry_image_idx on arena_private.entries(image_id);
create table arena_private.attempts (
  id uuid primary key default gen_random_uuid(),
  round_id uuid not null references arena_private.rounds(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  flips boolean[] not null check (cardinality(flips)=7 and array_position(flips,null) is null),
  started_at timestamptz not null default clock_timestamp(),
  completed_at timestamptz,
  champion_entry_id uuid references arena_private.entries(id) on delete cascade,
  unique(profile_id,round_id),
  check ((completed_at is null) = (champion_entry_id is null))
);
create index arena_attempt_round_idx on arena_private.attempts(round_id);
create index arena_attempt_champion_idx on arena_private.attempts(champion_entry_id);
create table arena_private.choices (
  attempt_id uuid not null references arena_private.attempts(id) on delete cascade,
  position smallint not null check (position between 1 and 7),
  entry_a uuid not null references arena_private.entries(id) on delete cascade,
  entry_b uuid not null references arena_private.entries(id) on delete cascade,
  selected_entry_id uuid not null references arena_private.entries(id) on delete cascade,
  comparison_type text not null check (comparison_type in ('same_image','different_images')),
  accepted_at timestamptz not null default clock_timestamp(),
  primary key(attempt_id,position),
  check (entry_a <> entry_b and selected_entry_id in (entry_a,entry_b)),
  check ((position <= 4) = (comparison_type = 'same_image'))
);
create index arena_choice_a_idx on arena_private.choices(entry_a);
create index arena_choice_b_idx on arena_private.choices(entry_b);
create index arena_choice_selected_idx on arena_private.choices(selected_entry_id);
create table arena_private.events (
  round_id uuid not null references arena_private.rounds(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check(name in ('arena_opened','round_started','round_completed','results_viewed')),
  recorded_at timestamptz not null default clock_timestamp(),
  primary key(profile_id,round_id,name)
);
create index arena_event_round_idx on arena_private.events(round_id);

-- Private tables have no application grants. All app access uses the narrow RPCs below.
alter table arena_private.maintainers enable row level security;
alter table arena_private.rounds enable row level security;
alter table arena_private.entries enable row level security;
alter table arena_private.attempts enable row level security;
alter table arena_private.choices enable row level security;
alter table arena_private.events enable row level security;
create policy own_attempts on arena_private.attempts for select to authenticated
  using (profile_id = (select auth.uid()));
create policy own_choices on arena_private.choices for select to authenticated
  using (exists(select 1 from arena_private.attempts a where a.id=attempt_id and a.profile_id=(select auth.uid())));
create policy own_events on arena_private.events for select to authenticated
  using (profile_id = (select auth.uid()));

create function arena_private.require_user() returns uuid
language plpgsql security definer set search_path='' as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null or not exists(select 1 from auth.users u where u.id=v_user and not coalesce(u.is_anonymous,false))
    or not exists(select 1 from public.profiles p where p.id=v_user) then
    raise exception 'ARENA_AUTH_REQUIRED' using errcode='42501';
  end if;
  return v_user;
end $$;

create function arena_private.require_maintainer() returns uuid
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_user();
begin
  if not exists(select 1 from arena_private.maintainers where profile_id=v_user) then
    raise exception 'ARENA_MAINTAINER_REQUIRED' using errcode='42501';
  end if;
  return v_user;
end $$;

create function arena_private.available(p_round uuid) returns boolean
language sql stable security invoker set search_path='' as $$
  select count(*)=8 and count(distinct e.image_id)=4
    and bool_and(c.image_id=e.image_id and c.is_public is true
      and c.content=e.caption_text and (i.is_public is true or i.is_common_use is true)
      and i.url=e.image_url)
  from arena_private.entries e
  join public.captions c on c.id=e.caption_id
  join public.images i on i.id=e.image_id where e.round_id=p_round
$$;

create function arena_private.get_state(p_round_id uuid default null) returns jsonb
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
      where status in ('published','unavailable') and opens_at<=v_now and closes_at>v_now;
  else
    select * into v_round from arena_private.rounds where id=p_round_id and status<>'draft' and opens_at<=v_now;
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
      'acceptedAt',accepted_at,'comparisonType',comparison_type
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

create function arena_private.start_round(p_round_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_user(); v_round arena_private.rounds;
begin
  select * into v_round from arena_private.rounds where id=p_round_id;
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

create function arena_private.submit_choice(p_round_id uuid,p_position integer,p_selected_entry_id uuid) returns jsonb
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
  select * into v_round from arena_private.rounds where id=p_round_id;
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

create function arena_private.record_event(p_round_id uuid,p_name text) returns void
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_user();
begin
  if p_name not in ('arena_opened','results_viewed') or p_name is null then raise exception 'ARENA_INVALID_EVENT'; end if;
  if not exists(select 1 from arena_private.rounds where id=p_round_id and status='published' and opens_at<=clock_timestamp()) then raise exception 'ARENA_ROUND_NOT_FOUND'; end if;
  if p_name='results_viewed' and not exists(select 1 from arena_private.attempts where round_id=p_round_id and profile_id=v_user and completed_at is not null) then raise exception 'ARENA_RESULTS_LOCKED'; end if;
  insert into arena_private.events values(p_round_id,v_user,p_name,clock_timestamp()) on conflict do nothing;
end $$;

create function arena_private.publish_round(p_day date,p_caption_ids uuid[]) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_maintainer(); v_round uuid; v_valid integer; v_images integer;
begin
  if p_day is null or cardinality(p_caption_ids)<>8 or array_position(p_caption_ids,null) is not null
    or array_ndims(p_caption_ids)<>1 or array_lower(p_caption_ids,1)<>1
    or (select count(distinct id) from unnest(p_caption_ids) as x(id))<>8 then raise exception 'ARENA_INVALID_CONTENT'; end if;
  perform c.id from public.captions c join public.images i on i.id=c.image_id
    where c.id=any(p_caption_ids) order by c.id for share of c,i;
  select count(*),count(distinct c.image_id) into v_valid,v_images from unnest(p_caption_ids) ids(id)
    join public.captions c on c.id=ids.id join public.images i on i.id=c.image_id
    where c.is_public is true and length(btrim(c.content))>0 and (i.is_public is true or i.is_common_use is true) and i.url ~ '^https://';
  if v_valid<>8 or v_images<>4 then raise exception 'ARENA_INVALID_CONTENT'; end if;
  if exists(select 1 from generate_series(1,4) g(n)
    join public.captions a on a.id=p_caption_ids[(g.n-1)*2+1]
    join public.captions b on b.id=p_caption_ids[(g.n-1)*2+2]
    where a.image_id<>b.image_id or btrim(a.content)=btrim(b.content)) then raise exception 'ARENA_INVALID_CONTENT'; end if;
  insert into arena_private.rounds(canonical_day,opens_at,closes_at,created_by)
    values(p_day,p_day::timestamp at time zone 'America/New_York',(p_day+1)::timestamp at time zone 'America/New_York',v_user) returning id into v_round;
  insert into arena_private.entries(round_id,slot,caption_id,image_id,caption_text,image_url,image_description,source_snapshot)
    select v_round,ids.n,c.id,c.image_id,c.content,i.url,coalesce(i.image_description,'Arena photo'),jsonb_build_object(
      'captionRequestId',c.caption_request_id,'promptChainId',c.llm_prompt_chain_id,'humorFlavorId',c.humor_flavor_id,
      'provenanceStatus','chain_reference_only','capturedAt',clock_timestamp())
    from unnest(p_caption_ids) with ordinality as ids(id,n) join public.captions c on c.id=ids.id
    join public.images i on i.id=c.image_id;
  update arena_private.rounds set status='published' where id=v_round;
  return v_round;
end $$;

create function arena_private.content_candidates() returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform arena_private.require_maintainer();
  return (select coalesce(jsonb_agg(candidate),'[]') from (
    select jsonb_build_object('imageId',i.id,'imageUrl',i.url,'captions',jsonb_agg(jsonb_build_object('id',c.id,'content',c.content) order by c.id)) candidate
    from public.images i join (
      select distinct on (image_id,btrim(content)) id,image_id,content from public.captions
      where is_public is true and length(btrim(content))>0 order by image_id,btrim(content),id
    ) c on c.image_id=i.id
    where (i.is_public is true or i.is_common_use is true) and i.url ~ '^https://'
    group by i.id,i.url having count(*)>=2 order by i.id limit 100
  ) candidates);
end $$;

create function arena_private.export_preferences(p_round_id uuid default null) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform arena_private.require_maintainer();
  return (select coalesce(jsonb_agg(row_data order by accepted_at),'[]') from (
    select c.accepted_at,jsonb_build_object('participantId',a.profile_id,'roundId',a.round_id,'attemptId',a.id,
      'position',c.position,'comparisonType',c.comparison_type,'acceptedAt',c.accepted_at,'completed',a.completed_at is not null,
      'displayedEntryIds',jsonb_build_array(c.entry_a,c.entry_b),'chosen',jsonb_build_object('entryId',w.id,'captionId',w.caption_id,'imageId',w.image_id,'imageUrl',w.image_url,'caption',w.caption_text,'source',w.source_snapshot),
      'rejected',jsonb_build_object('entryId',l.id,'captionId',l.caption_id,'imageId',l.image_id,'imageUrl',l.image_url,'caption',l.caption_text,'source',l.source_snapshot)) row_data
    from arena_private.choices c join arena_private.attempts a on a.id=c.attempt_id
    join arena_private.entries w on w.id=c.selected_entry_id
    join arena_private.entries l on l.id=case when c.selected_entry_id=c.entry_a then c.entry_b else c.entry_a end
    where (p_round_id is null or a.round_id=p_round_id) and arena_private.available(a.round_id)
  ) preferences);
end $$;

-- Public endpoints are invokers. The narrowly granted private helpers check the caller
-- before touching data, use an empty search_path, and never accept a participant ID.
create function public.arena_get_state(p_round_id uuid default null) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.get_state(p_round_id) $$;
create function public.arena_start_round(p_round_id uuid) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.start_round(p_round_id) $$;
create function public.arena_submit_choice(p_round_id uuid,p_position integer,p_selected_entry_id uuid) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.submit_choice(p_round_id,p_position,p_selected_entry_id) $$;
create function public.arena_record_event(p_round_id uuid,p_name text) returns void
language sql security invoker set search_path='' as $$ select arena_private.record_event(p_round_id,p_name) $$;
create function public.arena_publish_round(p_day date,p_caption_ids uuid[]) returns uuid
language sql security invoker set search_path='' as $$ select arena_private.publish_round(p_day,p_caption_ids) $$;
create function public.arena_content_candidates() returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.content_candidates() $$;
create function public.arena_export_preferences(p_round_id uuid default null) returns jsonb
language sql security invoker set search_path='' as $$ select arena_private.export_preferences(p_round_id) $$;

revoke all on all tables in schema arena_private from public,anon,authenticated;
revoke execute on all functions in schema arena_private from public,anon,authenticated;
grant usage on schema arena_private to authenticated;
grant execute on function arena_private.get_state(uuid), arena_private.start_round(uuid),
  arena_private.submit_choice(uuid,integer,uuid), arena_private.record_event(uuid,text),
  arena_private.publish_round(date,uuid[]), arena_private.content_candidates(), arena_private.export_preferences(uuid) to authenticated;
revoke execute on function public.arena_get_state(uuid), public.arena_start_round(uuid),
  public.arena_submit_choice(uuid,integer,uuid), public.arena_record_event(uuid,text),
  public.arena_publish_round(date,uuid[]), public.arena_content_candidates(), public.arena_export_preferences(uuid) from public,anon;
grant execute on function public.arena_get_state(uuid), public.arena_start_round(uuid),
  public.arena_submit_choice(uuid,integer,uuid), public.arena_record_event(uuid,text),
  public.arena_publish_round(date,uuid[]), public.arena_content_candidates(), public.arena_export_preferences(uuid) to authenticated;
comment on schema arena_private is 'Arena records. Not a Data API exposed schema. Access only through authenticated, caller-checked RPCs.';
notify pgrst, 'reload schema';
commit;
