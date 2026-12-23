-- SRSP Vendor Workspace V1.2: allow assigned vendor to preview order reference images privately.
create or replace function public.vendor_portal_my_order_attachments()
returns table (
  job_id uuid, order_id uuid, attachment_id uuid, storage_path text,
  file_name text, mime_type text, file_size bigint, created_at timestamptz
)
language sql stable security definer set search_path = public, pg_temp
as $$
  select distinct j.id, a.order_id, a.id, a.storage_path, a.file_name, a.mime_type, a.file_size, a.created_at
  from public.order_attachments a
  join public.order_vendor_jobs j on j.order_id = a.order_id
  join public.vendor_portal_accounts va on va.partner_id = j.partner_id
  where va.user_id = auth.uid() and va.is_active;
$$;
revoke all on function public.vendor_portal_my_order_attachments() from public, anon;
grant execute on function public.vendor_portal_my_order_attachments() to authenticated;

drop policy if exists vendor_portal_read_assigned_order_references on storage.objects;
create policy vendor_portal_read_assigned_order_references on storage.objects
for select to authenticated
using (
  bucket_id = 'order-references'
  and exists (
    select 1
    from public.order_attachments a
    join public.order_vendor_jobs j on j.order_id = a.order_id
    join public.vendor_portal_accounts va on va.partner_id = j.partner_id
    where a.storage_path = storage.objects.name
      and va.user_id = auth.uid()
      and va.is_active
  )
);
