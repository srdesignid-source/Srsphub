-- SRSP Vendor Workspace V1.4: explicit fabric material field for each vendor job.
-- Additive only; existing orders and payment records remain untouched.
alter table public.order_vendor_jobs
  add column if not exists fabric_material text not null default '';

create or replace function public.vendor_portal_admin_set_material(p_job_id uuid, p_material text)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if not public.orderhub_can_manage_work() then
    raise exception 'Hanya manager/admin SRSP yang dapat mengubah bahan kain.';
  end if;
  update public.order_vendor_jobs
  set fabric_material = left(coalesce(p_material,''),500),
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_job_id;
  if not found then raise exception 'Pekerjaan tidak ditemukan.'; end if;
end;
$$;
revoke all on function public.vendor_portal_admin_set_material(uuid,text) from public, anon;
grant execute on function public.vendor_portal_admin_set_material(uuid,text) to authenticated;

drop function if exists public.vendor_portal_my_jobs();
create function public.vendor_portal_my_jobs()
returns table (
  job_id uuid, order_id uuid, order_no text, order_type text, quantity integer,
  deadline date, order_status text, archived_at timestamptz, partner_id uuid,
  partner_name text, job_type text, setting_status text, delivery_status text,
  file_version text, job_notes text, job_created_at timestamptz,
  job_archived_at timestamptz, job_print_count integer, job_last_printed_at timestamptz,
  order_title text, customer_name text, fabric_material text
)
language sql stable security definer set search_path = public, pg_temp
as $$
  select j.id, o.id, o.order_no, o.order_type, o.quantity, o.deadline, o.status,
         o.archived_at, j.partner_id, j.partner_name_snapshot, j.job_type,
         j.setting_status, j.delivery_status, j.file_version, j.notes, j.created_at,
         j.vendor_archived_at, j.print_count, j.last_printed_at,
         o.order_title, o.customer_name, j.fabric_material
  from public.order_vendor_jobs j
  join public.orders o on o.id = j.order_id
  join public.vendor_portal_accounts a on a.partner_id = j.partner_id
  where a.user_id = auth.uid() and a.is_active
  order by (j.vendor_archived_at is not null), o.deadline nulls last, j.created_at desc;
$$;
revoke all on function public.vendor_portal_my_jobs() from public, anon;
grant execute on function public.vendor_portal_my_jobs() to authenticated;
