# Customer Payment V2 — Acceptance Test Plan

These tests are required before enabling the adapter or applying the cutover draft. They have not been run against a staging database yet.

## Data reconciliation gates
- [ ] Back up orders, legacy payment rows, policies, triggers, functions, and current production revision.
- [ ] Re-audit the live ledger immediately before cutover; do not rely on the 2026-12-25 baseline if new payments have been recorded.
- [ ] Confirm every legacy row is copied to the archive with identical ID, order ID, amount, method, status, note, creator, confirmer, and timestamps.
- [ ] Confirm legacy archive row count, total, confirmed total, and pending-transfer total match the source exactly.
- [ ] Confirm no orphan order IDs and no missing history.
- [ ] Reconcile all 27 order bill totals (currently zero) from trusted invoices/order evidence. Never infer a bill from payment amounts.

## Record payment RPC
- [ ] Approved admin can record cash; status becomes confirmed with creator/confirmer and timestamps.
- [ ] Approved admin can record transfer; status remains Menunggu konfirmasi.
- [ ] Unapproved user and anonymous request are rejected.
- [ ] Zero, negative, malformed, or unsupported method is rejected.
- [ ] Repeated request with same idempotency key and identical payload returns the original payment ID without duplicate rows.
- [ ] Reusing an idempotency key with a different payload is rejected.
- [ ] Two concurrent retries cannot create duplicate payments.

## Transfer confirmation RPC
- [ ] Owner can confirm a pending transfer.
- [ ] Approved profile with can_confirm_transfers = true can confirm, if this remains the approved policy.
- [ ] Approved admin without that permission is rejected by the database even if the UI is manipulated.
- [ ] Anonymous and unapproved users are rejected.
- [ ] Non-transfer, already confirmed, rejected, or missing payment IDs are rejected.
- [ ] Confirmation records the authenticated confirmer and server timestamp exactly once.
- [ ] UI and database authorization rules agree.

## UI and totals
- [ ] One compact panel only: total bill, confirmed, pending transfer, estimated balance, history, one primary Catat Pembayaran action.
- [ ] When total bill is zero, show Tagihan belum ditetapkan; do not display a misleading zero balance.
- [ ] Confirmed and pending amounts include archived legacy rows plus new V2 rows exactly once.
- [ ] Legacy Catatan awal rows remain visible in archive history and are never offered as a new entry method.
- [ ] Cash and transfer flows work on desktop and mobile.
- [ ] Form shows processing state; errors are visible inside the modal without browser-native alert/confirm popups.
- [ ] Transfer confirmation requires an in-app confirmation dialog.
- [ ] Duplicate clicks/retries do not create duplicate ledger rows.
- [ ] No direct UPDATE/DELETE path can silently change posted V2 entries.
- [ ] Payment corrections use a traceable reversal flow (must be implemented and tested before production).
- [ ] Vendor payments, vendor tables, vendor RPCs, and vendor UI remain unchanged.

## Deployment gates
- [ ] Integrate behind a feature flag in a separate reviewable commit.
- [ ] Apply migration only after all data/security gates pass.
- [ ] Verify new payment totals and legacy archive on Supabase.
- [ ] Deploy to the existing Cloudflare Worker only after confirming the repository/build settings target the correct production service.
- [ ] Smoke-test login, order detail, order edit, customer directory, archive, print, uploads, and vendor production.
- [ ] Confirm rollback path and that legacy archive remains read-only.
