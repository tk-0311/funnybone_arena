begin;
create or replace function arena_private.available(p_round uuid) returns boolean
language sql stable security invoker set search_path='' as $$
  select count(*)=8 and count(distinct e.image_id)=4
    and bool_and(coalesce(c.image_id=e.image_id and c.is_public is true
      and c.content=e.caption_text and (i.is_public is true or i.is_common_use is true)
      and i.url=e.image_url,false))
  from arena_private.entries e
  join public.captions c on c.id=e.caption_id
  join public.images i on i.id=e.image_id where e.round_id=p_round
$$;
commit;
