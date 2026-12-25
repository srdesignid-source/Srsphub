-- Default new app access grants to off until the owner explicitly saves permissions.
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
    coalesce(a.can_access_orderhub,false),
    coalesce(a.can_access_vendor,false),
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
revoke all on function public.orderhub_list_app_access() from public,anon;
grant execute on function public.orderhub_list_app_access() to authenticated;