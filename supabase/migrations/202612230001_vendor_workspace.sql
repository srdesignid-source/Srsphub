-- SRSP Vendor Workspace V1
-- Additive migration for SRSP OrderHub. Does not alter or delete existing order/payment data.
create extension if not exists pgcrypto;

create table if not exists public.vendor_portal_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  partner_id uuid not null references public.orderhub_partners(id) on delete restrict,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);
alter table public.vendor_portal_accounts enable row level security;

create table if not exists public.vendor_portal_settings (
  singleton boolean primary key default true check (singleton),
  default_partner_id uuid references public.orderhub_partners(id) on delete set null,
  auto_assign_jersey boolean not null default true,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table public.vendor_portal_settings enable row level security;
insert into public.vendor_portal_settings(singleton) values (true) on conflict (singleton) do nothing;

create table if not exists public.vendor_portal_files (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.order_vendor_jobs(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  partner_id uuid not null references public.orderhub_partners(id) on delete restrict,
  category text not null check (category in ('source','proof','invoice','payment_proof')),
  file_name text not null,
  storage_path text not null unique,
  mime_type text,
  file_size bigint check (file_size is null or (file_size > 0 and file_size <= 104857600)),
  note text not null default '',
  revision integer not null default 1 check (revision > 0),
  is_current boolean not null default true,
  uploaded_by uuid not null references auth.users(id) on delete restrict,
  uploaded_role text not null check (uploaded_role in ('admin','vendor')),
  created_at timestamptz not null default now()
);
create index if not exists vendor_portal_files_job_idx on public.vendor_portal_files(job_id, created_at desc);
alter table public.vendor_portal_files enable row level security;

create table if not exists public.vendor_portal_checklist (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.order_vendor_jobs(id) on delete cascade,
  stage_key text not null,
  stage_label text not null,
  status text not null default 'Belum dikerjakan'
    check (status in ('Belum dikerjakan','Sedang dikerjakan','Terkendala','Selesai','Dilewati')),
  note text not null default '',
  evidence_file_id uuid references public.vendor_portal_files(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  started_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(job_id, stage_key)
);
create index if not exists vendor_portal_checklist_job_idx on public.vendor_portal_checklist(job_id);
alter table public.vendor_portal_checklist enable row level security;

create table if not exists public.vendor_portal_notes (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.order_vendor_jobs(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  partner_id uuid not null references public.orderhub_partners(id) on delete restrict,
  body text not null check (length(trim(body)) between 1 and 5000),
  author_id uuid not null references auth.users(id) on delete restrict,
  author_role text not null check (author_role in ('admin','vendor')),
  created_at timestamptz not null default now()
);
create index if not exists vendor_portal_notes_job_idx on public.vendor_portal_notes(job_id, created_at);
alter table public.vendor_portal_notes enable row level security;

create table if not exists public.vendor_portal_bills (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.order_vendor_jobs(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  partner_id uuid not null references public.orderhub_partners(id) on delete restrict,
  invoice_no text not null default '',
  amount numeric(14,2) not null check (amount > 0),
  description text not null default '',
  file_id uuid references public.vendor_portal_files(id) on delete set null,
  status text not null default 'Menunggu pemeriksaan'
    check (status in ('Menunggu pemeriksaan','Perlu revisi','Disetujui','Dibayar sebagian','Lunas')),
  submitted_by uuid not null references auth.users(id) on delete restrict,
  reviewed_by uuid references auth.users(id) on delete set null,
  review_note text not null default '',
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists vendor_portal_bills_job_idx on public.vendor_portal_bills(job_id, created_at desc);
alter table public.vendor_portal_bills enable row level security;

create table if not exists public.vendor_portal_payments (
  id uuid primary key default gen_random_uuid(),
  bill_id uuid not null references public.vendor_portal_bills(id) on delete cascade,
  job_id uuid not null references public.order_vendor_jobs(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  partner_id uuid not null references public.orderhub_partners(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  payment_method text not null default 'Transfer' check (payment_method in ('Transfer','Tunai','Lainnya')),
  proof_file_id uuid references public.vendor_portal_files(id) on delete set null,
  status text not null default 'Menunggu konfirmasi vendor'
    check (status in ('Menunggu konfirmasi vendor','Dikonfirmasi vendor','Disengketakan')),
  paid_by uuid not null references auth.users(id) on delete restrict,
  vendor_confirmed_by uuid references auth.users(id) on delete set null,
  vendor_confirmed_at timestamptz,
  vendor_note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists vendor_portal_payments_bill_idx on public.vendor_portal_payments(bill_id, created_at desc);
alter table public.vendor_portal_payments enable row level security;

create or replace function public.vendor_portal_is_assigned(p_job_id uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.order_vendor_jobs j
    join public.vendor_portal_accounts a on a.partner_id = j.partner_id
    where j.id = p_job_id and a.user_id = auth.uid() and a.is_active
  );
$$;

create or replace function public.vendor_portal_seed_checklist()
returns trigger language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  insert into public.vendor_portal_checklist(job_id, stage_key, stage_label, status)
  values
    (new.id,'cek_file','Cek file','Belum dikerjakan'),
    (new.id,'layout_print','Layout print','Belum dikerjakan'),
    (new.id,'kelengkapan_layout','Kelengkapan layout','Belum dikerjakan'),
    (new.id,'kirim_data_cetak','Kirim data cetak','Belum dikerjakan'),
    (new.id,'kain_print_ready','Kain print ready','Belum dikerjakan'),
    (new.id,'proses_potong','Proses potong','Belum dikerjakan'),
    (new.id,'proses_jahit','Proses jahit','Belum dikerjakan'),
    (new.id,'finishing_setrika','Finishing setrika','Belum dikerjakan'),
    (new.id,'lipat_packing','Lipat & packing','Belum dikerjakan'),
    (new.id,'selesai','Selesai','Belum dikerjakan')
  on conflict (job_id, stage_key) do nothing;
  return new;
end;
$$;
drop trigger if exists vendor_portal_seed_checklist_after_job on public.order_vendor_jobs;
create trigger vendor_portal_seed_checklist_after_job
after insert on public.order_vendor_jobs
for each row execute function public.vendor_portal_seed_checklist();

insert into public.vendor_portal_checklist(job_id, stage_key, stage_label)
select j.id, s.stage_key, s.stage_label
from public.order_vendor_jobs j
cross join (values
 ('cek_file','Cek file'),
 ('layout_print','Layout print'),
 ('kelengkapan_layout','Kelengkapan layout'),
 ('kirim_data_cetak','Kirim data cetak'),
 ('kain_print_ready','Kain print ready'),
 ('proses_potong','Proses potong'),
 ('proses_jahit','Proses jahit'),
 ('finishing_setrika','Finishing setrika'),
 ('lipat_packing','Lipat & packing'),
 ('selesai','Selesai')
) as s(stage_key,stage_label)
on conflict (job_id, stage_key) do nothing;

create or replace function public.vendor_portal_touch_checklist()
returns trigger language plpgsql set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  new.updated_by := auth.uid();
  if new.status = 'Sedang dikerjakan' and old.status is distinct from new.status and new.started_at is null then
    new.started_at := now();
  end if;
  if new.status = 'Selesai' and old.status is distinct from new.status then
    new.completed_at := now();
  elsif new.status <> 'Selesai' then
    new.completed_at := null;
  end if;
  return new;
end;
$$;
drop trigger if exists vendor_portal_touch_checklist_before_update on public.vendor_portal_checklist;
create trigger vendor_portal_touch_checklist_before_update
before update on public.vendor_portal_checklist
for each row execute function public.vendor_portal_touch_checklist();

create or replace function public.vendor_portal_my_jobs()
returns table (
  job_id uuid, order_id uuid, order_no text, order_type text, quantity integer,
  deadline date, order_status text, archived_at timestamptz, partner_id uuid,
  partner_name text, job_type text, setting_status text, delivery_status text,
  file_version text, job_notes text, job_created_at timestamptz
)
language sql stable security definer set search_path = public, pg_temp
as $$
  select j.id, o.id, o.order_no, o.order_type, o.quantity, o.deadline, o.status,
         o.archived_at, j.partner_id, j.partner_name_snapshot, j.job_type,
         j.setting_status, j.delivery_status, j.file_version, j.notes, j.created_at
  from public.order_vendor_jobs j
  join public.orders o on o.id = j.order_id
  join public.vendor_portal_accounts a on a.partner_id = j.partner_id
  where a.user_id = auth.uid() and a.is_active
  order by o.deadline nulls last, j.created_at desc;
$$;
grant execute on function public.vendor_portal_my_jobs() to authenticated;

create or replace function public.vendor_portal_confirm_payment(p_payment_id uuid, p_accept boolean, p_note text default '')
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.vendor_portal_payments p
  set status = case when p_accept then 'Dikonfirmasi vendor' else 'Disengketakan' end,
      vendor_confirmed_by = auth.uid(),
      vendor_confirmed_at = now(),
      vendor_note = left(coalesce(p_note,''),2000)
  where p.id = p_payment_id
    and exists (
      select 1 from public.vendor_portal_accounts a
      where a.user_id = auth.uid() and a.partner_id = p.partner_id and a.is_active
    )
    and p.status = 'Menunggu konfirmasi vendor';
  if not found then
    raise exception 'Pembayaran tidak ditemukan, sudah diproses, atau tidak ditugaskan kepada akun ini.';
  end if;
end;
$$;
grant execute on function public.vendor_portal_confirm_payment(uuid, boolean, text) to authenticated;

-- Admin access uses the existing OrderHub authorization helper. Vendor access is limited to jobs
-- assigned to the partner mapped to their authenticated account.
drop policy if exists vendor_portal_accounts_select on public.vendor_portal_accounts;
create policy vendor_portal_accounts_select on public.vendor_portal_accounts for select to authenticated
using (user_id = auth.uid() or public.orderhub_can_manage_work());
drop policy if exists vendor_portal_accounts_admin_all on public.vendor_portal_accounts;
create policy vendor_portal_accounts_admin_all on public.vendor_portal_accounts for all to authenticated
using (public.orderhub_can_manage_work()) with check (public.orderhub_can_manage_work());

drop policy if exists vendor_portal_settings_admin_all on public.vendor_portal_settings;
create policy vendor_portal_settings_admin_all on public.vendor_portal_settings for all to authenticated
using (public.orderhub_can_manage_work()) with check (public.orderhub_can_manage_work());

drop policy if exists vendor_portal_files_select on public.vendor_portal_files;
create policy vendor_portal_files_select on public.vendor_portal_files for select to authenticated
using (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(job_id));
drop policy if exists vendor_portal_files_insert on public.vendor_portal_files;
create policy vendor_portal_files_insert on public.vendor_portal_files for insert to authenticated
with check (
  uploaded_by = auth.uid() and (
    (public.orderhub_can_manage_work() and uploaded_role = 'admin')
    or (public.vendor_portal_is_assigned(job_id) and uploaded_role = 'vendor' and category in ('proof','invoice','payment_proof'))
  )
);
drop policy if exists vendor_portal_files_admin_update_delete on public.vendor_portal_files;
create policy vendor_portal_files_admin_update_delete on public.vendor_portal_files for all to authenticated
using (public.orderhub_can_manage_work()) with check (public.orderhub_can_manage_work());

drop policy if exists vendor_portal_checklist_select on public.vendor_portal_checklist;
create policy vendor_portal_checklist_select on public.vendor_portal_checklist for select to authenticated
using (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(job_id));
drop policy if exists vendor_portal_checklist_admin_all on public.vendor_portal_checklist;
create policy vendor_portal_checklist_admin_all on public.vendor_portal_checklist for all to authenticated
using (public.orderhub_can_manage_work()) with check (public.orderhub_can_manage_work());
drop policy if exists vendor_portal_checklist_vendor_update on public.vendor_portal_checklist;
create policy vendor_portal_checklist_vendor_update on public.vendor_portal_checklist for update to authenticated
using (public.vendor_portal_is_assigned(job_id))
with check (public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_notes_select on public.vendor_portal_notes;
create policy vendor_portal_notes_select on public.vendor_portal_notes for select to authenticated
using (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(job_id));
drop policy if exists vendor_portal_notes_insert on public.vendor_portal_notes;
create policy vendor_portal_notes_insert on public.vendor_portal_notes for insert to authenticated
with check (
  author_id = auth.uid() and (
    (public.orderhub_can_manage_work() and author_role = 'admin')
    or (public.vendor_portal_is_assigned(job_id) and author_role = 'vendor')
  )
);

drop policy if exists vendor_portal_bills_select on public.vendor_portal_bills;
create policy vendor_portal_bills_select on public.vendor_portal_bills for select to authenticated
using (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(job_id));
drop policy if exists vendor_portal_bills_vendor_insert on public.vendor_portal_bills;
create policy vendor_portal_bills_vendor_insert on public.vendor_portal_bills for insert to authenticated
with check (submitted_by = auth.uid() and public.vendor_portal_is_assigned(job_id));
drop policy if exists vendor_portal_bills_admin_all on public.vendor_portal_bills;
create policy vendor_portal_bills_admin_all on public.vendor_portal_bills for all to authenticated
using (public.orderhub_can_manage_work()) with check (public.orderhub_can_manage_work());

drop policy if exists vendor_portal_payments_select on public.vendor_portal_payments;
create policy vendor_portal_payments_select on public.vendor_portal_payments for select to authenticated
using (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(job_id));
drop policy if exists vendor_portal_payments_admin_all on public.vendor_portal_payments;
create policy vendor_portal_payments_admin_all on public.vendor_portal_payments for all to authenticated
using (public.orderhub_can_manage_work()) with check (public.orderhub_can_manage_work());

-- Private storage: path format {partner_id}/{job_id}/{category}/{filename}
insert into storage.buckets(id, name, public, file_size_limit)
values ('vendor-portal-private','vendor-portal-private',false,104857600)
on conflict (id) do update set public = false, file_size_limit = 104857600;

drop policy if exists vendor_portal_storage_select on storage.objects;
create policy vendor_portal_storage_select on storage.objects for select to authenticated
using (
  bucket_id = 'vendor-portal-private' and (
    public.orderhub_can_manage_work()
    or exists (
      select 1 from public.vendor_portal_accounts a
      join public.order_vendor_jobs j on j.partner_id = a.partner_id
      where a.user_id = auth.uid() and a.is_active
        and j.id::text = (storage.foldername(name))[2]
        and a.partner_id::text = (storage.foldername(name))[1]
    )
  )
);
drop policy if exists vendor_portal_storage_insert on storage.objects;
create policy vendor_portal_storage_insert on storage.objects for insert to authenticated
with check (
  bucket_id = 'vendor-portal-private' and (
    public.orderhub_can_manage_work()
    or (
      (storage.foldername(name))[3] in ('proof','invoice','payment_proof')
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
drop policy if exists vendor_portal_storage_update_delete on storage.objects;
create policy vendor_portal_storage_update_delete on storage.objects for all to authenticated
using (bucket_id = 'vendor-portal-private' and public.orderhub_can_manage_work())
with check (bucket_id = 'vendor-portal-private' and public.orderhub_can_manage_work());

create or replace function public.vendor_portal_auto_assign_jersey()
returns trigger language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_partner uuid; v_name text;
begin
  if new.archived_at is not null or lower(coalesce(new.order_type,'')) not like '%jersey%' then
    return new;
  end if;
  select default_partner_id into v_partner
  from public.vendor_portal_settings
  where singleton = true and auto_assign_jersey = true;
  if v_partner is null then return new; end if;
  select name into v_name from public.orderhub_partners where id = v_partner and is_active = true;
  if v_name is null then return new; end if;
  if not exists (select 1 from public.order_vendor_jobs where order_id = new.id and partner_id = v_partner and lower(job_type) like '%jersey%') then
    insert into public.order_vendor_jobs
      (order_id, partner_id, partner_name_snapshot, job_type, setting_status, delivery_status, created_by, updated_by)
    values
      (new.id, v_partner, v_name, 'Jersey', 'Belum disiapkan', 'Belum dikirim', auth.uid(), auth.uid());
  end if;
  return new;
end;
$$;
drop trigger if exists vendor_portal_auto_assign_jersey_after_order on public.orders;
create trigger vendor_portal_auto_assign_jersey_after_order
after insert or update of order_type on public.orders
for each row execute function public.vendor_portal_auto_assign_jersey();

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='vendor_portal_checklist') then
      alter publication supabase_realtime add table public.vendor_portal_checklist;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='vendor_portal_notes') then
      alter publication supabase_realtime add table public.vendor_portal_notes;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='vendor_portal_bills') then
      alter publication supabase_realtime add table public.vendor_portal_bills;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='vendor_portal_payments') then
      alter publication supabase_realtime add table public.vendor_portal_payments;
    end if;
  end if;
end $$;
