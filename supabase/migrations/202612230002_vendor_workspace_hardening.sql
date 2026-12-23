-- SRSP Vendor Workspace V1.1: hardening and vendor account linking
create or replace function public.vendor_portal_job_matches(p_job_id uuid, p_order_id uuid, p_partner_id uuid)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.order_vendor_jobs j
    where j.id = p_job_id and j.order_id = p_order_id and j.partner_id = p_partner_id
  );
$$;
revoke all on function public.vendor_portal_job_matches(uuid,uuid,uuid) from public, anon;
grant execute on function public.vendor_portal_job_matches(uuid,uuid,uuid) to authenticated;

create or replace function public.vendor_portal_link_account(p_email text, p_partner_id uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_user_id uuid;
begin
  if not public.orderhub_can_manage_work() then
    raise exception 'Hanya admin SRSP yang dapat menghubungkan akun vendor.';
  end if;
  if coalesce(trim(p_email),'') = '' then raise exception 'Email vendor wajib diisi.'; end if;
  if not exists (select 1 from public.orderhub_partners p where p.id=p_partner_id and p.is_active=true) then
    raise exception 'Partner tidak ditemukan atau tidak aktif.';
  end if;
  select u.id into v_user_id from auth.users u where lower(u.email)=lower(trim(p_email)) limit 1;
  if v_user_id is null then raise exception 'Akun Auth untuk email tersebut belum ada. Buat akun terlebih dahulu di Supabase Authentication.'; end if;
  insert into public.vendor_portal_accounts(user_id,partner_id,is_active,created_by)
  values(v_user_id,p_partner_id,true,auth.uid())
  on conflict(user_id) do update set partner_id=excluded.partner_id,is_active=true,created_by=auth.uid();
end;
$$;
revoke all on function public.vendor_portal_link_account(text,uuid) from public, anon;
grant execute on function public.vendor_portal_link_account(text,uuid) to authenticated;

create or replace function public.vendor_portal_confirm_payment(p_payment_id uuid, p_accept boolean, p_note text default '')
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_bill_id uuid;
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
    and p.status = 'Menunggu konfirmasi vendor'
  returning bill_id into v_bill_id;
  if v_bill_id is null then
    raise exception 'Pembayaran tidak ditemukan, sudah diproses, atau tidak ditugaskan kepada akun ini.';
  end if;
  update public.vendor_portal_bills b
  set status = case
    when coalesce((select sum(p.amount) from public.vendor_portal_payments p where p.bill_id=b.id and p.status='Dikonfirmasi vendor'),0) >= b.amount then 'Lunas'
    when coalesce((select sum(p.amount) from public.vendor_portal_payments p where p.bill_id=b.id and p.status='Dikonfirmasi vendor'),0) > 0 then 'Dibayar sebagian'
    else b.status end,
    updated_at = now()
  where b.id = v_bill_id;
end;
$$;
revoke all on function public.vendor_portal_confirm_payment(uuid,boolean,text) from public, anon;
grant execute on function public.vendor_portal_confirm_payment(uuid,boolean,text) to authenticated;
revoke all on function public.vendor_portal_my_jobs() from public, anon;
grant execute on function public.vendor_portal_my_jobs() to authenticated;
revoke all on function public.vendor_portal_is_assigned(uuid) from public, anon;
grant execute on function public.vendor_portal_is_assigned(uuid) to authenticated;

drop policy if exists vendor_portal_files_insert on public.vendor_portal_files;
create policy vendor_portal_files_insert on public.vendor_portal_files for insert to authenticated
with check (
  uploaded_by = auth.uid()
  and public.vendor_portal_job_matches(job_id,order_id,partner_id)
  and (
    (public.orderhub_can_manage_work() and uploaded_role = 'admin')
    or (public.vendor_portal_is_assigned(job_id) and uploaded_role = 'vendor' and category in ('proof','invoice','payment_proof'))
  )
);
drop policy if exists vendor_portal_notes_insert on public.vendor_portal_notes;
create policy vendor_portal_notes_insert on public.vendor_portal_notes for insert to authenticated
with check (
  author_id = auth.uid()
  and public.vendor_portal_job_matches(job_id,order_id,partner_id)
  and (
    (public.orderhub_can_manage_work() and author_role = 'admin')
    or (public.vendor_portal_is_assigned(job_id) and author_role = 'vendor')
  )
);
drop policy if exists vendor_portal_bills_vendor_insert on public.vendor_portal_bills;
create policy vendor_portal_bills_vendor_insert on public.vendor_portal_bills for insert to authenticated
with check (
  submitted_by = auth.uid()
  and public.vendor_portal_job_matches(job_id,order_id,partner_id)
  and public.vendor_portal_is_assigned(job_id)
);

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='vendor_portal_files') then
      alter publication supabase_realtime add table public.vendor_portal_files;
    end if;
  end if;
end $$;
