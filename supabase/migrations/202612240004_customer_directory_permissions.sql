-- Explicit grants are required in addition to RLS policies for authenticated browser clients.
grant select, insert, update, delete on table public.orderhub_customers to authenticated;
grant select, insert, update, delete on table public.orderhub_customers to service_role;

-- Avoid creating duplicate directory rows for orders entered without a phone number.
create or replace function public.orderhub_sync_customer_from_order()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare normalized_phone text; existing_id uuid;
begin
  if nullif(trim(coalesce(new.customer_name,'')),'') is null then return new; end if;
  normalized_phone := nullif(regexp_replace(coalesce(new.phone,''),'[^0-9]','','g'),'');
  if normalized_phone is not null then
    insert into public.orderhub_customers(customer_name,phone,address,first_order_at,first_order_type)
    values (trim(new.customer_name),new.phone,'',coalesce(new.created_at,now()),coalesce(new.order_type,''))
    on conflict (phone_normalized) where phone_normalized is not null
    do update set customer_name=excluded.customer_name,
      phone=coalesce(nullif(excluded.phone,''),orderhub_customers.phone),
      first_order_at=least(coalesce(orderhub_customers.first_order_at,excluded.first_order_at),excluded.first_order_at),
      first_order_type=case when orderhub_customers.first_order_at is null or excluded.first_order_at < orderhub_customers.first_order_at then excluded.first_order_type else orderhub_customers.first_order_type end,
      updated_at=now();
  else
    select id into existing_id from public.orderhub_customers
      where phone_normalized is null and lower(trim(customer_name))=lower(trim(new.customer_name))
      order by first_order_at nulls last limit 1;
    if existing_id is null then
      insert into public.orderhub_customers(customer_name,phone,address,first_order_at,first_order_type)
      values (trim(new.customer_name),new.phone,'',coalesce(new.created_at,now()),coalesce(new.order_type,''));
    else
      update public.orderhub_customers set
        first_order_at=least(coalesce(first_order_at,coalesce(new.created_at,now())),coalesce(new.created_at,now())),
        first_order_type=case when first_order_at is null or coalesce(new.created_at,now())<first_order_at then coalesce(new.order_type,'') else first_order_type end,
        updated_at=now()
      where id=existing_id;
    end if;
  end if;
  return new;
end $$;
