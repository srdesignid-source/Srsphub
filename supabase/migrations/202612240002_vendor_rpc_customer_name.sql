-- SRSP Vendor Workspace V2.1: return customer name to the assigned vendor portal.
drop function if exists public.vendor_portal_my_jobs();
create function public.vendor_portal_my_jobs()
returns table (
  job_id uuid, order_id uuid, order_no text, customer_name text, order_type text,
  order_title text, quantity integer, deadline date, order_status text,
  archived_at timestamptz, partner_id uuid, partner_name text, job_type text,
  setting_status text, delivery_status text, file_version text, job_notes text,
  job_created_at timestamptz
)
language sql stable security definer set search_path = public, pg_temp
as $$
  select j.id, o.id, o.order_no, o.customer_name, o.order_type, o.order_title,
         o.quantity, o.deadline, o.status, o.archived_at, j.partner_id,
         j.partner_name_snapshot, j.job_type, j.setting_status, j.delivery_status,
         j.file_version, j.notes, j.created_at
  from public.order_vendor_jobs j
  join public.orders o on o.id = j.order_id
  join public.vendor_portal_accounts a on a.partner_id = j.partner_id
  where a.user_id = auth.uid() and a.is_active
  order by o.deadline nulls last, j.created_at desc;
$$;
revoke all on function public.vendor_portal_my_jobs() from public, anon;
grant execute on function public.vendor_portal_my_jobs() to authenticated;
