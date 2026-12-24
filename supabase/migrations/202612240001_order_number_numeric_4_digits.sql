create or replace function public.set_order_number()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_candidate text;
  v_attempt integer := 0;
begin
  -- Serialisasi pembuatan nomor agar dua order bersamaan tidak memilih angka yang sama.
  if new.order_no is null or btrim(new.order_no) = '' then
    perform pg_advisory_xact_lock(hashtext('public.orders.order_no'));

    loop
      v_attempt := v_attempt + 1;
      v_candidate := 'SRSP-' || lpad(floor(random() * 10000)::integer::text, 4, '0');

      if not exists (select 1 from public.orders o where o.order_no = v_candidate) then
        new.order_no := v_candidate;
        exit;
      end if;

      if v_attempt >= 100 then
        raise exception 'Tidak berhasil membuat nomor order angka unik setelah 100 percobaan. Coba lagi.';
      end if;
    end loop;
  end if;

  return new;
end;
$function$;
