-- Run after stub.sql and the migration, with ON_ERROR_STOP. Any failed check raises.
-- a1 and b2 become friends, c3 is a stranger.
create function pg_temp.be(who text) returns void language sql as $$
  select set_config('request.uid', case who when 'a' then '00000000-0000-0000-0000-0000000000a1' when 'b' then '00000000-0000-0000-0000-0000000000b2'
                                            when 'c' then '00000000-0000-0000-0000-0000000000c3' else '' end, false) $$;
create function pg_temp.ok(pass boolean, what text) returns void language plpgsql as $$
begin if pass is not true then raise exception 'FAILED: %', what; end if; raise notice 'ok: %', what; end $$;
-- True when the statement is refused.
create function pg_temp.refused(q text) returns boolean language plpgsql as $$
begin execute q; return false; exception when insufficient_privilege then return true; end $$;

insert into auth.users values ('00000000-0000-0000-0000-0000000000a1'), ('00000000-0000-0000-0000-0000000000b2'), ('00000000-0000-0000-0000-0000000000c3');
select pg_temp.ok((select bool_and(relrowsecurity) from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r'), 'row-level security is on for every table');

set role authenticated;
select pg_temp.be('a'); insert into profiles (id, name) values (auth.uid(), 'Ann');
select pg_temp.be('b'); insert into profiles (id, name) values (auth.uid(), 'Ben');
select pg_temp.be('c'); insert into profiles (id, name) values (auth.uid(), 'Cal');
select pg_temp.ok((select count(*) = 1 from friend_codes), 'only my own friend code is visible');
select pg_temp.ok(pg_temp.refused($q$insert into profiles (id, name) values ('00000000-0000-0000-0000-0000000000d4', 'Fake')$q$), 'no profile for someone else');

reset role;
select code as ben from friend_codes where owner = '00000000-0000-0000-0000-0000000000b2' \gset
set role authenticated;

select pg_temp.be('a');
select pg_temp.ok(request_friend('WRONG') = 'not_found', 'wrong code');
select pg_temp.ok(request_friend(lower(:'ben')) = 'sent', 'request sent');
select pg_temp.ok(request_friend(:'ben') = 'sent', 'asking twice changes nothing');
select pg_temp.ok(pg_temp.refused($q$insert into friendships (requester, addressee, accepted) values ('00000000-0000-0000-0000-0000000000c3', auth.uid(), true)$q$), 'friendships cannot be forged');
update friendships set accepted = true;
select pg_temp.ok((select not accepted from friendships), 'the one asking cannot accept for the other');

select pg_temp.be('b'); insert into posts (name, started_at, minutes, sets, exercises) values ('Push A', now(), 60, 12, '[{"exercise":"Bench","sets":3}]');
select pg_temp.be('a'); select pg_temp.ok((select count(*) = 0 from posts), 'no posts before they accept');
select pg_temp.be('b'); update friendships set accepted = true;
select pg_temp.ok(pg_temp.refused($q$update friendships set requester = auth.uid()$q$), 'only accepted can change');
select pg_temp.be('a'); select pg_temp.ok((select count(*) = 1 from posts), 'a friend sees the post');
insert into reactions (post) select id from posts;
insert into post_reports (post) select id from posts;
select pg_temp.ok(pg_temp.refused('select * from post_reports'), 'reports cannot be read');
select pg_temp.ok(pg_temp.refused($q$insert into posts (owner, name, started_at, minutes, sets) values ('00000000-0000-0000-0000-0000000000b2', 'x', now(), 1, 1)$q$), 'no posting as someone else');
delete from posts;
select pg_temp.ok((select count(*) = 1 from posts), 'a friend cannot delete the post');

reset role; select id as post from posts \gset
set role authenticated;
select pg_temp.be('c');
select pg_temp.ok((select count(*) = 0 from posts) and (select count(*) = 0 from reactions) and (select count(*) = 0 from friendships), 'a stranger sees nothing');
select pg_temp.ok(pg_temp.refused(format('insert into reactions (post) values (%L)', :'post')), 'a stranger cannot react');

select pg_temp.be('b'); insert into blocks (blocked) values ('00000000-0000-0000-0000-0000000000a1');
select pg_temp.be('a'); select pg_temp.ok((select count(*) = 0 from posts), 'blocking hides posts');
select pg_temp.ok(request_friend(:'ben') = 'not_found', 'a blocked person cannot ask again');

select pg_temp.be('b'); select delete_account();
reset role;
select pg_temp.ok((select count(*) = 0 from posts) and (select count(*) = 0 from friendships) and (select count(*) = 2 from profiles), 'deleting an account removes everything of theirs');

set role anon; select pg_temp.be('');
select pg_temp.ok(pg_temp.refused('select * from posts') and pg_temp.refused('select * from friend_codes') and pg_temp.refused($q$select request_friend('x')$q$), 'signed-out people get nothing');
