-- The init migration gave admin or moderator to any sign-up email with +supaadmin@ or +supamod@,
-- copied the email into the public username, and left search_path open on both SECURITY DEFINER
-- functions. Replace both functions, so a project that already applied it gets the fix too.

-- authorize with role-based access control (RBAC)
create or replace function public.authorize(
  requested_permission app_permission,
  user_id uuid
)
returns boolean as $$
declare
  bind_permissions int;
begin
  select count(*)
  from public.role_permissions
  inner join public.user_roles on role_permissions.role = user_roles.role
  where role_permissions.permission = authorize.requested_permission
    and user_roles.user_id = authorize.user_id
  into bind_permissions;
  
  return bind_permissions > 0;
end;
$$ language plpgsql security definer set search_path = '';

-- inserts a row into public.users
-- The username is a placeholder, not the email, because every signed-in user can read
-- public.users. No role comes from the sign-up data. To make a user an admin or a moderator,
-- run this as the database owner:
--   insert into public.user_roles (user_id, role) values ('<user id>', 'admin');
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.users (id, username)
  values (new.id, 'user-' || left(new.id::text, 8));

  return new;
end;
$$ language plpgsql security definer set search_path = '';

-- Every signed-in user can read public.users, so remove emails that the old trigger copied there.
update public.users
set username = 'user-' || left(id::text, 8)
where username like '%@%';
