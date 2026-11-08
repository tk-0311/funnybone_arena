-- Exercise the existing favorite action's database path without changing user data.
begin;
set local statement_timeout='15s';
do $test$
declare
  fixture_user uuid:=gen_random_uuid();
  other_user uuid:=gen_random_uuid();
  caption uuid; saved_id bigint; rows_changed bigint;
begin
  select c.id into caption from public.captions c join public.images i on i.id=c.image_id
    where c.is_public is true and (i.is_public is true or i.is_common_use is true) limit 1;
  if caption is null then raise exception 'An eligible public caption is required'; end if;
  insert into auth.users(id,email,is_anonymous) values
    (fixture_user,fixture_user::text||'@arena-test.invalid',false),
    (other_user,other_user::text||'@arena-test.invalid',false);
  insert into public.profiles(id,created_by_user_id,modified_by_user_id)
    values(fixture_user,fixture_user,fixture_user),(other_user,other_user,other_user)
    on conflict(id) do nothing;
  perform set_config('request.jwt.claim.sub',fixture_user::text,true);
  set local role authenticated;
  insert into public.caption_saves(caption_id,profile_id,created_by_user_id,modified_by_user_id)
    values(caption,fixture_user,fixture_user,fixture_user)
    on conflict(id) do update set caption_id=excluded.caption_id returning id into saved_id;
  if saved_id is null or not exists(select 1 from public.caption_saves where id=saved_id)
    then raise exception 'Favorite insert/read failed'; end if;
  perform set_config('request.jwt.claim.sub',other_user::text,true);
  if exists(select 1 from public.caption_saves where id=saved_id)
    then raise exception 'Other user can read the favorite'; end if;
  delete from public.caption_saves where id=saved_id;
  get diagnostics rows_changed=row_count;
  if rows_changed<>0 then raise exception 'Other user can delete the favorite'; end if;
  perform set_config('request.jwt.claim.sub',fixture_user::text,true);
  delete from public.caption_saves where id=saved_id;
  get diagnostics rows_changed=row_count;
  if rows_changed<>1 then raise exception 'Favorite could not be removed by its owner'; end if;
  reset role;
end $test$;
select 'Favorite insert/read/isolation/delete checks passed; fixture data rolled back.' as result;
rollback;
