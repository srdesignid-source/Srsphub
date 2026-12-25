# Payment V2 — Read-only production audit

Date: 2026-12-25  
Repository: `srdesignid-source/Srsphub`, default branch `main`  
Supabase project: `ztqnvuusizzsawpkgmcs` (SRSP PROJECT HUB)

## Results
| Check | Result |
|---|---:|
| Orders | 27 |
| Orders with `total_amount = 0` | 27 |
| Legacy payment rows | 18 |
| Legacy payment sum | Rp30.757.000 |
| Confirmed legacy sum | Rp24.257.000 |
| Pending transfer sum | Rp6.500.000 |
| Orders with at least one payment row | 11 |
| Orders with payment rows and zero bill total | 11 |
| `orders.paid_amount` versus confirmed legacy ledger mismatches | 0 |
| Orphan payment order IDs | 0 |

## Status/method distribution
- `Catatan awal`, confirmed: 4 rows, Rp7.741.000.
- `Transfer`, pending (`Menunggu konfirmasi`): 4 rows, Rp6.500.000.
- `Transfer`, confirmed: 6 rows, Rp9.416.000.
- `Tunai`, confirmed: 4 rows, Rp7.100.000.

## Relevant implementation findings
- The production UI currently writes to `public.order_payments`.
- Existing trigger functions recalculate `orders.paid_amount` and `orders.payment_status` from the old table.
- The legacy payment status constraint only allows `Menunggu konfirmasi` and `Terkonfirmasi`; do not insert the prototype label `Menunggu verifikasi` into this table.
- Legacy payment method `Catatan awal` must be preserved in the archive; the new V2 form should only offer `Tunai` and `Transfer`.
- UI checks `can_confirm_transfers`, but the current database RPC `orderhub_confirm_transfer_payment(uuid)` only permits the owner. V2 must have one explicit server-side authorization rule.
- Vendor payment objects were inspected only to confirm they are separate; no vendor payment changes were made.

## Safety
This was a read-only audit. No production SQL, data, policies, Cloudflare deployment, or `main` files were changed. Zero bill totals are a blocker for a reliable remaining-balance display and must be reconciled against original invoices/order evidence before cutover.

## Bill-total source investigation
- `order_documents` has 27 Invoice rows: 26 are not printed and have no `total_amount` in the saved snapshot; the one printed Invoice snapshot has a total of zero.
- All 27 Sales Order (SO) snapshots have no `total_amount`, as expected for that document type.
- Recent order activity logs do not contain a usable total-amount value.
- Therefore, the current database snapshots do not provide reliable source values to reconstruct the 27 bill totals. Those totals must be checked against original invoices, quotes, customer agreements, or other trusted records before a safe cutover.
