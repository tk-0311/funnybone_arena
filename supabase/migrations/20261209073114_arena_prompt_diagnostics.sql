-- Prompt diagnostics are independent of tournament preferences. No old vote is
-- interpreted as a funniness rating; only the new client submits explicit booleans.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

alter table arena_private.choices add column neither_funny boolean;
comment on column arena_private.choices.neither_funny is
  'Independent both-unfunny flag accepted atomically with a relative winner. NULL means feedback was not collected (legacy client).';
alter table arena_private.entries
  add column image_category text check(image_category is null or (image_category=btrim(image_category) and length(image_category) between 1 and 80)),
  add column joke_technique text check(joke_technique is null or (joke_technique=btrim(joke_technique) and length(joke_technique) between 1 and 80)),
  add column prompt_label text check(prompt_label is null or (prompt_label=btrim(prompt_label) and length(prompt_label) between 1 and 80));
comment on column arena_private.entries.prompt_label is
  'Editable analytical annotation, not an immutable generation provenance record.';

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

create function arena_private.submit_choice(p_round_id uuid,p_position integer,p_selected_entry_id uuid,p_neither_funny boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_user uuid := arena_private.require_user(); v_round arena_private.rounds; v_attempt arena_private.attempts;
  v_existing arena_private.choices; v_first uuid; v_second uuid; v_swap uuid; v_count integer; v_now timestamptz;
begin
  select * into v_attempt from arena_private.attempts where profile_id=v_user and round_id=p_round_id for update;
  if v_attempt.id is null then raise exception 'ARENA_NOT_STARTED'; end if;
  select * into v_existing from arena_private.choices where attempt_id=v_attempt.id and position=p_position;
  if v_existing.attempt_id is not null then
    if v_existing.selected_entry_id=p_selected_entry_id
      and (p_neither_funny is null or v_existing.neither_funny is not distinct from p_neither_funny) then return arena_private.get_state(p_round_id); end if;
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
  insert into arena_private.choices(attempt_id,position,entry_a,entry_b,selected_entry_id,comparison_type,accepted_at,neither_funny) values(v_attempt.id,p_position,v_first,v_second,p_selected_entry_id,
    case when p_position<=4 then 'same_image' else 'different_images' end,v_now,p_neither_funny);
  if p_position=7 then
    update arena_private.attempts set completed_at=v_now,champion_entry_id=p_selected_entry_id where id=v_attempt.id;
    insert into arena_private.events values(p_round_id,v_user,'round_completed',v_now) on conflict do nothing;
  end if;
  return arena_private.get_state(p_round_id);
end $$;


-- Preserve the three-argument endpoint for old deployed clients. It records
-- unknown feedback and does not alter feedback when replaying a saved pick.
create or replace function arena_private.submit_choice(p_round_id uuid,p_position integer,p_selected_entry_id uuid) returns jsonb
language sql security definer set search_path='' as $$
  select arena_private.submit_choice(p_round_id,p_position,p_selected_entry_id,null::boolean)
$$;
create function public.arena_submit_choice(p_round_id uuid,p_position integer,p_selected_entry_id uuid,p_neither_funny boolean) returns jsonb
language plpgsql security invoker set search_path='' as $$
begin
  if p_neither_funny is null then raise exception 'ARENA_INVALID_FEEDBACK' using errcode='22023'; end if;
  return arena_private.submit_choice(p_round_id,p_position,p_selected_entry_id,p_neither_funny);
end $$;
revoke all on function arena_private.submit_choice(uuid,integer,uuid,boolean),public.arena_submit_choice(uuid,integer,uuid,boolean) from public,anon,authenticated;
grant execute on function arena_private.submit_choice(uuid,integer,uuid,boolean),public.arena_submit_choice(uuid,integer,uuid,boolean) to authenticated;

create function arena_private.label_entry(
  p_entry_id uuid,p_image_category text,p_joke_technique text,p_prompt_label text
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_entry arena_private.entries;
  v_category text := nullif(btrim(p_image_category),'');
  v_technique text := nullif(btrim(p_joke_technique),'');
  v_prompt text := nullif(btrim(p_prompt_label),'');
begin
  perform arena_private.require_superadmin();
  if length(v_category)>80 or length(v_technique)>80 or length(v_prompt)>80 then
    raise exception 'ARENA_INVALID_LABEL' using errcode='22023';
  end if;
  select * into v_entry from arena_private.entries where id=p_entry_id;
  if v_entry.id is null then raise exception 'ARENA_ENTRY_NOT_FOUND' using errcode='22023'; end if;
  -- Serialize label edits for the round so the two captions cannot acquire
  -- different image categories through concurrent saves.
  perform 1 from arena_private.rounds where id=v_entry.round_id for update;
  if not exists(select 1 from arena_private.rounds where id=v_entry.round_id and status='published')
    or not coalesce(arena_private.available(v_entry.round_id),false) then
    raise exception 'ARENA_CONTENT_UNAVAILABLE' using errcode='22023';
  end if;
  update arena_private.entries set image_category=v_category
    where round_id=v_entry.round_id and image_id=v_entry.image_id;
  update arena_private.entries set joke_technique=v_technique,prompt_label=v_prompt
    where id=p_entry_id;
  return jsonb_build_object('ok',true);
end $$;
create function public.arena_label_entry(
  p_entry_id uuid,p_image_category text,p_joke_technique text,p_prompt_label text
) returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.label_entry(p_entry_id,p_image_category,p_joke_technique,p_prompt_label)
$$;
revoke all on function arena_private.label_entry(uuid,text,text,text),public.arena_label_entry(uuid,text,text,text) from public,anon,authenticated;
grant execute on function arena_private.label_entry(uuid,text,text,text),public.arena_label_entry(uuid,text,text,text) to authenticated;

create function arena_private.prompt_metrics(
  p_start_day date,p_end_day date,p_round_id uuid default null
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
  if p_round_id is not null and not exists(select 1 from arena_private.rounds
    where id=p_round_id and canonical_day between p_start_day and p_end_day and status<>'draft') then
    raise exception 'ARENA_ROUND_NOT_FOUND' using errcode='22023';
  end if;
  -- All output uses one statement snapshot. Labels may be edited by an admin
  -- after publication, and are never presented as frozen prompt provenance.
  with rounds as materialized (
    select r.id,r.status='published' and coalesce(arena_private.available(r.id),false) as available
    from arena_private.rounds r
    where r.canonical_day between p_start_day and p_end_day and r.status<>'draft'
  ), choices as materialized (
    select c.*,a.round_id,r.available from arena_private.choices c
    join arena_private.attempts a on a.id=c.attempt_id join rounds r on r.id=a.round_id
  ), encounters as materialized (
    select c.attempt_id,c.position,c.neither_funny,
      e.id=c.selected_entry_id as won,
      coalesce(e.image_category,'Unlabeled') as category,
      coalesce(e.joke_technique,'Unlabeled') as technique,
      coalesce(e.prompt_label,'Chain '||nullif(e.source_snapshot->>'promptChainId',''),'Unattributed') as prompt
    from choices c cross join lateral (values(c.entry_a),(c.entry_b)) as shown(entry_id)
    join arena_private.entries e on e.id=shown.entry_id
    where c.available and c.comparison_type='same_image'
  ), categories as (
    select category as label,prompt,count(*) as shown,count(*) filter(where won) as wins,
      count(distinct(attempt_id,position)) filter(where neither_funny is not null) as rated,
      count(distinct(attempt_id,position)) filter(where neither_funny is true) as neither
    from encounters group by category,prompt
  ), techniques as (
    select technique as label,prompt,count(*) as shown,count(*) filter(where won) as wins,
      count(distinct(attempt_id,position)) filter(where neither_funny is not null) as rated,
      count(distinct(attempt_id,position)) filter(where neither_funny is true) as neither
    from encounters group by technique,prompt
  )
  select jsonb_build_object(
    'generatedAt',v_now,'startDay',p_start_day,'endDay',p_end_day,
    'feedback',jsonb_build_object(
      'comparisons',(select count(*) from choices),
      'ratedComparisons',(select count(*) from choices where neither_funny is not null),
      'neitherCount',(select count(*) from choices where neither_funny is true)),
    'imageCategories',(select coalesce(jsonb_agg(jsonb_build_object(
      'label',label,'promptLabel',prompt,'shown',shown,'wins',wins,
      'ratedComparisons',rated,'neitherCount',neither) order by label,prompt),'[]'::jsonb) from categories),
    'jokeTechniques',(select coalesce(jsonb_agg(jsonb_build_object(
      'label',label,'promptLabel',prompt,'shown',shown,'wins',wins,
      'ratedComparisons',rated,'neitherCount',neither) order by label,prompt),'[]'::jsonb) from techniques),
    'entries',(select coalesce(jsonb_agg(jsonb_build_object(
      'entryId',e.id,'imageCategory',e.image_category,'jokeTechnique',e.joke_technique,
      'promptLabel',e.prompt_label,'sourcePromptChainId',e.source_snapshot->>'promptChainId') order by e.slot),'[]'::jsonb)
      from arena_private.entries e join rounds r on r.id=e.round_id
      where e.round_id=p_round_id and r.available)
  ) into v_payload;
  return v_payload;
end $$;
create function public.arena_prompt_metrics(
  p_start_day date,p_end_day date,p_round_id uuid default null
) returns jsonb
language sql security invoker set search_path='' as $$
  select arena_private.prompt_metrics(p_start_day,p_end_day,p_round_id)
$$;
revoke all on function arena_private.prompt_metrics(date,date,uuid),public.arena_prompt_metrics(date,date,uuid) from public,anon,authenticated;
grant execute on function arena_private.prompt_metrics(date,date,uuid),public.arena_prompt_metrics(date,date,uuid) to authenticated;
comment on function public.arena_prompt_metrics(date,date,uuid) is
  'Superadmin-only relative caption preference by editable image-category/technique and prompt label. Neither feedback excludes legacy NULL ratings; breakdowns use same-image encounters only.';

create or replace function arena_private.export_preferences(p_round_id uuid default null) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform arena_private.require_superadmin();
  return (select coalesce(jsonb_agg(row_data order by accepted_at),'[]') from (
    select c.accepted_at,jsonb_build_object('participantId',a.profile_id,'roundId',a.round_id,'attemptId',a.id,
      'position',c.position,'comparisonType',c.comparison_type,'acceptedAt',c.accepted_at,'completed',a.completed_at is not null,
      'neitherFunny',c.neither_funny,
      'displayedEntryIds',jsonb_build_array(c.entry_a,c.entry_b),'chosen',jsonb_build_object('entryId',w.id,'captionId',w.caption_id,'imageId',w.image_id,'imageUrl',w.image_url,'caption',w.caption_text,'source',w.source_snapshot,
        'labels',jsonb_build_object('imageCategory',w.image_category,'jokeTechnique',w.joke_technique,'promptLabel',w.prompt_label)),
      'rejected',jsonb_build_object('entryId',l.id,'captionId',l.caption_id,'imageId',l.image_id,'imageUrl',l.image_url,'caption',l.caption_text,'source',l.source_snapshot,
        'labels',jsonb_build_object('imageCategory',l.image_category,'jokeTechnique',l.joke_technique,'promptLabel',l.prompt_label))) row_data
    from arena_private.choices c join arena_private.attempts a on a.id=c.attempt_id
    join arena_private.entries w on w.id=c.selected_entry_id
    join arena_private.entries l on l.id=case when c.selected_entry_id=c.entry_a then c.entry_b else c.entry_a end
    where (p_round_id is null or a.round_id=p_round_id) and arena_private.available(a.round_id)
      and exists(select 1 from arena_private.rounds r where r.id=a.round_id and r.status='published')
  ) preferences);
end $$;
notify pgrst,'reload schema';
commit;
