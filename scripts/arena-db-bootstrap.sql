-- Minimal compatibility fixture ONLY for an empty, isolated arena_isolated_test DB.
do $$ begin
  if current_database()<>'arena_isolated_test' then raise exception 'Use an isolated arena_isolated_test database'; end if;
end $$;
create role anon nologin;
create role authenticated nologin;
create schema auth;
create table auth.users(id uuid primary key, is_anonymous boolean not null default false, email text);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
grant usage on schema auth to authenticated,anon;
grant execute on function auth.uid() to authenticated,anon;
create table public.profiles(id uuid primary key references auth.users(id) on delete cascade,
  created_by_user_id uuid,modified_by_user_id uuid,is_superadmin boolean not null default false);
-- Match the hosted project's own-profile CRUD boundary for role-escalation tests.
alter table public.profiles enable row level security;
create policy own_profile_read on public.profiles for select to authenticated using (id=auth.uid());
create policy own_profile_insert on public.profiles for insert to authenticated with check (id=auth.uid());
create policy own_profile_update on public.profiles for update to authenticated using (id=auth.uid()) with check (id=auth.uid());
grant select,insert,update on public.profiles to authenticated;
create table public.images(id uuid primary key, url text, image_description text, is_public boolean, is_common_use boolean);
create table public.captions(id uuid primary key, image_id uuid references public.images(id) on delete cascade,
  content text, is_public boolean, caption_request_id bigint, llm_prompt_chain_id bigint, humor_flavor_id bigint,
  profile_id uuid references public.profiles(id),created_by_user_id uuid references public.profiles(id),
  modified_by_user_id uuid references public.profiles(id),metadata jsonb,
  like_count integer not null default 0);
create table public.caption_votes(id uuid primary key, vote_value integer);
insert into auth.users(id,is_anonymous) values
  ('00000000-0000-4000-8000-000000000001',false),
  ('00000000-0000-4000-8000-000000000002',false),
  ('00000000-0000-4000-8000-000000000003',true);
insert into public.profiles(id) select id from auth.users;
insert into public.images select
  ('10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
  'https://example.test/image-'||n||'.jpg','Fixture image '||n,true,true from generate_series(1,28) n;
insert into public.captions(id,image_id,content,is_public)
  select ('20000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,
  ('10000000-0000-4000-8000-'||lpad(((n+1)/2)::text,12,'0'))::uuid,'Fixture caption '||n,true
  from generate_series(1,56) n;
