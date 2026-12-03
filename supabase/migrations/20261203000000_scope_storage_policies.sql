-- The first examples migration let every signed-in user read and change every bucket and
-- object. Replace those policies, so a project that already applied it gets the fix too.
drop policy if exists "Authenticated users can create buckets" on storage.buckets;
drop policy if exists "Authenticated users can view buckets" on storage.buckets;
drop policy if exists "Authenticated users can update buckets" on storage.buckets;
drop policy if exists "Authenticated users can delete buckets" on storage.buckets;
drop policy if exists "Authenticated users can upload objects" on storage.objects;
drop policy if exists "Authenticated users can view objects" on storage.objects;
drop policy if exists "Authenticated users can update objects" on storage.objects;
drop policy if exists "Authenticated users can delete objects" on storage.objects;

-- Storage policies for the Examples app
-- Each signed-in user sees and changes only the buckets and objects they own. Storage sets
-- owner_id to the user ID from the JWT. Objects go only into buckets the user owns.
create policy "Users create their own buckets"
    on storage.buckets for insert
    to authenticated
    with check (owner_id = (select auth.uid())::text);

create policy "Users view their own buckets"
    on storage.buckets for select
    to authenticated
    using (owner_id = (select auth.uid())::text);

create policy "Users update their own buckets"
    on storage.buckets for update
    to authenticated
    using (owner_id = (select auth.uid())::text)
    with check (owner_id = (select auth.uid())::text);

create policy "Users delete their own buckets"
    on storage.buckets for delete
    to authenticated
    using (owner_id = (select auth.uid())::text);

create policy "Users upload objects to their own buckets"
    on storage.objects for insert
    to authenticated
    with check (
        owner_id = (select auth.uid())::text
        and exists (
            select 1 from storage.buckets b
            where b.id = bucket_id and b.owner_id = (select auth.uid())::text
        )
    );

create policy "Users view their own objects"
    on storage.objects for select
    to authenticated
    using (owner_id = (select auth.uid())::text);

create policy "Users update their own objects"
    on storage.objects for update
    to authenticated
    using (owner_id = (select auth.uid())::text)
    with check (
        owner_id = (select auth.uid())::text
        and exists (
            select 1 from storage.buckets b
            where b.id = bucket_id and b.owner_id = (select auth.uid())::text
        )
    );

create policy "Users delete their own objects"
    on storage.objects for delete
    to authenticated
    using (owner_id = (select auth.uid())::text);
