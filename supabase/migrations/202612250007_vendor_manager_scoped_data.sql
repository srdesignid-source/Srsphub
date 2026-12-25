-- Vendor-only manager RPCs and RLS for tables shown in Vendor Workspace.
-- These functions expose vendor-linked jobs only, not the full SRSP Hub order database.

create or replace function public.vendor_portal_admin_get_jobs()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_jobs jsonb;
begin
  if auth.uid() is null or not public.orderhub_can_manage_vendor_portal() then
    raise exception 'Akun tidak memiliki izin mengelola Vendor Workspace.';
  end if;
  select coalesce(jsonb_agg(to_jsonb(j) || jsonb_build_object(
    'job_archived_at',j.vendor_archived_at,
    'job_print_count',j.print_count,
    'job_last_printed_at',j.last_printed_at,
    'order',jsonb_build_object('id',o.id,'order_no',o.order_no,'customer_name',o.customer_name,
      'order_title',o.order_title,'order_type',o.order_type,'quantity',o.quantity,'deadline',o.deadline,
      'status',o.status,'archived_at',o.archived_at,'created_at',o.created_at),
    'partner',jsonb_build_object('id',p.id,'name',p.name,'partner_type',p.partner_type,
      'service_types',p.service_types,'is_active',p.is_active)
  ) order by (j.vendor_archived_at is not null),o.deadline nulls last,j.created_at desc),'[]'::jsonb)
  into v_jobs
  from public.order_vendor_jobs j
  join public.orders o on o.id=j.order_id
  join public.orderhub_partners p on p.id=j.partner_id;
  return v_jobs;
end;
$$;

create or replace function public.vendor_portal_admin_get_partners()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_partners jsonb;
begin
  if auth.uid() is null or not public.orderhub_can_manage_vendor_portal() then
    raise exception 'Akun tidak memiliki izin mengelola Vendor Workspace.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'partner_type',p.partner_type,
    'service_types',p.service_types,'is_active',p.is_active) order by p.name),'[]'::jsonb)
  into v_partners from public.orderhub_partners p where p.partner_type='vendor';
  return v_partners;
end;
$$;

create or replace function public.vendor_portal_admin_get_order_attachments()
returns table(job_id uuid,order_id uuid,attachment_id uuid,storage_path text,file_name text,mime_type text,file_size bigint,created_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.orderhub_can_manage_vendor_portal() then
    raise exception 'Akun tidak memiliki izin mengelola Vendor Workspace.';
  end if;
  return query
  select distinct j.id,a.order_id,a.id,a.storage_path,a.file_name,a.mime_type,a.file_size,a.created_at
  from public.order_attachments a join public.order_vendor_jobs j on j.order_id=a.order_id;
end;
$$;
revoke all on function public.vendor_portal_admin_get_jobs() from public,anon;
revoke all on function public.vendor_portal_admin_get_partners() from public,anon;
revoke all on function public.vendor_portal_admin_get_order_attachments() from public,anon;
grant execute on function public.vendor_portal_admin_get_jobs() to authenticated;
grant execute on function public.vendor_portal_admin_get_partners() to authenticated;
grant execute on function public.vendor_portal_admin_get_order_attachments() to authenticated;

drop policy if exists vendor_portal_bills_admin_all on public.vendor_portal_bills;
create policy vendor_portal_bills_admin_all on public.vendor_portal_bills
  for all to authenticated using (public.orderhub_can_manage_vendor_portal())
  with check (public.orderhub_can_manage_vendor_portal());
drop policy if exists vendor_portal_bills_select on public.vendor_portal_bills;
create policy vendor_portal_bills_select on public.vendor_portal_bills
  for select to authenticated using (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_payments_admin_all on public.vendor_portal_payments;
create policy vendor_portal_payments_admin_all on public.vendor_portal_payments
  for all to authenticated using (public.orderhub_can_manage_vendor_portal())
  with check (public.orderhub_can_manage_vendor_portal());
drop policy if exists vendor_portal_payments_select on public.vendor_portal_payments;
create policy vendor_portal_payments_select on public.vendor_portal_payments
  for select to authenticated using (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_notes_insert on public.vendor_portal_notes;
create policy vendor_portal_notes_insert on public.vendor_portal_notes
  for insert to authenticated with check (
    author_id=auth.uid() and public.vendor_portal_job_matches(job_id,order_id,partner_id)
    and ((public.orderhub_can_manage_vendor_portal() and author_role='admin')
      or (public.vendor_portal_is_assigned(job_id) and author_role='vendor'))
  );
drop policy if exists vendor_portal_notes_select on public.vendor_portal_notes;
create policy vendor_portal_notes_select on public.vendor_portal_notes
  for select to authenticated using (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_print_log_select on public.vendor_portal_print_log;
create policy vendor_portal_print_log_select on public.vendor_portal_print_log
  for select to authenticated using (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_settings_admin_all on public.vendor_portal_settings;
create policy vendor_portal_settings_admin_all on public.vendor_portal_settings
  for all to authenticated using (public.orderhub_can_manage_vendor_portal())
  with check (public.orderhub_can_manage_vendor_portal());

drop policy if exists vendor_portal_read_assigned_order_references on storage.objects;
create policy vendor_portal_read_assigned_order_references on storage.objects
  for select to authenticated using (
    bucket_id='order-references' and exists (
      select 1 from public.order_attachments a
      join public.order_vendor_jobs j on j.order_id=a.order_id
      where a.storage_path=objects.name
        and (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(j.id))
    )
  );
