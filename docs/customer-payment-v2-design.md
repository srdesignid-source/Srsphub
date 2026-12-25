# SRSP OrderHub — Customer Payment V2

## Status
Isolated prototype and design draft only. This branch is not production and no SQL migration has been applied to Supabase. The prototype uses local in-browser sample data only.

## Scope
- Rebuild customer-order payments only.
- Keep vendor payment workflow untouched.
- Preserve legacy `public.order_payments` records as read-only archive.
- Keep the existing production app and schema unchanged until reconciliation, implementation, and acceptance tests pass.

## UI contract
One compact payment panel in order detail:
1. Total bill.
2. Confirmed payments.
3. Transfers waiting for verification.
4. Remaining balance estimate.
5. Payment history.
6. One primary action: **Catat Pembayaran**.

The form is a short modal. Method determines initial status: cash can be confirmed at recording only for an authorized operator; transfer starts pending. The prototype's buttons only change local demo data and do not connect to Supabase.

## Source of truth and calculations
- Ledger rows are the source of truth for recorded payments.
- Confirmed total = sum(amount) where status is confirmed.
- Pending transfer total = sum(amount) where method is Transfer and status is pending.
- Remaining balance = max(0, bill total - confirmed total - pending transfer total), shown as an estimate while transfers are pending.
- Order `paid_amount` and `payment_status` are derived summaries and must not be editable through the regular order form.
- A payment correction must use a traceable reversal/void event; do not silently edit/delete a posted amount.
- Payment recording and order-summary update must be atomic on the database side.
- Duplicate submissions need an idempotency key.
- Do not infer a bill amount where `orders.total_amount` is zero. Show a warning and require a verified bill amount before treating the order as collectible.

## Security requirements before production
- Reuse the project's approved-admin identity mechanism, but inspect the current helper and role model before writing the verification RPC.
- Enforce permissions in PostgreSQL, not only by hiding buttons.
- Insert policy: approved admin and `created_by = auth.uid()`; cash can only be confirmed when allowed by the role rules.
- Transfer confirmation must be a dedicated RPC with an explicit authorization check and immutable confirmer/timestamp audit.
- No direct client UPDATE/DELETE policy for posted ledger records.
- Do not change any vendor payment table, RPC, or UI.
- Keep legacy payment history intact. Archive it before any cutover and verify row counts and sums.

## Safe migration plan
1. Backup `orders`, `order_payments`, relevant functions/triggers/policies, and current repository revision.
2. Reconcile the legacy ledger with order bill amounts. The current audit found 27/27 orders have `total_amount = 0`; this must be investigated, not guessed.
3. Add the archive table and new ledger in a separate, reviewed migration. The draft SQL is in `docs/drafts/customer-payment-v2-schema-draft.sql`; it is not yet approved to run.
4. Implement transaction RPCs and permission checks only after verifying the existing `orderhub_is_approved()` and authorized-transfer rules.
5. Test with isolated test orders and test accounts, including concurrency, duplicate submissions, cash, pending/confirmed transfer, partial payments, full payment, rejection/reversal, and mobile layout.
6. Cut over behind a feature flag. Verify ledger sums and order summaries before retiring the legacy write path.
7. Keep legacy archive read-only and retain a rollback path.

## Acceptance gates
- No real payment row created by the UI prototype.
- No production SQL changes before review.
- No change to vendor payments.
- Existing history is preserved with matching row count and total.
- All financial totals are derived server-side and verified against ledger rows.
- Transfer confirmation is server-authorized and audited.
- Desktop and mobile smoke tests pass.
