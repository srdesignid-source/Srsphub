-- Enforce separate permissions for SRSP Hub and Vendor Workspace.
-- This migration is additive; no orders, payments, vendor jobs, or storage objects are deleted.

create or replace function public.orderhub_can_manage_vendor_portal()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    join public.orderhub_user_app_access a on a.user_id=p.id
    where p.id=auth.uid() and p.access_status='approved'
      and p.role in ('owner','admin') and a.can_access_vendor is true
  );
$$;
revoke all on function public.orderhub_can_manage_vendor_portal() from public,anon;
grant execute on function public.orderhub_can_manage_vendor_portal() to authenticated;

-- Hub manager permission must depend only on the Hub access flag.
create or replace function public.orderhub_can_manage_work()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    join public.orderhub_user_app_access a on a.user_id=p.id
    where p.id=auth.uid() and p.access_status='approved'
      and p.role in ('owner','admin') and a.can_access_orderhub is true
  );
$$;
revoke all on function public.orderhub_can_manage_work() from public,anon;
grant execute on function public.orderhub_can_manage_work() to authenticated;

create or replace function public.vendor_portal_is_assigned(p_job_id uuid)
returns boolean language sql stable security definer set search_path = 'public','pg_temp'
as $$
  select exists (
    select 1 from public.order_vendor_jobs j
    join public.vendor_portal_accounts va on va.partner_id=j.partner_id
    join public.orderhub_user_app_access aa on aa.user_id=va.user_id and aa.can_access_vendor is true
    where j.id=p_job_id and va.user_id=auth.uid() and va.is_active
  );
$$;
revoke all on function public.vendor_portal_is_assigned(uuid) from public,anon;
grant execute on function public.vendor_portal_is_assigned(uuid) to authenticated;

create or replace function public.vendor_portal_my_jobs()
returns table(
  job_id uuid, order_id uuid, order_no text, order_type text, quantity integer,
  deadline date, order_status text, archived_at timestamptz, partner_id uuid,
  partner_name text, job_type text, setting_status text, delivery_status text,
  file_version text, job_notes text, job_created_at timestamptz,
  job_archived_at timestamptz, job_print_count integer, job_last_printed_at timestamptz,
  order_title text, customer_name text, fabric_material text, manager_note text
)
language sql stable security definer set search_path = 'public','pg_temp'
as $$
  select j.id,o.id,o.order_no,o.order_type,o.quantity,o.deadline,o.status,o.archived_at,
    j.partner_id,j.partner_name_snapshot,j.job_type,j.setting_status,j.delivery_status,
    j.file_version,j.notes,j.created_at,j.vendor_archived_at,j.print_count,j.last_printed_at,
    o.order_title,o.customer_name,j.fabric_material,j.manager_note
  from public.order_vendor_jobs j
  join public.orders o on o.id=j.order_id
  join public.vendor_portal_accounts va on va.partner_id=j.partner_id
  join public.orderhub_user_app_access aa on aa.user_id=va.user_id and aa.can_access_vendor is true
  where va.user_id=auth.uid() and va.is_active
  order by (j.vendor_archived_at is not null),o.deadline nulls last,j.created_at desc;
$$;
grant execute on function public.vendor_portal_my_jobs() to authenticated;

create or replace function public.vendor_portal_my_order_attachments()
returns table(job_id uuid,order_id uuid,attachment_id uuid,storage_path text,file_name text,mime_type text,file_size bigint,created_at timestamptz)
language sql stable security definer set search_path = 'public','pg_temp'
as $$
  select distinct j.id,a.order_id,a.id,a.storage_path,a.file_name,a.mime_type,a.file_size,a.created_at
  from public.order_attachments a
  join public.order_vendor_jobs j on j.order_id=a.order_id
  join public.vendor_portal_accounts va on va.partner_id=j.partner_id
  join public.orderhub_user_app_access aa on aa.user_id=va.user_id and aa.can_access_vendor is true
  where va.user_id=auth.uid() and va.is_active;
$$;
grant execute on function public.vendor_portal_my_order_attachments() to authenticated;

create or replace function public.vendor_portal_admin_get_settings()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v jsonb;
begin
  if not public.orderhub_can_manage_vendor_portal() then raise exception 'Hanya manager dengan akses Vendor Workspace dapat membaca pengaturan vendor.'; end if;
  select jsonb_build_object('singleton',singleton,'default_partner_id',default_partner_id,
    'auto_assign_jersey',auto_assign_jersey,'updated_by',updated_by,'updated_at',updated_at)
  into v from public.vendor_portal_settings where singleton=true;
  return v;
end;
$$;
grant execute on function public.vendor_portal_admin_get_settings() to authenticated;

create or replace function public.vendor_portal_admin_save_settings(p_default_partner_id uuid,p_auto_assign_jersey boolean)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not public.orderhub_can_manage_vendor_portal() then raise exception 'Hanya manager dengan akses Vendor Workspace dapat mengubah pengaturan vendor.'; end if;
  if p_default_partner_id is not null and not exists(select 1 from public.orderhub_partners where id=p_default_partner_id and is_active=true and partner_type='vendor') then
    raise exception 'Vendor utama tidak ditemukan atau tidak aktif.';
  end if;
  insert into public.vendor_portal_settings(singleton,default_partner_id,auto_assign_jersey,updated_by,updated_at)
  values(true,p_default_partner_id,coalesce(p_auto_assign_jersey,true),auth.uid(),now())
  on conflict(singleton) do update set default_partner_id=excluded.default_partner_id,
    auto_assign_jersey=excluded.auto_assign_jersey,updated_by=auth.uid(),updated_at=now();
end;
$$;
grant execute on function public.vendor_portal_admin_save_settings(uuid,boolean) to authenticated;

create or replace function public.vendor_portal_admin_set_manager_note(p_job_id uuid,p_note text)
returns void language plpgsql security definer set search_path = 'public','pg_temp'
as $$
begin
  if not public.orderhub_can_manage_vendor_portal() then raise exception 'Hanya manager dengan akses Vendor Workspace yang dapat mengubah catatan kerja.'; end if;
  update public.order_vendor_jobs set manager_note=left(coalesce(p_note,''),3000),updated_at=now(),updated_by=auth.uid() where id=p_job_id;
  if not found then raise exception 'Pekerjaan tidak ditemukan.'; end if;
end;
$$;
grant execute on function public.vendor_portal_admin_set_manager_note(uuid,text) to authenticated;

create or replace function public.vendor_portal_admin_set_material(p_job_id uuid,p_material text)
returns void language plpgsql security definer set search_path = 'public','pg_temp'
as $$
begin
  if not public.orderhub_can_manage_vendor_portal() then raise exception 'Hanya manager dengan akses Vendor Workspace yang dapat mengubah bahan kain.'; end if;
  update public.order_vendor_jobs set fabric_material=left(coalesce(p_material,''),500),updated_at=now(),updated_by=auth.uid() where id=p_job_id;
  if not found then raise exception 'Pekerjaan tidak ditemukan.'; end if;
end;
$$;
grant execute on function public.vendor_portal_admin_set_material(uuid,text) to authenticated;

create or replace function public.vendor_portal_link_account(p_email text,p_partner_id uuid)
returns void language plpgsql security definer set search_path = 'public','pg_temp'
as $$
declare v_user_id uuid;
begin
  if not public.orderhub_can_manage_vendor_portal() then raise exception 'Hanya manager dengan akses Vendor Workspace yang dapat menghubungkan akun vendor.'; end if;
  if coalesce(trim(p_email),'')='' then raise exception 'Email vendor wajib diisi.'; end if;
  if not exists(select 1 from public.orderhub_partners where id=p_partner_id and is_active=true) then raise exception 'Partner tidak ditemukan atau tidak aktif.'; end if;
  select u.id into v_user_id from auth.users u where lower(u.email)=lower(trim(p_email)) limit 1;
  if v_user_id is null then raise exception 'Akun Auth untuk email tersebut belum ada. Buat akun terlebih dahulu di Supabase Authentication.'; end if;
  insert into public.vendor_portal_accounts(user_id,partner_id,is_active,created_by) values(v_user_id,p_partner_id,true,auth.uid())
  on conflict(user_id) do update set partner_id=excluded.partner_id,is_active=true,created_by=auth.uid();
  insert into public.orderhub_user_app_access(user_id,email,display_name,can_access_orderhub,can_access_vendor,updated_by)
  select v_user_id,coalesce(u.email,''),coalesce(nullif(u.raw_user_meta_data->>'display_name',''),u.email,''),false,true,auth.uid()
  from auth.users u where u.id=v_user_id
  on conflict(user_id) do update set can_access_vendor=true,updated_by=auth.uid(),updated_at=now();
end;
$$;
grant execute on function public.vendor_portal_link_account(text,uuid) to authenticated;

create or replace function public.vendor_portal_archive_job(p_job_id uuid)
returns void language plpgsql security definer set search_path = 'public','pg_temp'
as $$
begin
  if not (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(p_job_id)) then raise exception 'Anda tidak memiliki akses untuk mengarsipkan pekerjaan ini.'; end if;
  update public.order_vendor_jobs set vendor_archived_at=coalesce(vendor_archived_at,now()),
    vendor_archived_by=coalesce(vendor_archived_by,auth.uid()),updated_at=now(),updated_by=auth.uid() where id=p_job_id;
  if not found then raise exception 'Pekerjaan tidak ditemukan.'; end if;
end;
$$;
grant execute on function public.vendor_portal_archive_job(uuid) to authenticated;

create or replace function public.vendor_portal_log_print(p_job_id uuid)
returns void language plpgsql security definer set search_path = 'public','pg_temp'
as $$
declare v_count integer;
begin
  if not (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(p_job_id)) then raise exception 'Anda tidak memiliki akses untuk mencatat cetak pekerjaan ini.'; end if;
  update public.order_vendor_jobs set print_count=coalesce(print_count,0)+1,last_printed_at=now(),
    last_printed_by=auth.uid(),updated_at=now(),updated_by=auth.uid()
  where id=p_job_id returning print_count into v_count;
  if v_count is null then raise exception 'Pekerjaan tidak ditemukan.'; end if;
  insert into public.vendor_portal_print_log(job_id,printed_by,print_number) values(p_job_id,auth.uid(),v_count);
end;
$$;
grant execute on function public.vendor_portal_log_print(uuid) to authenticated;

create or replace function public.vendor_portal_archive_order_attachment(p_job_id uuid,p_attachment_id uuid,p_reason text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_order_id uuid;
begin
  if auth.uid() is null or not (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(p_job_id)) then raise exception 'Akses ditolak untuk mengarsipkan file order ini.'; end if;
  select order_id into v_order_id from public.order_vendor_jobs where id=p_job_id;
  if v_order_id is null then raise exception 'Pekerjaan vendor tidak ditemukan.'; end if;
  if not exists(select 1 from public.order_attachments a where a.id=p_attachment_id and a.order_id=v_order_id) then raise exception 'File tidak terhubung dengan order vendor ini.'; end if;
  insert into public.vendor_portal_order_attachment_archive(job_id,attachment_id,archived_at,archived_by,archive_reason)
  values(p_job_id,p_attachment_id,now(),auth.uid(),left(coalesce(p_reason,''),300))
  on conflict(job_id,attachment_id) do update set archived_at=now(),archived_by=auth.uid(),archive_reason=left(coalesce(p_reason,''),300);
end;
$$;
grant execute on function public.vendor_portal_archive_order_attachment(uuid,uuid,text) to authenticated;

create or replace function public.vendor_portal_restore_order_attachment(p_job_id uuid,p_attachment_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(p_job_id)) then raise exception 'Akses ditolak untuk memulihkan file order ini.'; end if;
  delete from public.vendor_portal_order_attachment_archive where job_id=p_job_id and attachment_id=p_attachment_id;
end;
$$;
grant execute on function public.vendor_portal_restore_order_attachment(uuid,uuid) to authenticated;

create or replace function public.vendor_portal_file_archive(p_file_id uuid,p_reason text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_file public.vendor_portal_files%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  select * into v_file from public.vendor_portal_files where id=p_file_id for update;
  if not found then raise exception 'File tidak ditemukan.'; end if;
  if not public.orderhub_can_manage_vendor_portal() and (v_file.category<>'proof' or not public.vendor_portal_is_assigned(v_file.job_id)) then
    raise exception 'Akses ditolak. Vendor hanya dapat mengarsipkan bukti kerja milik pekerjaannya.';
  end if;
  if v_file.archived_at is not null then return; end if;
  update public.vendor_portal_files set archived_at=now(),archived_by=auth.uid(),archive_reason=left(coalesce(p_reason,''),300) where id=p_file_id;
end;
$$;
grant execute on function public.vendor_portal_file_archive(uuid,text) to authenticated;

create or replace function public.vendor_portal_file_restore(p_file_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_file public.vendor_portal_files%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  select * into v_file from public.vendor_portal_files where id=p_file_id for update;
  if not found then raise exception 'File tidak ditemukan.'; end if;
  if not public.orderhub_can_manage_vendor_portal() and (v_file.category<>'proof' or not public.vendor_portal_is_assigned(v_file.job_id)) then
    raise exception 'Akses ditolak. Vendor hanya dapat memulihkan bukti kerja milik pekerjaannya.';
  end if;
  update public.vendor_portal_files set archived_at=null,archived_by=null,archive_reason=null where id=p_file_id;
end;
$$;
grant execute on function public.vendor_portal_file_restore(uuid) to authenticated;

create or replace function public.vendor_portal_finish_and_archive_job(p_job_id uuid,p_stage_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_stage public.vendor_portal_checklist%rowtype;
begin
  if auth.uid() is null or not (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(p_job_id)) then raise exception 'Akses ditolak untuk menyelesaikan pekerjaan ini.'; end if;
  select * into v_stage from public.vendor_portal_checklist where id=p_stage_id and job_id=p_job_id for update;
  if not found or lower(trim(v_stage.stage_label))<>'selesai' then raise exception 'Tahap Selesai untuk pekerjaan ini tidak ditemukan.'; end if;
  update public.vendor_portal_checklist set status='Selesai',completed_at=now(),updated_at=now(),updated_by=auth.uid() where id=p_stage_id;
  update public.order_vendor_jobs set vendor_archived_at=coalesce(vendor_archived_at,now()),
    vendor_archived_by=coalesce(vendor_archived_by,auth.uid()),updated_at=now(),updated_by=auth.uid() where id=p_job_id;
end;
$$;
grant execute on function public.vendor_portal_finish_and_archive_job(uuid,uuid) to authenticated;

create or replace function public.vendor_portal_confirm_payment(p_payment_id uuid,p_accept boolean,p_note text default '')
returns void language plpgsql security definer set search_path = 'public','pg_temp'
as $$
declare v_bill_id uuid;
begin
  update public.vendor_portal_payments p
  set status=case when p_accept then 'Dikonfirmasi vendor' else 'Disengketakan' end,
      vendor_confirmed_by=auth.uid(),vendor_confirmed_at=now(),vendor_note=left(coalesce(p_note,''),2000)
  where p.id=p_payment_id and public.vendor_portal_is_assigned(p.job_id) and p.status='Menunggu konfirmasi vendor'
  returning bill_id into v_bill_id;
  if v_bill_id is null then raise exception 'Pembayaran tidak ditemukan, sudah diproses, atau tidak ditugaskan kepada akun ini.'; end if;
  update public.vendor_portal_bills b set status=case
    when coalesce((select sum(p.amount) from public.vendor_portal_payments p where p.bill_id=b.id and p.status='Dikonfirmasi vendor'),0)>=b.amount then 'Lunas'
    when coalesce((select sum(p.amount) from public.vendor_portal_payments p where p.bill_id=b.id and p.status='Dikonfirmasi vendor'),0)>0 then 'Dibayar sebagian'
    else b.status end,updated_at=now() where b.id=v_bill_id;
end;
$$;
grant execute on function public.vendor_portal_confirm_payment(uuid,boolean,text) to authenticated;

-- Scope vendor tables separately; Hub access cannot by itself open Vendor data/functions.
drop policy if exists vendor_portal_accounts_admin_all on public.vendor_portal_accounts;
create policy vendor_portal_accounts_admin_all on public.vendor_portal_accounts
  for all to authenticated using (public.orderhub_can_manage_vendor_portal()) with check (public.orderhub_can_manage_vendor_portal());
drop policy if exists vendor_portal_accounts_select on public.vendor_portal_accounts;
create policy vendor_portal_accounts_select on public.vendor_portal_accounts
  for select to authenticated using (user_id=auth.uid() or public.orderhub_can_manage_vendor_portal());

drop policy if exists vendor_portal_checklist_admin_all on public.vendor_portal_checklist;
create policy vendor_portal_checklist_admin_all on public.vendor_portal_checklist
  for all to authenticated using (public.orderhub_can_manage_vendor_portal()) with check (public.orderhub_can_manage_vendor_portal());
drop policy if exists vendor_portal_checklist_select on public.vendor_portal_checklist;
create policy vendor_portal_checklist_select on public.vendor_portal_checklist
  for select to authenticated using (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(job_id));
drop policy if exists vendor_portal_checklist_vendor_update on public.vendor_portal_checklist;
create policy vendor_portal_checklist_vendor_update on public.vendor_portal_checklist
  for update to authenticated using (public.vendor_portal_is_assigned(job_id)) with check (public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_files_admin_update_delete on public.vendor_portal_files;
create policy vendor_portal_files_admin_update_delete on public.vendor_portal_files
  for all to authenticated using (public.orderhub_can_manage_vendor_portal()) with check (public.orderhub_can_manage_vendor_portal());
drop policy if exists vendor_portal_files_insert on public.vendor_portal_files;
create policy vendor_portal_files_insert on public.vendor_portal_files for insert to authenticated with check (
  uploaded_by=auth.uid() and public.vendor_portal_job_matches(job_id,order_id,partner_id)
  and (
    (public.orderhub_can_manage_vendor_portal() and uploaded_role='admin')
    or (public.vendor_portal_is_assigned(job_id) and uploaded_role='vendor'
      and category=any(array['proof','invoice','payment_proof','documentation']::text[]))
  )
);
drop policy if exists vendor_portal_files_select on public.vendor_portal_files;
create policy vendor_portal_files_select on public.vendor_portal_files
  for select to authenticated using (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_order_attachment_archive_select on public.vendor_portal_order_attachment_archive;
create policy vendor_portal_order_attachment_archive_select on public.vendor_portal_order_attachment_archive
  for select to authenticated using (public.orderhub_can_manage_vendor_portal() or public.vendor_portal_is_assigned(job_id));

drop policy if exists vendor_portal_storage_insert on storage.objects;
create policy vendor_portal_storage_insert on storage.objects for insert to authenticated with check (
  bucket_id='vendor-portal-private' and (
    public.orderhub_can_manage_vendor_portal()
    or (
      (storage.foldername(name))[3]=any(array['proof','invoice','payment_proof','documentation']::text[])
      and exists(select 1 from public.order_vendor_jobs j
        where j.id::text=(storage.foldername(objects.name))[2]
          and j.partner_id::text=(storage.foldername(objects.name))[1]
          and public.vendor_portal_is_assigned(j.id))
    )
  )
);
drop policy if exists vendor_portal_storage_select on storage.objects;
create policy vendor_portal_storage_select on storage.objects for select to authenticated using (
  bucket_id='vendor-portal-private' and (
    public.orderhub_can_manage_vendor_portal()
    or exists(select 1 from public.order_vendor_jobs j
      where j.id::text=(storage.foldername(objects.name))[2]
        and j.partner_id::text=(storage.foldername(objects.name))[1]
        and public.vendor_portal_is_assigned(j.id))
  )
);
drop policy if exists vendor_portal_storage_update_delete on storage.objects;
create policy vendor_portal_storage_update_delete on storage.objects for all to authenticated
  using (bucket_id='vendor-portal-private' and public.orderhub_can_manage_vendor_portal())
  with check (bucket_id='vendor-portal-private' and public.orderhub_can_manage_vendor_portal());

drop policy if exists vendor_portal_read_assigned_order_references on storage.objects;
create policy vendor_portal_read_assigned_order_references on storage.objects for select to authenticated using (
  bucket_id='order-references' and exists(
    select 1 from public.order_attachments a
    join public.order_vendor_jobs j on j.order_id=a.order_id
    where a.storage_path=objects.name and public.vendor_portal_is_assigned(j.id)
  )
);

revoke all on function public.vendor_portal_admin_get_settings() from public,anon;
revoke all on function public.vendor_portal_admin_save_settings(uuid,boolean) from public,anon;
revoke all on function public.vendor_portal_admin_set_manager_note(uuid,text) from public,anon;
revoke all on function public.vendor_portal_admin_set_material(uuid,text) from public,anon;
revoke all on function public.vendor_portal_link_account(text,uuid) from public,anon;
revoke all on function public.vendor_portal_archive_job(uuid) from public,anon;
revoke all on function public.vendor_portal_log_print(uuid) from public,anon;
revoke all on function public.vendor_portal_archive_order_attachment(uuid,uuid,text) from public,anon;
revoke all on function public.vendor_portal_restore_order_attachment(uuid,uuid) from public,anon;
revoke all on function public.vendor_portal_file_archive(uuid,text) from public,anon;
revoke all on function public.vendor_portal_file_restore(uuid) from public,anon;
revoke all on function public.vendor_portal_finish_and_archive_job(uuid,uuid) from public,anon;
revoke all on function public.vendor_portal_confirm_payment(uuid,boolean,text) from public,anon;
grant execute on function public.vendor_portal_admin_get_settings() to authenticated;
grant execute on function public.vendor_portal_admin_save_settings(uuid,boolean) to authenticated;
grant execute on function public.vendor_portal_admin_set_manager_note(uuid,text) to authenticated;
grant execute on function public.vendor_portal_admin_set_material(uuid,text) to authenticated;
grant execute on function public.vendor_portal_link_account(text,uuid) to authenticated;
grant execute on function public.vendor_portal_archive_job(uuid) to authenticated;
grant execute on function public.vendor_portal_log_print(uuid) to authenticated;
grant execute on function public.vendor_portal_archive_order_attachment(uuid,uuid,text) to authenticated;
grant execute on function public.vendor_portal_restore_order_attachment(uuid,uuid) to authenticated;
grant execute on function public.vendor_portal_file_archive(uuid,text) to authenticated;
grant execute on function public.vendor_portal_file_restore(uuid) to authenticated;
grant execute on function public.vendor_portal_finish_and_archive_job(uuid,uuid) to authenticated;
grant execute on function public.vendor_portal_confirm_payment(uuid,boolean,text) to authenticated;
