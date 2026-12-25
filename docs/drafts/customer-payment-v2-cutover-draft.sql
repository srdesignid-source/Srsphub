-- DRAFT CUTOVER MIGRATION — REVIEW ONLY; DO NOT APPLY TO PRODUCTION YET.
-- This migration deliberately fails if the live legacy ledger no longer matches
-- the audited baseline. Re-audit and revise expected checks before cutover.
-- Run only after zero order totals have been reconciled and the V2 UI has passed
-- acceptance tests. This transaction snapshots history and freezes legacy writes
-- together, preventing a gap between archive copy and cutover.

begin;

create table if not exists public.order_payments_legacy_archive (
  id uuid primary key,
  order_id uuid not null,
  amount numeric not null check (amount > 0),
  method text not null,
  status text not null,
  note text,
  created_by uuid,
  confirmed_by uuid,
  created_at timestamptz not null,
  confirmed_at timestamptz
);

insert into public.order_payments_legacy_archive
  (id, order_id, amount, method, status, note, created_by, confirmed_by, created_at, confirmed_at)
select id, order_id, amount, method, status, note, created_by, confirmed_by, created_at, confirmed_at
from public.order_payments
on conflict (id) do nothing;

do $audit$
declare
  v_count bigint;
  v_sum numeric;
  v_confirmed numeric;
  v_pending numeric;
  v_source_count bigint;
  v_source_sum numeric;
  v_source_confirmed numeric;
  v_source_pending numeric;
begin
  select count(*), coalesce(sum(amount),0),
    coalesce(sum(amount) filter (where status='Terkonfirmasi'),0),
    coalesce(sum(amount) filter (where method='Transfer' and status='Menunggu konfirmasi'),0)
  into v_count, v_sum, v_confirmed, v_pending
  from public.order_payments_legacy_archive;

  select count(*), coalesce(sum(amount),0),
    coalesce(sum(amount) filter (where status='Terkonfirmasi'),0),
    coalesce(sum(amount) filter (where method='Transfer' and status='Menunggu konfirmasi'),0)
  into v_source_count, v_source_sum, v_source_confirmed, v_source_pending
  from public.order_payments;

  if v_count <> v_source_count or v_sum <> v_source_sum
     or v_confirmed <> v_source_confirmed or v_pending <> v_source_pending then
    raise exception 'Archive/source mismatch. Archive count %, sum %, confirmed %, pending %; source count %, sum %, confirmed %, pending %. Stop cutover.',
      v_count, v_sum, v_confirmed, v_pending, v_source_count, v_source_sum, v_source_confirmed, v_source_pending;
  end if;

  if v_count <> 18 or v_sum <> 30757000 or v_confirmed <> 24257000 or v_pending <> 6500000 then
    raise exception 'Legacy payment baseline changed. Archive count %, sum %, confirmed %, pending %. Re-audit before cutover.',
      v_count, v_sum, v_confirmed, v_pending;
  end if;
end
$audit$;

create table if not exists public.customer_payment_ledger_v2 (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  method text not null check (method in ('Tunai','Transfer')),
  status text not null check (status in ('Menunggu konfirmasi','Terkonfirmasi','Ditolak','Dibatalkan')),
  note text,
  idempotency_key uuid not null unique,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  confirmed_by uuid references auth.users(id) on delete set null,
  confirmed_at timestamptz,
  resolved_by uuid references auth.users(id) on delete set null,
  resolved_at timestamptz,
  resolution_note text,
  reverses_payment_id uuid references public.customer_payment_ledger_v2(id) on delete restrict,
  constraint customer_payment_ledger_v2_confirm_consistency check (
    (status = 'Terkonfirmasi' and confirmed_at is not null and confirmed_by is not null)
    or status <> 'Terkonfirmasi'
  )
);

create index if not exists customer_payment_ledger_v2_order_created_idx
  on public.customer_payment_ledger_v2(order_id, created_at desc);
create index if not exists customer_payment_ledger_v2_pending_idx
  on public.customer_payment_ledger_v2(created_at desc)
  where method='Transfer' and status='Menunggu konfirmasi';

alter table public.order_payments_legacy_archive enable row level security;
alter table public.customer_payment_ledger_v2 enable row level security;\ngrant select on public.order_payments_legacy_archive, public.customer_payment_ledger_v2 to authenticated;\ngrant select on public.order_payments_legacy_archive, public.customer_payment_ledger_v2 to authenticated;

drop policy if exists order_payments_legacy_archive_select_approved on public.order_payments_legacy_archive;
create policy order_payments_legacy_archive_select_approved
  on public.order_payments_legacy_archive for select to authenticated
  using (public.orderhub_is_approved());

drop policy if exists customer_payment_ledger_v2_select_approved on public.customer_payment_ledger_v2;
create policy customer_payment_ledger_v2_select_approved
  on public.customer_payment_ledger_v2 for select to authenticated
  using (public.orderhub_is_approved());

-- Only SECURITY DEFINER RPCs may write to the new ledger.
drop policy if exists customer_payment_ledger_v2_insert_approved on public.customer_payment_ledger_v2;
drop policy if exists customer_payment_ledger_v2_update_approved on public.customer_payment_ledger_v2;
drop policy if exists customer_payment_ledger_v2_delete_approved on public.customer_payment_ledger_v2;

-- Freeze direct writes to the legacy table only at the cutover moment.
drop policy if exists order_payments_insert_approved on public.order_payments;
drop policy if exists order_payments_update_approved on public.order_payments;

create or replace function public.orderhub_v2_record_customer_payment(
  p_order_id uuid,
  p_amount numeric,
  p_method text,
  p_note text,
  p_idempotency_key uuid
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid;
  v_existing public.customer_payment_ledger_v2%rowtype;
  v_status text;
  v_confirmed_by uuid;
  v_confirmed_at timestamptz;
begin
  if auth.uid() is null or not public.orderhub_is_approved() then
    raise exception 'Akses ditolak. Akun admin belum disetujui.';
  end if;
  if p_order_id is null or p_amount is null or p_amount <= 0 then
    raise exception 'Order dan nominal pembayaran wajib valid.';
  end if;
  if p_method is null or p_method not in ('Tunai','Transfer') then
    raise exception 'Metode pembayaran tidak valid.';
  end if;
  if p_idempotency_key is null then
    raise exception 'Kunci idempotensi wajib diisi.';
  end if;
  if not exists (select 1 from public.orders where id=p_order_id) then
    raise exception 'Order tidak ditemukan.';
  end if;

  v_status := case when p_method='Tunai' then 'Terkonfirmasi' else 'Menunggu konfirmasi' end;
  v_confirmed_by := case when p_method='Tunai' then auth.uid() else null end;
  v_confirmed_at := case when p_method='Tunai' then now() else null end;

  insert into public.customer_payment_ledger_v2
    (order_id, amount, method, status, note, idempotency_key, created_by, confirmed_by, confirmed_at)
  values
    (p_order_id, p_amount, p_method, v_status, nullif(left(btrim(coalesce(p_note,'')),300),''), p_idempotency_key,
     auth.uid(), v_confirmed_by, v_confirmed_at)
  on conflict (idempotency_key) do nothing
  returning id into v_id;

  if v_id is not null then return v_id; end if;

  select * into v_existing
  from public.customer_payment_ledger_v2
  where idempotency_key=p_idempotency_key;

  if not found
     or v_existing.created_by is distinct from auth.uid()
     or v_existing.order_id is distinct from p_order_id
     or v_existing.amount is distinct from p_amount
     or v_existing.method is distinct from p_method
     or v_existing.note is distinct from nullif(left(btrim(coalesce(p_note,'')),300),'') then
    raise exception 'Kunci idempotensi sudah digunakan untuk data pembayaran yang berbeda.';
  end if;
  return v_existing.id;
end
$function$;

create or replace function public.orderhub_v2_confirm_transfer_payment(
  p_payment_id uuid
) returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_payment public.customer_payment_ledger_v2%rowtype;
  v_allowed boolean := false;
begin
  if auth.uid() is null or not public.orderhub_is_approved() then
    raise exception 'Akses ditolak. Akun admin belum disetujui.';
  end if;

  select public.orderhub_is_owner() or exists (
    select 1 from public.profiles p
    where p.id=auth.uid()
      and p.access_status='approved'
      and p.can_confirm_transfers is true
  ) into v_allowed;

  if not coalesce(v_allowed,false) then
    raise exception 'Akun ini tidak memiliki wewenang konfirmasi transfer.';
  end if;

  select * into v_payment
  from public.customer_payment_ledger_v2
  where id=p_payment_id
  for update;

  if not found then raise exception 'Catatan pembayaran tidak ditemukan.'; end if;
  if v_payment.method <> 'Transfer' then raise exception 'Hanya transfer yang perlu dikonfirmasi.'; end if;
  if v_payment.status <> 'Menunggu konfirmasi' then raise exception 'Pembayaran ini sudah diproses.'; end if;

  update public.customer_payment_ledger_v2
  set status='Terkonfirmasi', confirmed_by=auth.uid(), confirmed_at=now()
  where id=p_payment_id;
end
$function$;

revoke all on function public.orderhub_v2_record_customer_payment(uuid,numeric,text,text,uuid) from public, anon;
revoke all on function public.orderhub_v2_confirm_transfer_payment(uuid) from public, anon;
grant execute on function public.orderhub_v2_record_customer_payment(uuid,numeric,text,text,uuid) to authenticated;
grant execute on function public.orderhub_v2_confirm_transfer_payment(uuid) to authenticated;

-- This draft intentionally does NOT update orders.paid_amount/payment_status:
-- the audited bill total is zero for all 27 orders, so the remaining balance
-- cannot be trusted until those bills are reconciled. No vendor payment object
-- is touched by this migration.

commit;
