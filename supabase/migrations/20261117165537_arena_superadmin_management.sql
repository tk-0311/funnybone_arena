-- Arena management follows the existing profiles.is_superadmin flag.
-- Runtime callers continue to use their own authenticated JWTs.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';

-- Existing profile policies allow users to edit their own rows. Protect the role
-- flag while preserving those ordinary profile edits and trusted database updates.
create function arena_private.protect_superadmin_flag() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if current_user in ('anon','authenticated') then
    if tg_op='INSERT' then
      if new.is_superadmin is true then
        raise exception 'SUPERADMIN_FLAG_WRITE_FORBIDDEN' using errcode='42501';
      end if;
    elsif new.is_superadmin is distinct from old.is_superadmin then
      raise exception 'SUPERADMIN_FLAG_WRITE_FORBIDDEN' using errcode='42501';
    end if;
  end if;
  return new;
end $$;
revoke all on function arena_private.protect_superadmin_flag() from public,anon,authenticated;
create trigger profiles_protect_superadmin_flag
before insert or update of is_superadmin on public.profiles
for each row execute function arena_private.protect_superadmin_flag();

create function arena_private.require_superadmin() returns uuid
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_user();
begin
  if not exists (
    select 1 from public.profiles where id=v_user and is_superadmin is true
  ) then
    raise exception 'ARENA_SUPERADMIN_REQUIRED' using errcode='42501';
  end if;
  return v_user;
end $$;
revoke all on function arena_private.require_superadmin() from public,anon,authenticated;

-- Preserve the existing RPC implementations and grants; replace their authorization gate.
create or replace function arena_private.publish_round(p_day date,p_caption_ids uuid[]) returns uuid
language plpgsql security definer set search_path='' as $$
declare v_user uuid := arena_private.require_superadmin(); v_round uuid; v_valid integer; v_images integer;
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

create or replace function arena_private.content_candidates() returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform arena_private.require_superadmin();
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

create or replace function arena_private.export_preferences(p_round_id uuid default null) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  perform arena_private.require_superadmin();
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

-- No accounts are promoted: access comes only from the existing profile flag.
drop function arena_private.require_maintainer();
drop table arena_private.maintainers;

notify pgrst, 'reload schema';
commit;
