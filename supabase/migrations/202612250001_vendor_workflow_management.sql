-- SRSP Vendor Workspace V1.3: job archive, print audit, and two-way documentation.
-- Additive only: preserves existing orders, files, bills, and payments.
alter table public.order_vendor_jobs
  add column if not exists vendor_archived_at timestamptz,
  add column if not exists vendor_archived_by uuid references auth.users(id) on delete set null,
  add column if not exists print_count integer not null default 0 check (print_count >= 0),
  add column if not exists last_printed_at timestamptz,
  add column if not exists last_printed_by uuid references auth.users(id) on delete set null;

alter table public.vendor_portal_files drop constraint if exists vendor_portal_files_category_check;
alter table public.vendor_portal_files add constraint vendor_portal_files_category_check
  check (category in ('source','proof','invoice','payment_proof','documentation'));

drop policy if exists vendor_portal_files_insert on public.vendor_portal_files;
create policy vendor_portal_files_insert on public.vendor_portal_files for insert to authenticated
with check (
  uploaded_by = auth.uid()
  and public.vendor_portal_job_matches(job_id,order_id,partner_id)
  and (
    (public.orderhub_can_manage_work() and uploaded_role = 'admin')
    or (public.vendor_portal_is_assigned(job_id) and uploaded_role = 'vendor' and category in ('proof','invoice','payment_proof','documentation'))
  )
);

drop policy if exists vendor_portal_storage_insert on storage.objects;
create policy vendor_portal_storage_insert on storage.objects for insert to authenticated
with check (
  bucket_id = 'vendor-portal-private' and (
    public.orderhub_can_manage_work()
    or (
      (storage.foldername(name))[3] in ('proof','invoice','payment_proof','documentation')
      and exists (
        select 1 from public.vendor_portal_accounts a
        join public.order_vendor_jobs j on j.partner_id = a.partner_id
        where a.user_id = auth.uid() and a.is_active
          and j.id::text = (storage.foldername(name))[2]
          and a.partner_id::text = (storage.foldername(name))[1]
      )
    )
  )
);

create table if not exists public.vendor_portal_print_log (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.order_vendor_jobs(id) on delete cascade,
  printed_by uuid not null references auth.users(id) on delete restrict,
  printed_at timestamptz not null default now(),
  print_number integer not null default 1
);
create index if not exists vendor_portal_print_log_job_idx
  on public.vendor_portal_print_log(job_id, printed_at desc);
alter table public.vendor_portal_print_log enable row level security;
drop policy if exists vendor_portal_print_log_select on public.vendor_portal_print_log;
create policy vendor_portal_print_log_select on public.vendor_portal_print_log for select to authenticated
using (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(job_id));

create or replace function public.vendor_portal_log_print(p_job_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_count integer;
begin
  if not (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(p_job_id)) then
    raise exception 'Anda tidak memiliki akses untuk mencatat cetak pekerjaan ini.';
  end if;
  update public.order_vendor_jobs
  set print_count = coalesce(print_count,0) + 1,
      last_printed_at = now(),
      last_printed_by = auth.uid(),
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_job_id
  returning print_count into v_count;
  if v_count is null then raise exception 'Pekerjaan tidak ditemukan.'; end if;
  insert into public.vendor_portal_print_log(job_id,printed_by,print_number)
  values(p_job_id,auth.uid(),v_count);
end;
$$;
revoke all on function public.vendor_portal_log_print(uuid) from public, anon;
grant execute on function public.vendor_portal_log_print(uuid) to authenticated;

create or replace function public.vendor_portal_archive_job(p_job_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if not (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(p_job_id)) then
    raise exception 'Anda tidak memiliki akses untuk mengarsipkan pekerjaan ini.';
  end if;
  if not exists (
    select 1 from public.vendor_portal_checklist c
    where c.job_id = p_job_id
  ) or exists (
    select 1 from public.vendor_portal_checklist c
    where c.job_id = p_job_id and c.status not in ('Selesai','Dilewati')
  ) then
    raise exception 'Pekerjaan hanya bisa diarsipkan setelah semua checklist selesai atau dilewati.';
  end if;
  update public.order_vendor_jobs
  set vendor_archived_at = coalesce(vendor_archived_at,now()),
      vendor_archived_by = coalesce(vendor_archived_by,auth.uid()),
      updated_at = now(),
      updated_by = auth.uid()
  where id = p_job_id;
  if not found then raise exception 'Pekerjaan tidak ditemukan.'; end if;
end;
$$;
revoke all on function public.vendor_portal_archive_job(uuid) from public, anon;
grant execute on function public.vendor_portal_archive_job(uuid) to authenticated;

drop function if exists public.vendor_portal_my_jobs();
create function public.vendor_portal_my_jobs()
returns table (
  job_id uuid, order_id uuid, order_no text, order_type text, quantity integer,
  deadline date, order_status text, archived_at timestamptz, partner_id uuid,
  partner_name text, job_type text, setting_status text, delivery_status text,
  file_version text, job_notes text, job_created_at timestamptz,
  job_archived_at timestamptz, job_print_count integer, job_last_printed_at timestamptz,
  order_title text, customer_name text
)
language sql stable security definer set search_path = public, pg_temp
as $$
  select j.id, o.id, o.order_no, o.order_type, o.quantity, o.deadline, o.status,
         o.archived_at, j.partner_id, j.partner_name_snapshot, j.job_type,
         j.setting_status, j.delivery_status, j.file_version, j.notes, j.created_at,
         j.vendor_archived_at, j.print_count, j.last_printed_at,
         o.order_title, o.customer_name
  from public.order_vendor_jobs j
  join public.orders o on o.id = j.order_id
  join public.vendor_portal_accounts a on a.partner_id = j.partner_id
  where a.user_id = auth.uid() and a.is_active
  order by (j.vendor_archived_at is not null), o.deadline nulls last, j.created_at desc;
$$;
revoke all on function public.vendor_portal_my_jobs() from public, anon;
grant execute on function public.vendor_portal_my_jobs() to authenticated;

create or replace function public.vendor_portal_update_bill(
  p_bill_id uuid, p_invoice_no text, p_amount numeric, p_description text, p_file_id uuid default null
)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if p_amount is null or p_amount <= 0 then raise exception 'Nominal invoice harus lebih dari nol.'; end if;
  update public.vendor_portal_bills b
  set invoice_no = left(coalesce(p_invoice_no,''),120),
      amount = p_amount,
      description = left(coalesce(p_description,''),2000),
      file_id = coalesce(p_file_id,b.file_id),
      updated_at = now()
  where b.id = p_bill_id
    and public.vendor_portal_is_assigned(b.job_id)
    and b.status in ('Menunggu pemeriksaan','Perlu revisi')
    and b.submitted_by = auth.uid();
  if not found then raise exception 'Invoice tidak dapat diperbarui: invoice sudah diproses atau bukan milik vendor ini.'; end if;
end;
$$;
revoke all on function public.vendor_portal_update_bill(uuid,text,numeric,text,uuid) from public, anon;
grant execute on function public.vendor_portal_update_bill(uuid,text,numeric,text,uuid) to authenticated;
