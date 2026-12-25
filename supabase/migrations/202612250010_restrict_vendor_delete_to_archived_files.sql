-- Restrict permanent deletion in Vendor Workspace to manager-owned files that are
-- already archived, while preserving the existing manager feature for deleting active
-- source files via the established file-removal workflow.
-- SRSP Hub order-reference objects are not rows in vendor_portal_files and cannot be deleted here.

drop policy if exists vendor_portal_files_admin_update_delete on public.vendor_portal_files;
drop policy if exists vendor_portal_files_admin_update on public.vendor_portal_files;
create policy vendor_portal_files_admin_update
  on public.vendor_portal_files
  for update to authenticated
  using (public.orderhub_can_manage_vendor_portal())
  with check (public.orderhub_can_manage_vendor_portal());

drop policy if exists vendor_portal_files_admin_delete_archived_or_source on public.vendor_portal_files;
create policy vendor_portal_files_admin_delete_archived_or_source
  on public.vendor_portal_files
  for delete to authenticated
  using (
    public.orderhub_can_manage_vendor_portal()
    and (archived_at is not null or category='source')
  );

drop policy if exists vendor_portal_storage_update_delete on storage.objects;
drop policy if exists vendor_portal_storage_update on storage.objects;
create policy vendor_portal_storage_update
  on storage.objects
  for update to authenticated
  using (
    bucket_id='vendor-portal-private'
    and public.orderhub_can_manage_vendor_portal()
  )
  with check (
    bucket_id='vendor-portal-private'
    and public.orderhub_can_manage_vendor_portal()
  );

drop policy if exists vendor_portal_storage_delete_archived_or_source on storage.objects;
create policy vendor_portal_storage_delete_archived_or_source
  on storage.objects
  for delete to authenticated
  using (
    bucket_id='vendor-portal-private'
    and public.orderhub_can_manage_vendor_portal()
    and exists (
      select 1
      from public.vendor_portal_files f
      where f.storage_path=objects.name
        and (f.archived_at is not null or f.category='source')
    )
  );
