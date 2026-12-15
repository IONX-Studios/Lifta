-- Crew: friends by code, and a feed of finished workouts that only friends can see.
-- Runs after lifta_initial, which made profiles, blocks, reports and shared_workouts.

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

-- Friend codes live apart from profiles, so nobody can list other people's.
create table public.friend_codes (
  owner uuid primary key references public.profiles (id) on delete cascade,
  code text not null unique default upper(left(replace(gen_random_uuid()::text, '-', ''), 10))
);

create table public.friendships (
  requester uuid not null references public.profiles (id) on delete cascade,
  addressee uuid not null references public.profiles (id) on delete cascade,
  accepted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (requester, addressee),
  check (requester <> addressee)
);
create unique index friendships_pair on public.friendships (least(requester, addressee), greatest(requester, addressee));
create index friendships_addressee on public.friendships (addressee);

create table public.posts (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 80),
  started_at timestamptz not null,
  minutes int not null check (minutes between 0 and 1440),
  sets int not null check (sets between 1 and 500),
  volume bigint not null default 0 check (volume >= 0),
  exercises jsonb not null default '[]' check (jsonb_typeof(exercises) = 'array' and pg_column_size(exercises) < 20000),
  created_at timestamptz not null default now(),
  unique (owner, started_at)
);
create index posts_recent on public.posts (created_at desc);

create table public.reactions (
  post uuid not null references public.posts (id) on delete cascade,
  owner uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post, owner)
);
create index reactions_owner on public.reactions (owner);

create table public.post_reports (
  post uuid not null references public.posts (id) on delete cascade,
  reporter uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post, reporter)
);
create index post_reports_reporter on public.post_reports (reporter);

alter table public.friend_codes enable row level security;
alter table public.friendships enable row level security;
alter table public.posts enable row level security;
alter table public.reactions enable row level security;
alter table public.post_reports enable row level security;

-- Friends = accepted, and neither side has blocked the other.
create function private.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.friendships f
    where f.accepted and ((f.requester = a and f.addressee = b) or (f.requester = b and f.addressee = a))
  ) and not exists (
    select 1 from public.blocks x
    where (x.blocker = a and x.blocked = b) or (x.blocker = b and x.blocked = a)
  )
$$;
revoke execute on function private.are_friends(uuid, uuid) from public, anon;
grant execute on function private.are_friends(uuid, uuid) to authenticated;

create policy "own code" on public.friend_codes for select to authenticated using (owner = (select auth.uid()));

-- Requests are only made through request_friend, so there is no insert policy.
create policy "my friendships" on public.friendships for select to authenticated
  using ((select auth.uid()) in (requester, addressee));
create policy "accept a request" on public.friendships for update to authenticated
  using (addressee = (select auth.uid())) with check (addressee = (select auth.uid()));
create policy "remove a friend" on public.friendships for delete to authenticated
  using ((select auth.uid()) in (requester, addressee));

create policy "mine and my friends'" on public.posts for select to authenticated
  using (owner = (select auth.uid()) or private.are_friends((select auth.uid()), owner));
create policy "post my own" on public.posts for insert to authenticated with check (owner = (select auth.uid()));
create policy "delete my own" on public.posts for delete to authenticated using (owner = (select auth.uid()));

-- The subselect is filtered by the posts policy, so you can only react to and report what you can see.
create policy "reactions on visible posts" on public.reactions for select to authenticated
  using (exists (select 1 from public.posts p where p.id = post));
create policy "react as me" on public.reactions for insert to authenticated
  with check (owner = (select auth.uid()) and exists (select 1 from public.posts p where p.id = post));
create policy "undo my reaction" on public.reactions for delete to authenticated using (owner = (select auth.uid()));

create policy "report a visible post" on public.post_reports for insert to authenticated
  with check (reporter = (select auth.uid()) and exists (select 1 from public.posts p where p.id = post));

-- Every profile gets a code.
create function private.make_friend_code() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.friend_codes (owner) values (new.id) on conflict do nothing;
  return new;
end $$;
revoke execute on function private.make_friend_code() from public, anon, authenticated;
create trigger profiles_friend_code after insert on public.profiles for each row execute function private.make_friend_code();
insert into public.friend_codes (owner) select id from public.profiles on conflict do nothing;

-- 'sent', 'friends' or 'not_found'. A block looks the same as a wrong code.
create function public.request_friend(friend_code text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  me uuid := auth.uid();
  them uuid;
  have public.friendships;
begin
  if me is null then raise exception 'not signed in'; end if;
  select owner into them from public.friend_codes where code = upper(trim(friend_code));
  if them is null or them = me or exists (
    select 1 from public.blocks x where (x.blocker = me and x.blocked = them) or (x.blocker = them and x.blocked = me)
  ) then return 'not_found'; end if;

  select * into have from public.friendships f
    where (f.requester = me and f.addressee = them) or (f.requester = them and f.addressee = me);
  if found then
    if have.accepted then return 'friends'; end if;
    if have.requester = me then return 'sent'; end if;
    update public.friendships set accepted = true where requester = them and addressee = me; -- they asked first
    return 'friends';
  end if;
  if (select count(*) from public.friendships f where f.requester = me and not f.accepted) >= 50 then
    raise exception 'Too many open requests.';
  end if;
  insert into public.friendships (requester, addressee) values (me, them) on conflict do nothing;
  return 'sent';
end $$;

-- The App Store requires deleting an account from inside the app. Everything else goes with it.
create function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  delete from auth.users where id = auth.uid();
end $$;

revoke execute on function public.request_friend(text), public.delete_account() from public, anon;
grant execute on function public.request_friend(text), public.delete_account() to authenticated;

-- These older links would stop an account from being deleted.
alter table public.blocks drop constraint if exists blocks_blocker_fkey, drop constraint if exists blocks_blocked_fkey,
  add constraint blocks_blocker_fkey foreign key (blocker) references auth.users (id) on delete cascade,
  add constraint blocks_blocked_fkey foreign key (blocked) references auth.users (id) on delete cascade;
alter table public.reports drop constraint if exists reports_reporter_fkey,
  add constraint reports_reporter_fkey foreign key (reporter) references auth.users (id) on delete cascade;
alter table public.shared_workouts drop constraint if exists shared_workouts_sender_fkey, drop constraint if exists shared_workouts_recipient_fkey,
  add constraint shared_workouts_sender_fkey foreign key (sender) references auth.users (id) on delete cascade,
  add constraint shared_workouts_recipient_fkey foreign key (recipient) references auth.users (id) on delete cascade;

-- Signed-in people get exactly what the app uses; signed-out people get nothing. Row-level security narrows it further.
revoke all on public.friend_codes, public.friendships, public.posts, public.reactions, public.post_reports from anon, authenticated;
grant select on public.friend_codes to authenticated;
grant select, delete on public.friendships to authenticated;
grant update (accepted) on public.friendships to authenticated;
grant select, insert, delete on public.posts, public.reactions to authenticated;
grant insert on public.post_reports to authenticated;
grant select, insert, update on public.profiles to authenticated;
grant select, insert, delete on public.blocks to authenticated;
