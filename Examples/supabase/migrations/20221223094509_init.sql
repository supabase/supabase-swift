create table todos(
    id uuid default uuid_generate_v4() primary key not null,
    description text not null,
    is_complete boolean not null,
    created_at timestamptz default (now() at time zone 'utc'::text) not null,
    owner_id uuid references auth.users(id) not null
);

alter table todos enable row level security;

create policy "Allow access to owner only" on todos as permissive
    for all to authenticated
        using (auth.uid() = owner_id)
        with check (auth.uid() = owner_id);

-- Storage
-- Each signed-in user sees only the buckets and objects they own. Storage sets owner_id to the
-- user ID from the JWT. Objects go only into buckets the user owns.
create policy "Allow users to create their own buckets." on storage.buckets
    for insert to authenticated
        with check (owner_id = (select auth.uid())::text);

create policy "Allow users to list their own buckets." on storage.buckets
    for select to authenticated
        using (owner_id = (select auth.uid())::text);

create policy "Allow users to upload objects to their own buckets." on storage.objects
    for insert to authenticated
        with check (
            owner_id = (select auth.uid())::text
            and exists (
                select 1 from storage.buckets b
                where b.id = bucket_id and b.owner_id = (select auth.uid())::text
            )
        );

create policy "Allow users to list their own objects." on storage.objects
    for select to authenticated
        using (owner_id = (select auth.uid())::text);
