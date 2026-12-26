import { createClient } from "npm:@supabase/supabase-js@2";

const LOGIN_DOMAIN = "accounts.srsp-orderhub.invalid";
const OWNER_EMAIL = "srdesign.id@gmail.com";
const corsHeaders = {
  "Access-Control-Allow-Origin": "https://ordermasuk.srdesign-id.workers.dev",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
  "Vary": "Origin",
};
function json(status: number, payload: Record<string, unknown>) {
  return new Response(JSON.stringify(payload), { status, headers: corsHeaders });
}
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "Metode tidak diizinkan." });

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error("Konfigurasi Supabase untuk pembuatan akun belum lengkap.");
    return json(500, { error: "Konfigurasi server belum lengkap." });
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return json(401, { error: "Sesi login tidak ditemukan. Silakan login ulang." });

  const authClient = createClient(supabaseUrl, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: authData, error: authError } = await authClient.auth.getUser(token);
  if (authError || !authData.user) return json(401, { error: "Sesi login tidak valid atau sudah kedaluwarsa." });
  if ((authData.user.email ?? "").trim().toLowerCase() !== OWNER_EMAIL) {
    return json(403, { error: "Hanya pemilik SRSP yang dapat membuat akun pengguna." });
  }

  let body: { username?: unknown; display_name?: unknown; pin?: unknown };
  try { body = await req.json(); } catch { return json(400, { error: "Data permintaan tidak valid." }); }
  const username = typeof body.username === "string" ? body.username.trim().toLowerCase() : "";
  const displayName = typeof body.display_name === "string" ? body.display_name.trim() : "";
  const pin = typeof body.pin === "string" ? body.pin : "";
  if (!/^[a-z0-9._-]{3,32}$/.test(username)) {
    return json(400, { error: "Username harus 3–32 karakter: huruf kecil, angka, titik, garis bawah, atau tanda minus." });
  }
  if (!displayName || displayName.length > 80) return json(400, { error: "Nama pengguna wajib diisi (maksimal 80 karakter)." });
  if (!/^\d{6}$/.test(pin)) return json(400, { error: "PIN harus tepat 6 angka." });

  const email = username + "@" + LOGIN_DOMAIN;
  const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    const { data: userList, error: listError } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
    if (listError) {
      console.error("Gagal memeriksa username:", listError.message);
      return json(500, { error: "Tidak bisa memeriksa username yang sudah ada. Tidak ada akun baru dibuat." });
    }
    const existing = (userList.users || []).find((u) => (u.email || "").trim().toLowerCase() === email);
    if (existing) return json(409, { error: "Username tersebut sudah digunakan. Pilih username lain." });

    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email,
      password: pin,
      email_confirm: true,
      user_metadata: { display_name: displayName, invited_role: "admin", login_method: "username_pin", username },
    });
    if (createError || !created.user) {
      console.error("Gagal membuat akun username:", createError?.message || "Tidak ada user yang dikembalikan.");
      return json(400, { error: createError?.message || "Akun tidak berhasil dibuat." });
    }

    const { error: profileError } = await admin.from("profiles").upsert({
      id: created.user.id,
      email,
      display_name: displayName,
      role: "admin",
      access_status: "approved",
      can_confirm_transfers: false,
      updated_at: new Date().toISOString(),
    }, { onConflict: "id" });

    if (profileError) {
      // Roll back only the Auth account created in this request; never touch an existing account.
      const { error: rollbackError } = await admin.auth.admin.deleteUser(created.user.id);
      if (rollbackError) console.error("Rollback akun baru gagal:", rollbackError.message);
      console.error("Gagal membuat profil akun baru:", profileError.message);
      return json(500, { error: "Akun belum selesai dibuat karena profil gagal disimpan. Periksa daftar pengguna sebelum mencoba lagi." });
    }

    return json(200, {
      success: true,
      username,
      display_name: displayName,
      access_status: "approved",
      message: "Akun " + username + " berhasil dibuat dan langsung aktif. Berikan username dan PIN secara pribadi kepada pengguna.",
    });
  } catch (error) {
    console.error("Kesalahan internal pembuatan akun:", error instanceof Error ? error.message : error);
    return json(500, { error: "Terjadi kesalahan server saat membuat akun." });
  }
});