-- SRSP Vendor Workspace V1.2: admin settings RPC and least-privilege grants.
-- Additive only; preserves all existing order and payment data.
create or replace function public.vendor_portal_admin_get_settings()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v jsonb;
begin
  if not public.orderhub_can_manage_work() then
    raise exception 'Hanya admin SRSP yang dapat membaca pengaturan vendor.';
  end if;
  select jsonb_build_object(
    'singleton', singleton,
    'default_partner_id', default_partner_id,
    'auto_assign_jersey', auto_assign_jersey,
    'updated_by', updated_by,
    'updated_at', updated_at
  ) into v
  from public.vendor_portal_settings
  where singleton = true;
  return v;
end;
$$;

create or replace function public.vendor_portal_admin_save_settings(
  p_default_partner_id uuid,
  p_auto_assign_jersey boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.orderhub_can_manage_work() then
    raise exception 'Hanya admin SRSP yang dapat mengubah pengaturan vendor.';
  end if;
  if p_default_partner_id is not null and not exists (
    select 1 from public.orderhub_partners
    where id = p_default_partner_id and is_active = true and partner_type = 'vendor'
  ) then
    raise exception 'Vendor utama tidak ditemukan atau tidak aktif.';
  end if;
  insert into public.vendor_portal_settings(singleton, default_partner_id, auto_assign_jersey, updated_by, updated_at)
  values (true, p_default_partner_id, coalesce(p_auto_assign_jersey, true), auth.uid(), now())
  on conflict (singleton) do update
    set default_partner_id = excluded.default_partner_id,
        auto_assign_jersey = excluded.auto_assign_jersey,
        updated_by = auth.uid(),
        updated_at = now();
end;
$$;

revoke all on function public.vendor_portal_admin_get_settings() from public, anon;
revoke all on function public.vendor_portal_admin_save_settings(uuid, boolean) from public, anon;
grant execute on function public.vendor_portal_admin_get_settings() to authenticated;
grant execute on function public.vendor_portal_admin_save_settings(uuid, boolean) to authenticated;

-- Explicit table grants are required in addition to RLS policies.
grant select, insert, update on public.vendor_portal_settings to authenticated;
grant select on public.vendor_portal_accounts to authenticated;
