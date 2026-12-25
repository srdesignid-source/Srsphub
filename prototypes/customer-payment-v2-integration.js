/* SRSP OrderHub Customer Payment V2 integration adapter.
 * Not imported by production index.html. Integrates only after the reviewed
 * V2 migration/RPCs are installed and the cutover is approved.
 */
(function () {
  'use strict';
  const TABLE_ARCHIVE = 'order_payments_legacy_archive';
  const TABLE_LEDGER = 'customer_payment_ledger_v2';
  const RPC_RECORD = 'orderhub_v2_record_customer_payment';
  const RPC_CONFIRM = 'orderhub_v2_confirm_transfer_payment';
  const money = value => new Intl.NumberFormat('id-ID', {
    style: 'currency', currency: 'IDR', maximumFractionDigits: 0
  }).format(Number(value || 0));
  const esc = value => String(value ?? '').replace(/[&<>"']/g, ch => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
  }[ch]));
  const isConfirmed = p => p.status === 'Terkonfirmasi';
  const isPendingTransfer = p => p.method === 'Transfer' && p.status === 'Menunggu konfirmasi';

  async function loadRows(supabase, orderId) {
    const [archive, current] = await Promise.all([
      supabase.from(TABLE_ARCHIVE).select('*').eq('order_id', orderId).order('created_at', { ascending: false }),
      supabase.from(TABLE_LEDGER).select('*').eq('order_id', orderId).order('created_at', { ascending: false })
    ]);
    if (archive.error) throw new Error('Riwayat arsip gagal dimuat: ' + archive.error.message);
    if (current.error) throw new Error('Riwayat pembayaran baru gagal dimuat: ' + current.error.message);
    return [
      ...(archive.data || []).map(row => ({ ...row, is_legacy: true })),
      ...(current.data || []).map(row => ({ ...row, is_legacy: false }))
    ].sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime());
  }

  function totals(order, rows) {
    const confirmed = rows.filter(isConfirmed).reduce((sum, row) => sum + Number(row.amount || 0), 0);
    const pending = rows.filter(isPendingTransfer).reduce((sum, row) => sum + Number(row.amount || 0), 0);
    const bill = Number(order.total_amount || 0);
    return {
      bill,
      confirmed,
      pending,
      balance: bill > 0 ? Math.max(0, bill - confirmed - pending) : null,
      billMissing: bill <= 0
    };
  }

  function render(root, order, rows, profile) {
    const t = totals(order, rows);
    const canConfirm = profile && (
      profile.role === 'owner' ||
      profile.can_confirm_transfers === true ||
      String(profile.email || '').toLowerCase() === 'srdesign.id@gmail.com'
    );
    root.innerHTML = `
      <section class="srsp-payv2" aria-label="Panel pembayaran order">
        <header class="srsp-payv2-head">
          <div><h3>Pembayaran</h3><p>Ringkasan dan riwayat dalam satu panel</p></div>
          <button type="button" class="primary" data-payv2-action="record">＋ Catat Pembayaran</button>
        </header>
        ${t.billMissing ? '<div class="srsp-payv2-warning" role="alert"><strong>Tagihan belum ditetapkan.</strong> Total order masih Rp0. Periksa invoice atau data order sebelum menilai sisa tagihan.</div>' : ''}
        <div class="srsp-payv2-metrics">
          <div><span>Total tagihan</span><strong>${t.billMissing ? 'Belum ditetapkan' : money(t.bill)}</strong></div>
          <div><span>Pembayaran terkonfirmasi</span><strong class="confirmed">${money(t.confirmed)}</strong></div>
          <div><span>Transfer menunggu verifikasi</span><strong class="pending">${money(t.pending)}</strong></div>
          <div><span>Sisa tagihan estimasi</span><strong>${t.balance === null ? 'Belum dapat dihitung' : money(t.balance)}</strong></div>
        </div>
        <div class="srsp-payv2-history">
          <h4>Riwayat pembayaran <span>${rows.length} catatan</span></h4>
          ${rows.length ? rows.map(row => {
            const pending = isPendingTransfer(row);
            const confirmed = isConfirmed(row);
            return `<article class="srsp-payv2-row">
              <div class="srsp-payv2-row-main">
                <strong>${money(row.amount)} · ${esc(row.method)}</strong>
                <span>${new Date(row.created_at).toLocaleString('id-ID')}${row.is_legacy ? ' · Arsip lama' : ''}</span>
                ${row.note ? '<small>' + esc(row.note) + '</small>' : ''}
                ${pending && canConfirm && !row.is_legacy ? '<button type="button" class="secondary" data-payv2-confirm="' + esc(row.id) + '">Konfirmasi transfer diterima</button>' : ''}
              </div>
              <span class="srsp-payv2-status ${confirmed ? 'ok' : pending ? 'wait' : ''}">${esc(row.status)}</span>
            </article>`;
          }).join('') : '<p class="srsp-payv2-empty">Belum ada riwayat pembayaran.</p>'}
        </div>
        <p class="srsp-payv2-foot">Pembayaran arsip hanya untuk dibaca. Koreksi pembayaran baru harus melalui proses pembalikan yang tercatat.</p>
      </section>
      <div class="srsp-payv2-modal-backdrop" data-payv2-modal hidden>
        <form class="srsp-payv2-modal" data-payv2-form>
          <h3>Catat pembayaran</h3><p>Masukkan uang yang benar-benar diterima atau transfer yang perlu diverifikasi.</p>
          <label>Nominal (Rp)<input name="amount" inputmode="numeric" autocomplete="off" placeholder="Contoh: 500000" required></label>
          <label>Metode<select name="method"><option value="Tunai">Tunai</option><option value="Transfer">Transfer</option></select></label>
          <label>Catatan / referensi (opsional)<input name="note" maxlength="300" placeholder="Nama pengirim atau nomor referensi"></label>
          <div class="srsp-payv2-modal-actions"><button type="button" class="secondary" data-payv2-action="cancel">Batal</button><button type="submit" class="primary">Simpan pembayaran</button></div>
          <div class="srsp-payv2-error" role="alert" hidden></div>
        </form>
      </div>
      <div class="srsp-payv2-modal-backdrop" data-payv2-confirm-modal hidden>
        <section class="srsp-payv2-modal" role="dialog" aria-modal="true" aria-labelledby="payv2ConfirmTitle">
          <h3 id="payv2ConfirmTitle">Konfirmasi transfer</h3>
          <p>Pastikan dana benar-benar sudah masuk ke rekening SRSP. Konfirmasi akan dicatat dalam riwayat.</p>
          <div class="srsp-payv2-modal-actions"><button type="button" class="secondary" data-payv2-action="cancel-confirm">Batal</button><button type="button" class="primary" data-payv2-action="confirm-now">Ya, dana sudah masuk</button></div>
          <div class="srsp-payv2-error" data-payv2-confirm-error role="alert" hidden></div>
        </section>
      </div>`;
  }

  async function mount(options) {
    const root = options && options.root;
    const order = options && options.order;
    const supabase = options && options.supabase;
    const profile = options && options.profile;
    if (!root || !order || !supabase) throw new Error('Payment V2 membutuhkan root, order, dan client Supabase.');
    let rows = [];
    let pendingIdempotencyKey = null;
    const refresh = async () => {
      root.setAttribute('aria-busy', 'true');
      try {
        rows = await loadRows(supabase, order.id);
        render(root, order, rows, profile);
      } catch (error) {
        root.innerHTML = '<div class="srsp-payv2-error" role="alert">' + esc(error.message || error) + '</div>';
        throw error;
      } finally {
        root.removeAttribute('aria-busy');
      }
    };
    await refresh();
    root.addEventListener('click', async event => {
      const record = event.target.closest('[data-payv2-action="record"]');
      const cancel = event.target.closest('[data-payv2-action="cancel"]');
      const confirm = event.target.closest('[data-payv2-confirm]');
      const confirmNow = event.target.closest('[data-payv2-action="confirm-now"]');
      const cancelConfirm = event.target.closest('[data-payv2-action="cancel-confirm"]');
      const backdrop = event.target.closest('[data-payv2-modal]');
      const confirmBackdrop = event.target.closest('[data-payv2-confirm-modal]');
      if (record) {
        const modal = root.querySelector('[data-payv2-modal]');
        if (!pendingIdempotencyKey) pendingIdempotencyKey = crypto.randomUUID();
        modal.hidden = false;
        modal.querySelector('[name="amount"]').focus();
      } else if (cancel || (backdrop && event.target === backdrop)) {
        const modal = root.querySelector('[data-payv2-modal]');
        if (modal) modal.hidden = true;
      } else if (confirm) {
        const modal = root.querySelector('[data-payv2-confirm-modal]');
        modal.dataset.paymentId = confirm.dataset.payv2Confirm;
        modal.hidden = false;
      } else if (cancelConfirm || (confirmBackdrop && event.target === confirmBackdrop)) {
        const modal = root.querySelector('[data-payv2-confirm-modal]');
        if (modal) modal.hidden = true;
      } else if (confirmNow) {
        const modal = root.querySelector('[data-payv2-confirm-modal]');
        const errorBox = modal.querySelector('[data-payv2-confirm-error]');
        confirmNow.disabled = true; errorBox.hidden = true;
        try {
          const { error } = await supabase.rpc(RPC_CONFIRM, { p_payment_id: modal.dataset.paymentId });
          if (error) throw error;
          modal.hidden = true;
          await refresh();
        } catch (error) {
          errorBox.hidden = false;
          errorBox.textContent = 'Konfirmasi gagal: ' + (error.message || error);
        } finally {
          confirmNow.disabled = false;
        }
      }
    });
    root.addEventListener('submit', async event => {
      const form = event.target.closest('[data-payv2-form]');
      if (!form) return;
      event.preventDefault();
      const button = form.querySelector('[type="submit"]');
      const errorBox = form.querySelector('.srsp-payv2-error');
      const amount = Number(String(new FormData(form).get('amount') || '').replace(/[^0-9]/g, ''));
      const method = String(new FormData(form).get('method') || '');
      const note = String(new FormData(form).get('note') || '').trim();
      if (!Number.isSafeInteger(amount) || amount <= 0) {
        errorBox.hidden = false; errorBox.textContent = 'Masukkan nominal yang valid.'; return;
      }
      button.disabled = true; button.textContent = 'Menyimpan…'; errorBox.hidden = true;
      try {
        const { error } = await supabase.rpc(RPC_RECORD, {
          p_order_id: order.id,
          p_amount: amount,
          p_method: method,
          p_note: note || null,
          p_idempotency_key: pendingIdempotencyKey || (pendingIdempotencyKey = crypto.randomUUID())
        });
        if (error) throw error;
        pendingIdempotencyKey = null;
        await refresh();
        const modal = root.querySelector('[data-payv2-modal]');
        if (modal) modal.hidden = true;
      } catch (error) {
        errorBox.hidden = false;
        errorBox.textContent = 'Gagal menyimpan pembayaran: ' + (error.message || error);
      } finally {
        button.disabled = false; button.textContent = 'Simpan pembayaran';
      }
    });
    return { refresh };
  }
  window.SRSPCustomerPaymentV2 = { mount };
})();
