# SRSP OrderHub — Customer Payment V2

## Current state and audited facts (2026-12-25)
- Production repository: `srdesignid-source/Srsphub`, default branch `main`.
- Production endpoint to preserve: `https://ordermasuk.srdesign-id.workers.dev/`.
- Supabase project audited read-only: `ztqnvuusizzsawpkgmcs` (SRSP PROJECT HUB).
- Existing customer-payment source: `public.order_payments`; vendor payments are separate (`vendor_portal_payments`) and out of scope.
- 18 legacy payment rows total Rp30,757,000: confirmed Rp24,257,000 and transfer pending Rp6,500,000.
- 11 orders have payment history; all 27 orders currently have `total_amount = 0`. Those 11 orders with payments also have zero bill totals.
- `orders.paid_amount` matches the sum of confirmed rows in the old ledger (Rp24,257,000); no orphan payment order IDs were found. Invoice snapshot inspection did not recover the missing bill totals: 26 invoice snapshots are unprinted/no total and the one printed snapshot has total zero.
- Legacy method `Catatan awal` exists in 4 confirmed rows (Rp7,741,000), in addition to Tunai and Transfer.
- Existing transfer-confirmation UI permits owner or a profile with `can_confirm_transfers = true`, while `orderhub_confirm_transfer_payment(uuid)` currently enforces owner only. V2 must resolve this in one server-side authorization rule.
- Existing payment statuses are `Menunggu konfirmasi` and `Terkonfirmasi`; do not use the prototype's display phrase as a DB status.

## Status
Prototype and draft design only. Production `main`, Cloudflare, and Supabase have not been changed by this work. Draft SQL has not been applied.

## Scope
- Rebuild customer-order payments only.
- Keep vendor payment workflow, tables, functions, and UI untouched.
- Preserve legacy payment rows as a read-only archive at cutover.
- Keep current production app/schema unchanged until reconciliation, implementation, and acceptance tests pass.

## UI contract
One compact payment panel in order detail:
1. Total bill.
2. Confirmed payments.
3. Transfers waiting for verification.
4. Remaining balance estimate.
5. Payment history.
6. One primary action: **Catat Pembayaran**.

Use a short modal form. Cash is recorded as confirmed only for an approved operator; transfer starts pending. The prototype's buttons change local demo data only and never call Supabase.

## Calculation and data integrity
- V2 ledger is the source of truth for post-cutover entries; the legacy archive is read-only history.
- Confirmed amount = sum of confirmed legacy archive rows plus confirmed V2 rows.
- Pending transfer amount = sum of pending transfer legacy archive rows plus pending V2 rows.
- Remaining balance = max(0, verified bill total - confirmed - pending), labelled an estimate while transfers are pending.
- If `orders.total_amount = 0`, the panel must display **Tagihan belum ditetapkan** and must not present the remaining amount as a meaningful zero. Do not guess the bill amount.
- `orders.paid_amount` and `orders.payment_status` must not be editable through the regular order form. Decide whether to synchronize them only after reconciliation and compatibility testing.
- Posted amounts must not be silently edited/deleted. Corrections need a traceable reversal/void workflow.
- Recording and idempotency enforcement must be database-side. Double taps/retries must not create duplicate payments.
- Audit creator, confirmer, timestamps, and resolution reason.

## Authorization
- All approved admins may record payment entries if allowed by the agreed role model.
- Transfer confirmation must be a dedicated database RPC that verifies approved identity and explicit permission (owner or approved profile with `can_confirm_transfers = true`, if that is the final policy).
- The server must enforce all permissions; client-side visibility is not security.
- No direct UPDATE/DELETE policy for posted V2 ledger entries.
- The existing app's UI/RPC mismatch must be covered by tests.

## Safe migration / cutover
1. Back up `orders`, `order_payments`, related triggers/functions/policies, and repository commit.
2. Reconcile the 27 zero bill totals against original order records/invoices. No bulk fill with guesses.
3. Prepare a versioned, additive migration: create a separate immutable legacy archive and V2 ledger. The draft SQL is review-only.
4. In the final cutover transaction, snapshot legacy rows into the archive and make the legacy write path read-only together; avoid a gap where a payment can be missed between snapshot and freeze.
5. Add record/confirm/reversal RPCs and authorization checks, then test on isolated test orders and accounts.
6. Test duplicate requests, concurrency, cash, pending/confirmed transfer, partial/full payment, denied confirmation, reversal, and zero-total bill handling.
7. Cut over behind a feature flag only after the 18 legacy rows reconcile exactly (count 18, sum Rp30,757,000; confirmed Rp24,257,000; pending Rp6,500,000).
8. Verify no changes to vendor payment objects; run desktop and mobile smoke tests.
9. Keep a rollback path and read-only legacy archive.

## Acceptance gates
- No real payment row created by the UI prototype.
- No production SQL before review and bill reconciliation.
- Vendor payment flow untouched.
- Legacy archive has exact matching row count and amounts.
- Server-side transfer authorization and immutable audit work.
- No financial amount inferred from a zero bill total.
- All tests pass before production deployment.
