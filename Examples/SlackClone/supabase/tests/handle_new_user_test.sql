begin;

create extension if not exists pgtap with schema extensions;

select no_plan();

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'alice+supaadmin@example.com'),
  ('00000000-0000-0000-0000-00000000000b', 'bob+supamod@example.com');

select is_empty(
  $$ select 1 from public.user_roles
     where user_id in (
       '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b'
     ) $$,
  'a sign-up email does not grant a role'
);

select is(
  (select count(*) from public.users
   where id in (
     '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-00000000000b'
   )),
  2::bigint,
  'a sign-up creates a public user'
);

select is_empty(
  $$ select 1 from public.users where username like '%@%' $$,
  'the public username does not hold the email'
);

select is(
  (select array_agg(p.proname::text order by p.proname)
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.prosecdef
     and exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%')),
  array['authorize', 'handle_new_user'],
  'security definer functions pin search_path'
);

insert into public.user_roles (user_id, role)
values ('00000000-0000-0000-0000-00000000000b', 'moderator');

select ok(
  public.authorize('messages.delete', '00000000-0000-0000-0000-00000000000b'),
  'a role inserted by the database owner still grants its permission'
);

select ok(
  not public.authorize('messages.delete', '00000000-0000-0000-0000-00000000000a'),
  'a user without a role gets no permission'
);

select * from finish();

rollback;
