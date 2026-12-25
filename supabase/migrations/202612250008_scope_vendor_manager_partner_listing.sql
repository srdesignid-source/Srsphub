create or replace function public.vendor_portal_admin_get_partners()
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_partners jsonb;
begin
  if auth.uid() is null or not public.orderhub_can_manage_vendor_portal() then
    raise exception 'Akun tidak memiliki izin mengelola Vendor Workspace.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'partner_type',p.partner_type,
    'service_types',p.service_types,'is_active',p.is_active) order by p.name),'[]'::jsonb)
  into v_partners from public.orderhub_partners p where p.partner_type='vendor';
  return v_partners;
end;
$$;
revoke all on function public.vendor_portal_admin_get_partners() from public,anon;
grant execute on function public.vendor_portal_admin_get_partners() to authenticated;