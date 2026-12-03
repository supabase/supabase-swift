begin;

create extension if not exists pgtap with schema extensions;

select no_plan();

create schema tests;
grant usage on schema tests to anon, authenticated;

create function tests.login(user_email text) returns void
language plpgsql as $$
declare
  uid uuid;
begin
  perform set_config('role', 'postgres', true);
  select id into strict uid from auth.users where email = user_email;
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', uid, 'email', user_email, 'role', 'authenticated')::text,
    true
  );
  perform set_config('role', 'authenticated', true);
end $$;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'a@example.com'),
  ('00000000-0000-0000-0000-00000000000b', 'b@example.com');

-- Buckets ---------------------------------------------------------------------

select tests.login('a@example.com');

select lives_ok(
  $$ insert into storage.buckets (id, name, owner_id)
     values ('bucket-a', 'bucket-a', '00000000-0000-0000-0000-00000000000a') $$,
  'user A creates a bucket'
);

select throws_ok(
  $$ insert into storage.buckets (id, name, owner_id)
     values ('bucket-x', 'bucket-x', '00000000-0000-0000-0000-00000000000b') $$,
  '42501',
  null,
  'user A cannot create a bucket owned by user B'
);

select lives_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('bucket-a', 'folder/a.txt', '00000000-0000-0000-0000-00000000000a') $$,
  'user A uploads to their bucket'
);

select is(
  (select count(*) from storage.objects where bucket_id = 'bucket-a'), 1::bigint,
  'user A lists their object'
);

select lives_ok(
  $$ insert into storage.buckets (id, name, owner_id)
     values ('bucket-a2', 'bucket-a2', '00000000-0000-0000-0000-00000000000a') $$,
  'user A creates a second bucket'
);

select tests.login('b@example.com');

select lives_ok(
  $$ insert into storage.buckets (id, name, owner_id)
     values ('bucket-b', 'bucket-b', '00000000-0000-0000-0000-00000000000b') $$,
  'user B creates a bucket'
);

select is(
  (select count(*) from storage.buckets where id = 'bucket-a'), 0::bigint,
  'user B cannot list the bucket of user A'
);

select is(
  (select count(*) from storage.objects where bucket_id = 'bucket-a'), 0::bigint,
  'user B cannot list the object of user A'
);

select throws_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('bucket-a', 'folder/b.txt', '00000000-0000-0000-0000-00000000000b') $$,
  '42501',
  null,
  'user B cannot upload to the bucket of user A'
);

-- Storage refuses SQL deletes unless this setting is on. The Storage API sets it.
set local storage.allow_delete_query = 'true';

select is_empty(
  $$ update storage.buckets set public = true where id = 'bucket-a' returning id $$,
  'user B cannot update the bucket of user A'
);

select is_empty(
  $$ update storage.objects set name = 'folder/moved.txt' where bucket_id = 'bucket-a' returning id $$,
  'user B cannot update the object of user A'
);

select is_empty(
  $$ delete from storage.objects where bucket_id = 'bucket-a' returning id $$,
  'user B cannot delete the object of user A'
);

select is_empty(
  $$ delete from storage.buckets where id = 'bucket-a' returning id $$,
  'user B cannot delete the bucket of user A'
);

select tests.login('a@example.com');

select is(
  (select count(*) from storage.objects where bucket_id = 'bucket-a' and name = 'folder/a.txt'),
  1::bigint,
  'the object of user A is still there'
);

select throws_ok(
  $$ update storage.objects set bucket_id = 'bucket-b'
     where bucket_id = 'bucket-a' and name = 'folder/a.txt' $$,
  '42501',
  null,
  'user A cannot move their object into the bucket of user B'
);

select lives_ok(
  $$ update storage.objects set bucket_id = 'bucket-a2'
     where bucket_id = 'bucket-a' and name = 'folder/a.txt' $$,
  'user A moves their object between their own buckets'
);

select isnt_empty(
  $$ delete from storage.objects where bucket_id = 'bucket-a2' returning id $$,
  'user A deletes their object'
);

-- The SELECT policy also hides rows from UPDATE and DELETE statements that use WHERE, so the
-- checks above do not isolate those policies. Check that each policy itself scopes by owner.
reset role;

select is_empty(
  $$ select policyname from pg_policies
     where schemaname = 'storage' and tablename in ('buckets', 'objects')
       and (coalesce(qual, '') || coalesce(with_check, '')) not like '%owner_id%' $$,
  'each storage policy scopes by owner'
);

select * from finish();

rollback;
