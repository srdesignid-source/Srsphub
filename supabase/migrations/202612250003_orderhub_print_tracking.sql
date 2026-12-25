-- SRSP OrderHub print tracking for the main order queue.
-- Adds audit fields without changing order status or payment values.
alter table public.orders
  add column if not exists print_count integer not null default 0 check (print_count >= 0),
  add column if not exists last_printed_at timestamptz,
  add column if not exists last_printed_by uuid references auth.users(id) on delete set null;

create table if not exists public.order_print_log (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  printed_by uuid not null references auth.users(id) on delete restrict,
  printed_at timestamptz not null default now(),
  print_number integer not null default 1
);
create index if not exists order_print_log_order_idx on public.order_print_log(order_id, printed_at desc);
alter table public.order_print_log enable row level security;
drop policy if exists order_print_log_select on public.order_print_log;
create policy order_print_log_select on public.order_print_log for select to authenticated
using (public.orderhub_can_manage_work());

create or replace function public.orderhub_log_order_print(p_order_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_count integer;
begin
  if not public.orderhub_can_manage_work() then
    raise exception 'Hanya admin/manager SRSP yang dapat mencatat cetak order.';
  end if;
  update public.orders
  set print_count = coalesce(print_count,0) + 1,
      last_printed_at = now(),
      last_printed_by = auth.uid()
  where id = p_order_id
  returning print_count into v_count;
  if v_count is null then raise exception 'Order tidak ditemukan.'; end if;
  insert into public.order_print_log(order_id,printed_by,print_number)
  values(p_order_id,auth.uid(),v_count);
end;
$$;
revoke all on function public.orderhub_log_order_print(uuid) from public, anon;
grant execute on function public.orderhub_log_order_print(uuid) to authenticated;
