-- SRSP OrderHub vendor workspace enhancements
-- Applied to Supabase project SRSP PROJECT HUB (ztqnvuusizzsawpkgmcs).
-- Safe additive changes; existing orders, payments, vendor bills and files are retained.

alter table public.order_vendor_jobs add column if not exists manager_note text;
alter table public.orderhub_app_settings add column if not exists vendor_whatsapp_phone text not null default '082227006082';
alter table public.orders add column if not exists fabric_material text;
update public.order_vendor_jobs j set fabric_material = o.fabric_material from public.orders o where o.id = j.order_id and coalesce(j.fabric_material, '') = '' and coalesce(o.fabric_material, '') <> '';

create or replace function public.vendor_portal_admin_set_manager_note(p_job_id uuid, p_note text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.orderhub_can_manage_work() then
    raise exception 'Hanya manager/admin SRSP yang dapat mengubah catatan kerja.';
  end if;
  update public.order_vendor_jobs
  set manager_note = left(coalesce(p_note, ''), 3000), updated_at = now(), updated_by = auth.uid()
  where id = p_job_id;
  if not found then raise exception 'Pekerjaan tidak ditemukan.'; end if;
end;
$$;
revoke all on function public.vendor_portal_admin_set_manager_note(uuid, text) from public, anon;
grant execute on function public.vendor_portal_admin_set_manager_note(uuid, text) to authenticated;

create or replace function public.vendor_portal_get_whatsapp_phone()
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case when cleaned = '' then '6282227006082'
              when left(cleaned, 1) = '0' then '62' || substring(cleaned from 2)
              else cleaned end
  from (select regexp_replace(coalesce(vendor_whatsapp_phone, '082227006082'), '[^0-9]', '', 'g') as cleaned
        from public.orderhub_app_settings where id = 1 limit 1) s;
$$;
revoke all on function public.vendor_portal_get_whatsapp_phone() from public, anon;
grant execute on function public.vendor_portal_get_whatsapp_phone() to authenticated;

drop function if exists public.vendor_portal_my_jobs();
create function public.vendor_portal_my_jobs()
returns table(job_id uuid, order_id uuid, order_no text, order_type text, quantity integer,
  deadline date, order_status text, archived_at timestamptz, partner_id uuid, partner_name text,
  job_type text, setting_status text, delivery_status text, file_version text, job_notes text,
  job_created_at timestamptz, job_archived_at timestamptz, job_print_count integer,
  job_last_printed_at timestamptz, order_title text, customer_name text,
  fabric_material text, manager_note text)
language sql stable security definer set search_path = public, pg_temp as $$
  select j.id, o.id, o.order_no, o.order_type, o.quantity, o.deadline, o.status, o.archived_at,
    j.partner_id, j.partner_name_snapshot, j.job_type, j.setting_status, j.delivery_status,
    j.file_version, j.notes, j.created_at, j.vendor_archived_at, j.print_count, j.last_printed_at,
    o.order_title, o.customer_name, j.fabric_material, j.manager_note
  from public.order_vendor_jobs j
  join public.orders o on o.id = j.order_id
  join public.vendor_portal_accounts a on a.partner_id = j.partner_id
  where a.user_id = auth.uid() and a.is_active
  order by (j.vendor_archived_at is not null), o.deadline nulls last, j.created_at desc;
$$;
grant execute on function public.vendor_portal_my_jobs() to authenticated;

create or replace function public.vendor_portal_archive_job(p_job_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(p_job_id)) then
    raise exception 'Anda tidak memiliki akses untuk mengarsipkan pekerjaan ini.';
  end if;
  update public.order_vendor_jobs
  set vendor_archived_at = coalesce(vendor_archived_at, now()),
      vendor_archived_by = coalesce(vendor_archived_by, auth.uid()),
      updated_at = now(), updated_by = auth.uid()
  where id = p_job_id;
  if not found then raise exception 'Pekerjaan tidak ditemukan.'; end if;
end;
$$;
grant execute on function public.vendor_portal_archive_job(uuid) to authenticated;
