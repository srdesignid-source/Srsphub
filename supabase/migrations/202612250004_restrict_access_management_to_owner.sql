-- Restrict app permission management to the account identified by orderhub_is_owner().
-- Prevent an ordinary vendor/admin account from granting itself broader app access.
create or replace function public.orderhub_list_app_access()
returns table(
  user_id uuid,email text,display_name text,role text,access_status text,
  is_vendor_account boolean,partner_name text,has_hub_profile boolean,
  can_access_orderhub boolean,can_access_vendor boolean,updated_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.orderhub_is_owner() then
    raise exception 'Hanya pemilik SRSP yang dapat mengelola akses aplikasi.';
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
    from public.vendor_portal_accounts va left join public.orderhub_partners op on op.id=va.partner_id
    where va.user_id=u.id
  ) v on true
  left join public.orderhub_user_app_access a on a.user_id=u.id
  where p.id is not null or coalesce(v.is_vendor,false)
  order by coalesce(p.display_name,u.email,'');
end;
$$;

create or replace function public.orderhub_set_app_access(p_user_id uuid,p_can_access_orderhub boolean,p_can_access_vendor boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_email text;v_name text;v_profile_ok boolean;v_vendor_ok boolean;v_last_manager boolean;
begin
  if auth.uid() is null or not public.orderhub_is_owner() then
    raise exception 'Hanya pemilik SRSP yang dapat mengubah akses aplikasi.';
  end if;
  if p_user_id is null or p_can_access_orderhub is null or p_can_access_vendor is null then raise exception 'Akun dan pilihan akses wajib diisi.'; end if;
  select u.email,coalesce(nullif(u.raw_user_meta_data->>'display_name',''),u.email,'') into v_email,v_name from auth.users u where u.id=p_user_id;
  if not found then raise exception 'Akun Supabase tidak ditemukan.'; end if;
  select exists(select 1 from public.profiles p where p.id=p_user_id and p.access_status='approved' and p.role in ('owner','admin')) into v_profile_ok;
  select exists(select 1 from public.vendor_portal_accounts va where va.user_id=p_user_id and va.is_active) into v_vendor_ok;
  if p_can_access_orderhub and not v_profile_ok then raise exception 'Akses SRSP Hub hanya dapat diberikan kepada akun yang sudah memiliki profil admin SRSP dan statusnya disetujui.'; end if;
  if p_can_access_vendor and not (v_profile_ok or v_vendor_ok) then raise exception 'Akun harus memiliki profil admin SRSP yang disetujui atau ditautkan ke vendor aktif.'; end if;
  if p_user_id=auth.uid() and not p_can_access_orderhub then raise exception 'Akses SRSP Hub milik akun yang sedang login tidak dapat dimatikan dari sini.'; end if;
  if not p_can_access_orderhub then
    select (
      select count(*) from public.profiles p join public.orderhub_user_app_access a on a.user_id=p.id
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
revoke all on function public.orderhub_list_app_access() from public,anon;
revoke all on function public.orderhub_set_app_access(uuid,boolean,boolean) from public,anon;
grant execute on function public.orderhub_list_app_access() to authenticated;
grant execute on function public.orderhub_set_app_access(uuid,boolean,boolean) to authenticated;