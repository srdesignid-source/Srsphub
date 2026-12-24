-- Persistent customer directory, independent of order archive lifecycle.
create table if not exists public.orderhub_customers (
  id uuid primary key default gen_random_uuid(),
  customer_name text not null,
  phone text,
  phone_normalized text generated always as (nullif(regexp_replace(coalesce(phone,''),'[^0-9]','','g'),'')) stored,
  address text not null default '',
  first_order_at timestamptz,
  first_order_type text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists orderhub_customers_phone_norm_uidx
  on public.orderhub_customers(phone_normalized) where phone_normalized is not null;
create index if not exists orderhub_customers_name_idx on public.orderhub_customers using gin (to_tsvector('simple', customer_name));
alter table public.orderhub_customers enable row level security;
drop policy if exists orderhub_customers_admin_select on public.orderhub_customers;
create policy orderhub_customers_admin_select on public.orderhub_customers for select to authenticated using (public.orderhub_can_manage_work());
drop policy if exists orderhub_customers_admin_insert on public.orderhub_customers;
create policy orderhub_customers_admin_insert on public.orderhub_customers for insert to authenticated with check (public.orderhub_can_manage_work());
drop policy if exists orderhub_customers_admin_update on public.orderhub_customers;
create policy orderhub_customers_admin_update on public.orderhub_customers for update to authenticated using (public.orderhub_can_manage_work()) with check (public.orderhub_can_manage_work());
drop policy if exists orderhub_customers_admin_delete on public.orderhub_customers;
create policy orderhub_customers_admin_delete on public.orderhub_customers for delete to authenticated using (public.orderhub_can_manage_work());

create or replace function public.orderhub_sync_customer_from_order()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare normalized_phone text;
begin
  normalized_phone := nullif(regexp_replace(coalesce(new.phone,''),'[^0-9]','','g'),'');
  if nullif(trim(coalesce(new.customer_name,'')),'') is null then return new; end if;
  if normalized_phone is not null then
    insert into public.orderhub_customers(customer_name,phone,address,first_order_at,first_order_type)
    values (trim(new.customer_name),new.phone,'',coalesce(new.created_at,now()),coalesce(new.order_type,''))
    on conflict (phone_normalized) where phone_normalized is not null
    do update set
      customer_name=excluded.customer_name,
      phone=coalesce(nullif(excluded.phone,''),orderhub_customers.phone),
      first_order_at=least(coalesce(orderhub_customers.first_order_at,excluded.first_order_at),excluded.first_order_at),
      first_order_type=case when orderhub_customers.first_order_at is null or excluded.first_order_at < orderhub_customers.first_order_at then excluded.first_order_type else orderhub_customers.first_order_type end,
      updated_at=now();
  else
    insert into public.orderhub_customers(customer_name,phone,address,first_order_at,first_order_type)
    values (trim(new.customer_name),new.phone,'',coalesce(new.created_at,now()),coalesce(new.order_type,''));
  end if;
  return new;
end $$;
drop trigger if exists orderhub_sync_customer_after_order on public.orders;
create trigger orderhub_sync_customer_after_order
after insert or update of customer_name,phone,order_type on public.orders
for each row execute function public.orderhub_sync_customer_from_order();

-- Seed customer directory from all existing orders, including archived orders, without changing orders.
insert into public.orderhub_customers(customer_name,phone,address,first_order_at,first_order_type)
select distinct on (nullif(regexp_replace(coalesce(phone,''),'[^0-9]','','g'),''))
  trim(customer_name), phone, '', created_at, coalesce(order_type,'')
from public.orders
where nullif(trim(coalesce(customer_name,'')),'') is not null
  and nullif(regexp_replace(coalesce(phone,''),'[^0-9]','','g'),'') is not null
order by nullif(regexp_replace(coalesce(phone,''),'[^0-9]','','g'),''), created_at asc
on conflict (phone_normalized) where phone_normalized is not null do nothing;

insert into public.orderhub_customers(customer_name,phone,address,first_order_at,first_order_type)
select trim(customer_name), phone, '', min(created_at), (array_agg(coalesce(order_type,'') order by created_at))[1]
from public.orders
where nullif(trim(coalesce(customer_name,'')),'') is not null
  and nullif(regexp_replace(coalesce(phone,''),'[^0-9]','','g'),'') is null
group by trim(customer_name), phone;
