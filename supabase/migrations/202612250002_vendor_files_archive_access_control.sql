-- Vendor file archive, finish-stage confirmation, and application-level access.
-- Applied to Supabase project SRSP PROJECT HUB. Existing production data is preserved.

alter table public.vendor_portal_files
  add column if not exists archived_at timestamptz,
  add column if not exists archived_by uuid references auth.users(id) on delete set null,
  add column if not exists archive_reason text;

create index if not exists vendor_portal_files_active_job_idx
  on public.vendor_portal_files(job_id, created_at desc)
  where archived_at is null;

create table if not exists public.orderhub_user_app_access (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null default '',
  display_name text not null default '',
  can_access_orderhub boolean not null default false,
  can_access_vendor boolean not null default false,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table public.orderhub_user_app_access enable row level security;
revoke all on public.orderhub_user_app_access from anon, authenticated;

insert into public.orderhub_user_app_access
  (user_id,email,display_name,can_access_orderhub,can_access_vendor,updated_by)
select p.id, coalesce(p.email,u.email,''), coalesce(p.display_name,u.raw_user_meta_data->>'display_name',u.email,''),
       (p.access_status='approved' and p.role in ('owner','admin')),
       (p.access_status='approved' and p.role in ('owner','admin')),
       null
from public.profiles p join auth.users u on u.id=p.id
on conflict (user_id) do nothing;

insert into public.orderhub_user_app_access
  (user_id,email,display_name,can_access_orderhub,can_access_vendor,updated_by)
select va.user_id, coalesce(u.email,''), coalesce(u.raw_user_meta_data->>'display_name',u.email,''),
       false, bool_or(va.is_active), null
from public.vendor_portal_accounts va join auth.users u on u.id=va.user_id
group by va.user_id,u.email,u.raw_user_meta_data
on conflict (user_id) do nothing;

create or replace function public.orderhub_get_my_app_access()
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'can_access_orderhub', coalesce(a.can_access_orderhub,false),
    'can_access_vendor', coalesce(a.can_access_vendor,false)
  )
  from (select auth.uid() as user_id) me
  left join public.orderhub_user_app_access a on a.user_id=me.user_id
  where me.user_id is not null
  union all
  select jsonb_build_object('can_access_orderhub',false,'can_access_vendor',false)
  where auth.uid() is null
     or not exists(select 1 from public.orderhub_user_app_access x where x.user_id=auth.uid())
  limit 1;
$$;

create or replace function public.orderhub_list_app_access()
returns table(
  user_id uuid,email text,display_name text,role text,access_status text,
  is_vendor_account boolean,partner_name text,has_hub_profile boolean,
  can_access_orderhub boolean,can_access_vendor boolean,updated_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.orderhub_can_manage_work() then
    raise exception 'Hanya manager SRSP yang dapat mengelola akses aplikasi.';
  end if;
  return query
  select u.id,coalesce(p.email,u.email,'')::text,
    coalesce(p.display_name,nullif(u.raw_user_meta_data->>'display_name',''),u.email,'')::text,
    p.role::text,p.access_status::text,coalesce(v.is_vendor,false),v.partner_name::text,
    (p.id is not null and p.access_status='approved' and p.role in ('owner','admin')),
    coalesce(a.can_access_orderhub,(p.id is not null and p.access_status='approved' and p.role in ('owner','admin')),false),
    coalesce(a.can_access_vendor,((p.id is not null and p.access_status='approved' and p.role in ('owner','admin')) or coalesce(v.is_vendor,false)),false),
    a.updated_at
  from auth.users u
  left join public.profiles p on p.id=u.id
  left join lateral (
    select bool_or(va.is_active) as is_vendor,
      string_agg(distinct op.name, ', ' order by op.name) as partner_name
    from public.vendor_portal_accounts va
    left join public.orderhub_partners op on op.id=va.partner_id
    where va.user_id=u.id
  ) v on true
  left join public.orderhub_user_app_access a on a.user_id=u.id
  where p.id is not null or coalesce(v.is_vendor,false)
  order by coalesce(p.display_name,u.email,'');
end;
$$;

create or replace function public.orderhub_set_app_access(
  p_user_id uuid,p_can_access_orderhub boolean,p_can_access_vendor boolean
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_email text;v_name text;v_profile_ok boolean;v_vendor_ok boolean;v_last_manager boolean;
begin
  if auth.uid() is null or not public.orderhub_can_manage_work() then
    raise exception 'Hanya manager SRSP yang dapat mengubah akses aplikasi.';
  end if;
  if p_user_id is null or p_can_access_orderhub is null or p_can_access_vendor is null then
    raise exception 'Akun dan pilihan akses wajib diisi.';
  end if;
  select u.email,coalesce(nullif(u.raw_user_meta_data->>'display_name',''),u.email,'')
    into v_email,v_name from auth.users u where u.id=p_user_id;
  if not found then raise exception 'Akun Supabase tidak ditemukan.'; end if;
  select exists(select 1 from public.profiles p where p.id=p_user_id and p.access_status='approved' and p.role in ('owner','admin')) into v_profile_ok;
  select exists(select 1 from public.vendor_portal_accounts va where va.user_id=p_user_id and va.is_active) into v_vendor_ok;
  if p_can_access_orderhub and not v_profile_ok then
    raise exception 'Akses SRSP Hub hanya dapat diberikan kepada akun yang sudah memiliki profil admin SRSP dan statusnya disetujui.';
  end if;
  if p_can_access_vendor and not (v_profile_ok or v_vendor_ok) then
    raise exception 'Akun harus memiliki profil admin SRSP yang disetujui atau ditautkan ke vendor aktif.';
  end if;
  if p_user_id=auth.uid() and not p_can_access_orderhub then
    raise exception 'Untuk mencegah manager terkunci dari pengaturan, akses SRSP Hub milik akun yang sedang login tidak dapat dimatikan dari sini.';
  end if;
  if not p_can_access_orderhub then
    select (
      select count(*) from public.profiles p
      join public.orderhub_user_app_access a on a.user_id=p.id
      where p.access_status='approved' and p.role in ('owner','admin') and a.can_access_orderhub and p.id<>p_user_id
    )=0 and exists(select 1 from public.profiles p where p.id=p_user_id and p.access_status='approved' and p.role in ('owner','admin'))
    into v_last_manager;
    if coalesce(v_last_manager,false) then raise exception 'Akses Hub tidak bisa dicabut karena akun ini adalah satu-satunya manager yang masih memiliki akses.'; end if;
  end if;
  insert into public.orderhub_user_app_access(user_id,email,display_name,can_access_orderhub,can_access_vendor,updated_by,updated_at)
  values(p_user_id,coalesce(v_email,''),coalesce(v_name,''),p_can_access_orderhub,p_can_access_vendor,auth.uid(),now())
  on conflict(user_id) do update set email=excluded.email,display_name=excluded.display_name,
    can_access_orderhub=excluded.can_access_orderhub,can_access_vendor=excluded.can_access_vendor,
    updated_by=excluded.updated_by,updated_at=now();
end;
$$;

create or replace function public.orderhub_is_approved()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from public.profiles p
    join public.orderhub_user_app_access a on a.user_id=p.id
    where p.id=auth.uid() and p.access_status='approved' and a.can_access_orderhub is true);
$$;

create or replace function public.orderhub_can_manage_work()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from public.profiles p
    join public.orderhub_user_app_access a on a.user_id=p.id
    where p.id=auth.uid() and p.access_status='approved' and p.role in ('owner','admin')
      and (a.can_access_orderhub is true or a.can_access_vendor is true));
$$;

create or replace function public.vendor_portal_file_archive(p_file_id uuid,p_reason text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_file public.vendor_portal_files%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  select * into v_file from public.vendor_portal_files where id=p_file_id for update;
  if not found then raise exception 'File tidak ditemukan.'; end if;
  if not public.orderhub_can_manage_work() and (v_file.category<>'proof' or not public.vendor_portal_is_assigned(v_file.job_id)) then
    raise exception 'Akses ditolak. Vendor hanya dapat mengarsipkan bukti kerja milik pekerjaannya.';
  end if;
  if v_file.archived_at is not null then return; end if;
  update public.vendor_portal_files set archived_at=now(),archived_by=auth.uid(),archive_reason=left(coalesce(p_reason,''),300) where id=p_file_id;
end;
$$;

create or replace function public.vendor_portal_file_restore(p_file_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_file public.vendor_portal_files%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  select * into v_file from public.vendor_portal_files where id=p_file_id for update;
  if not found then raise exception 'File tidak ditemukan.'; end if;
  if not public.orderhub_can_manage_work() and (v_file.category<>'proof' or not public.vendor_portal_is_assigned(v_file.job_id)) then
    raise exception 'Akses ditolak. Vendor hanya dapat memulihkan bukti kerja milik pekerjaannya.';
  end if;
  update public.vendor_portal_files set archived_at=null,archived_by=null,archive_reason=null where id=p_file_id;
end;
$$;

create or replace function public.vendor_portal_finish_and_archive_job(p_job_id uuid,p_stage_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_stage public.vendor_portal_checklist%rowtype;
begin
  if auth.uid() is null or not (public.orderhub_can_manage_work() or public.vendor_portal_is_assigned(p_job_id)) then
    raise exception 'Akses ditolak untuk menyelesaikan pekerjaan ini.';
  end if;
  select * into v_stage from public.vendor_portal_checklist where id=p_stage_id and job_id=p_job_id for update;
  if not found or lower(trim(v_stage.stage_label))<>'selesai' then raise exception 'Tahap Selesai untuk pekerjaan ini tidak ditemukan.'; end if;
  update public.vendor_portal_checklist set status='Selesai',completed_at=now(),updated_at=now(),updated_by=auth.uid() where id=p_stage_id;
  update public.order_vendor_jobs set vendor_archived_at=coalesce(vendor_archived_at,now()),
    vendor_archived_by=coalesce(vendor_archived_by,auth.uid()),updated_at=now(),updated_by=auth.uid() where id=p_job_id;
end;
$$;

revoke all on function public.orderhub_get_my_app_access() from public,anon;
revoke all on function public.orderhub_list_app_access() from public,anon;
revoke all on function public.orderhub_set_app_access(uuid,boolean,boolean) from public,anon;
revoke all on function public.vendor_portal_file_archive(uuid,text) from public,anon;
revoke all on function public.vendor_portal_file_restore(uuid) from public,anon;
revoke all on function public.vendor_portal_finish_and_archive_job(uuid,uuid) from public,anon;
grant execute on function public.orderhub_get_my_app_access() to authenticated;
grant execute on function public.orderhub_list_app_access() to authenticated;
grant execute on function public.orderhub_set_app_access(uuid,boolean,boolean) to authenticated;
grant execute on function public.vendor_portal_file_archive(uuid,text) to authenticated;
grant execute on function public.vendor_portal_file_restore(uuid) to authenticated;
grant execute on function public.vendor_portal_finish_and_archive_job(uuid,uuid) to authenticated;
