-- Allow accounts with Vendor Workspace permission (but not Hub permission)
-- to resolve their own profile for role selection in vendor.html.
create or replace function public.orderhub_has_vendor_access()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from public.orderhub_user_app_access a
    where a.user_id=auth.uid() and a.can_access_vendor is true);
$$;
revoke all on function public.orderhub_has_vendor_access() from public, anon;
grant execute on function public.orderhub_has_vendor_access() to authenticated;

drop policy if exists orderhub_profiles_read on public.profiles;
create policy orderhub_profiles_read on public.profiles
  for select to authenticated
  using (
    public.orderhub_is_owner()
    or (id=auth.uid() and (public.orderhub_is_approved() or public.orderhub_has_vendor_access()))
  );
