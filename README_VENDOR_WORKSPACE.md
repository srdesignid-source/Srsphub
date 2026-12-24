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
- `supabase/migrations/202612240001_vendor_dispatch_and_job_title.sql`
- `supabase/migrations/202612240002_vendor_rpc_customer_name.sql`

The migrations create vendor portal tables, RLS policies, a private storage bucket, the default-vendor setting, an automatic job assignment trigger, RPCs for vendor jobs, account linking and payment receipt confirmation, plus restricted access to image references already attached to assigned orders.

Auto-assignment is disabled intentionally. The production database uses RNSP as the only active vendor for this workflow; INDAH2 and PARAHITA records are retained but inactive. Existing active vendor jobs have been assigned to RNSP without deleting their checklist/file/payment records.

## First-time setup
1. Create a Supabase Auth user for the vendor in the existing SRSP PROJECT HUB project. Use an email/password controlled by the vendor and share it privately.
2. Merge/deploy this feature branch so the OrderHub navigation and `vendor.html` are served from the same site origin.
3. In SRSP OrderHub, optionally fill **Judul pekerjaan / artikel** when recording an order.
4. For a Jersey/Custom Jersey order, check the customer details, quantity, deadline, notes and reference images, then use **Kirim ke RNSP** and confirm dispatch.
5. Create or identify the vendor's Auth email/password and link that account to RNSP in Supabase `vendor_portal_accounts` / admin linking flow before the vendor signs in.
6. Test file upload/download, checklist updates, notes, invoice submission, payment evidence and vendor receipt confirmation with both admin and vendor accounts.

## Important
- The feature must be merged and the deployed Cloudflare Worker/Pages deployment verified before treating it as live.
- Do not use real production orders until the portal is deployed and tested with both account types.
- Private source files use signed URLs. Do not change the bucket to public.
- Vendor accounts do not have access to all customer orders or the main OrderHub admin dashboard.
- The app is a first functional pass; test on mobile and desktop, especially file previews and payment flows, before relying on it for financial reconciliation.
