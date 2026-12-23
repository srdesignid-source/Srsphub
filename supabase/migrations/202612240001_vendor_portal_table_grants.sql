-- Vendor workspace grants fix (2026-12-24)
-- Authenticated users need SQL privileges in addition to RLS policies.
-- Existing row-level policies remain the access boundary; no operational rows are changed.
grant select, insert, update, delete on public.vendor_portal_accounts to authenticated;
grant select, insert, update, delete on public.vendor_portal_settings to authenticated;
grant select, insert, update, delete on public.vendor_portal_files to authenticated;
grant select, insert, update, delete on public.vendor_portal_checklist to authenticated;
grant select, insert, update, delete on public.vendor_portal_notes to authenticated;
grant select, insert, update, delete on public.vendor_portal_bills to authenticated;
grant select, insert, update, delete on public.vendor_portal_payments to authenticated;
