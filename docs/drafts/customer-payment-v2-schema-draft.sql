-- DRAFT ONLY — DO NOT APPLY TO PRODUCTION.
-- This is a schema design artifact, not a cutover migration.
-- The final migration must archive and freeze the legacy write path atomically
-- after bill reconciliation and acceptance tests. Do not run this draft as-is.

begin;

-- Additive archive schema. The legacy table remains untouched by this draft.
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

-- V2 entries are separate from the immutable legacy archive.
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
  where method = 'Transfer' and status = 'Menunggu konfirmasi';

alter table public.order_payments_legacy_archive enable row level security;
alter table public.customer_payment_ledger_v2 enable row level security;

drop policy if exists order_payments_legacy_archive_select_approved on public.order_payments_legacy_archive;
create policy order_payments_legacy_archive_select_approved
  on public.order_payments_legacy_archive for select to authenticated
  using (public.orderhub_is_approved());

drop policy if exists customer_payment_ledger_v2_select_approved on public.customer_payment_ledger_v2;
create policy customer_payment_ledger_v2_select_approved
  on public.customer_payment_ledger_v2 for select to authenticated
  using (public.orderhub_is_approved());

drop policy if exists customer_payment_ledger_v2_insert_approved on public.customer_payment_ledger_v2;
create policy customer_payment_ledger_v2_insert_approved
  on public.customer_payment_ledger_v2 for insert to authenticated
  with check (
    public.orderhub_is_approved()
    and created_by = auth.uid()
    and (
      (method = 'Tunai' and status = 'Terkonfirmasi'
        and confirmed_by = auth.uid() and confirmed_at is not null)
      or
      (method = 'Transfer' and status = 'Menunggu konfirmasi'
        and confirmed_by is null and confirmed_at is null)
    )
  );

-- No direct UPDATE or DELETE policy is provided for either ledger.
-- Final cutover must copy all legacy rows into the archive in the same
-- transaction that freezes writes to public.order_payments.
-- The archive must be populated with an explicit column list and verified:
-- row_count=18, total=30757000, confirmed=24257000, pending=6500000.
-- The current orders.total_amount values are zero and must be reconciled first.
-- Do not synchronize orders.paid_amount/payment_status from this draft.
-- Record/confirm/reversal RPCs are intentionally deferred until the
-- approved-admin and can_confirm_transfers authorization rules are finalized.

commit;
