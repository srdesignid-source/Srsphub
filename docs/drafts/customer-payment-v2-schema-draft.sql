-- DRAFT ONLY — DO NOT APPLY TO PRODUCTION YET.
-- Reviewed separately after payment reconciliation and authorization design.
-- Intended to be applied only as a versioned migration after acceptance tests.

begin;

-- Preserve the legacy ledger as an archive. Existing records are copied without mutation.
create table if not exists public.order_payments_legacy_archive
  (like public.order_payments including all);

insert into public.order_payments_legacy_archive
select * from public.order_payments
on conflict (id) do nothing;

-- New customer-payment ledger. No vendor payment objects are touched.
create table if not exists public.customer_payment_ledger_v2 (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  method text not null check (method in ('Tunai','Transfer')),
  status text not null check (status in ('Menunggu verifikasi','Terkonfirmasi','Ditolak','Dibatalkan')),
  note text,
  idempotency_key uuid not null unique,
  created_by uuid not null,
  created_at timestamptz not null default now(),
  confirmed_by uuid,
  confirmed_at timestamptz,
  resolved_by uuid,
  resolved_at timestamptz,
  resolution_note text,
  reversed_payment_id uuid references public.customer_payment_ledger_v2(id) on delete restrict,
  constraint customer_payment_ledger_v2_confirmation_consistency check (
    (status = 'Terkonfirmasi' and confirmed_at is not null and confirmed_by is not null)
    or status <> 'Terkonfirmasi'
  )
);

create index if not exists customer_payment_ledger_v2_order_created_idx
  on public.customer_payment_ledger_v2(order_id, created_at desc);

create index if not exists customer_payment_ledger_v2_pending_idx
  on public.customer_payment_ledger_v2(status, created_at desc)
  where status = 'Menunggu verifikasi';

alter table public.customer_payment_ledger_v2 enable row level security;

-- Match existing approved-admin gate. No direct UPDATE/DELETE policy is intentionally provided.
drop policy if exists customer_payment_ledger_v2_select_approved on public.customer_payment_ledger_v2;
create policy customer_payment_ledger_v2_select_approved
  on public.customer_payment_ledger_v2
  for select to authenticated
  using (public.orderhub_is_approved());

drop policy if exists customer_payment_ledger_v2_insert_approved on public.customer_payment_ledger_v2;
create policy customer_payment_ledger_v2_insert_approved
  on public.customer_payment_ledger_v2
  for insert to authenticated
  with check (
    public.orderhub_is_approved()
    and created_by = auth.uid()
    and (
      (method = 'Tunai' and status = 'Terkonfirmasi')
      or (method = 'Transfer' and status = 'Menunggu verifikasi')
    )
  );

-- Intentionally not defining confirmation RPC or order-summary triggers in this draft.
-- The existing approved-admin and transfer-authorizer identity model must be verified first.
-- Atomic record/confirm/reversal RPCs must be added and tested before any cutover.

commit;
