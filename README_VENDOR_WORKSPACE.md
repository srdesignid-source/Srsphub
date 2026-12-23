# SRSP Vendor Workspace V1

This branch adds a vendor workspace to the existing SRSP OrderHub repository.

## Design
- The OrderHub navigation has a new **Produksi Vendor** entry that opens `vendor.html`.
- One vendor portal account sees the list of jobs assigned to its partner record.
- OrderHub admins can choose a default vendor partner and enable automatic assignment for newly created orders whose `order_type` contains "Jersey" (for example, "Custom Jersey").
- Each job has a 10-stage checklist, private files, image previews for uploaded image files, proof uploads, shared notes, vendor invoices, and payment confirmation.
- Existing order and customer/payment data is not copied into a second database. The portal reads the existing SRSP PROJECT HUB project.

## Supabase changes
Two additive migrations were applied to project `ztqnvuusizzsawpkgmcs` (SRSP PROJECT HUB):
- `supabase/migrations/202612230001_vendor_workspace.sql`
- `supabase/migrations/202612230002_vendor_workspace_hardening.sql`
- `supabase/migrations/202612230003_vendor_order_previews.sql`

The migrations create vendor portal tables, RLS policies, a private storage bucket, the default-vendor setting, an automatic job assignment trigger, RPCs for vendor jobs, account linking and payment receipt confirmation, plus restricted access to image references already attached to assigned orders.

The default vendor is currently unset, so the new auto-assignment trigger does not assign any new orders until an admin selects a default vendor in the portal.

## First-time setup
1. Create a Supabase Auth user for the vendor in the existing SRSP PROJECT HUB project. Use an email/password controlled by the vendor and share it privately.
2. Merge/deploy this feature branch so the OrderHub navigation and `vendor.html` are served from the same site origin.
3. Sign in to OrderHub with an approved admin account, open **Produksi Vendor**, select the vendor partner, and save the default vendor setting.
4. In the portal's **Hubungkan akun vendor** section, enter the vendor's Auth email and select the matching partner. The email must already exist in Supabase Auth.
5. Test with a non-critical sample order: confirm automatic assignment, file upload/download, checklist updates, notes, invoice submission, payment evidence, and vendor receipt confirmation.
6. Check the RLS rules and storage access with both admin and vendor accounts before using production orders.

## Important
- This is a feature branch and has not been merged to `main` or confirmed deployed to Cloudflare Pages.
- Do not use real production orders until the portal is deployed and tested with both account types.
- Private source files use signed URLs. Do not change the bucket to public.
- Vendor accounts do not have access to all customer orders or the main OrderHub admin dashboard.
- The app is a first functional pass; test on mobile and desktop, especially file previews and payment flows, before relying on it for financial reconciliation.
