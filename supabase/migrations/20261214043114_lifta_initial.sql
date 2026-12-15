create table profiles (
  id uuid primary key references auth.users on delete cascade,
  name text not null check (char_length(name) between 1 and 40),
  created_at timestamptz default now()
);
create table clips (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references auth.users on delete cascade default auth.uid(),
  exercise text not null check (char_length(exercise) <= 80),
  path text not null,
  caption text check (char_length(caption) <= 200),
  hidden boolean default false,
  created_at timestamptz default now()
);
create table reports (
  id bigint generated always as identity primary key,
  clip uuid references clips on delete cascade,
  reporter uuid not null references auth.users default auth.uid(),
  reason text check (char_length(reason) <= 300),
  created_at timestamptz default now(),
  unique (clip, reporter)
);
create table blocks (
  blocker uuid references auth.users default auth.uid(),
  blocked uuid references auth.users,
  primary key (blocker, blocked)
);
create table shared_workouts (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references auth.users default auth.uid(),
  recipient uuid not null references auth.users,
  payload jsonb not null check (pg_column_size(payload) < 200000),
  created_at timestamptz default now()
);

alter table profiles enable row level security;
alter table clips enable row level security;
alter table reports enable row level security;
alter table blocks enable row level security;
alter table shared_workouts enable row level security;

create policy "profiles readable by signed-in" on profiles for select to authenticated using (true);
create policy "own profile" on profiles for all to authenticated using (id = auth.uid()) with check (id = auth.uid());

create policy "feed: visible, not blocked" on clips for select to authenticated
  using (not hidden and not exists (select 1 from blocks b where b.blocker = auth.uid() and b.blocked = clips.owner));
create policy "own clips" on clips for all to authenticated using (owner = auth.uid()) with check (owner = auth.uid());

create policy "report any clip" on reports for insert to authenticated with check (reporter = auth.uid());
create policy "own blocks" on blocks for all to authenticated using (blocker = auth.uid()) with check (blocker = auth.uid());

create policy "send" on shared_workouts for insert to authenticated with check (sender = auth.uid());
create policy "read mine" on shared_workouts for select to authenticated using (recipient = auth.uid() or sender = auth.uid());
create policy "delete received" on shared_workouts for delete to authenticated using (recipient = auth.uid());

create function hide_reported() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from reports where clip = new.clip) >= 3 then update clips set hidden = true where id = new.clip; end if;
  return new;
end $$;
create trigger reports_hide after insert on reports for each row execute function hide_reported();
