-- The init migration let every signed-in user list every bucket and object, and upload to any
-- bucket. Replace those policies, so a project that already applied it gets the fix too.
drop policy if exists "Allow authenticated users to create buckets." on storage.buckets;
drop policy if exists "Allow authenticated users to list buckets." on storage.buckets;
drop policy if exists "Allow authenticated users to upload objects." on storage.objects;
drop policy if exists "Allow authenticated users to list objects." on storage.objects;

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
