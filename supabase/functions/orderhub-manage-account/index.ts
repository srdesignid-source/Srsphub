import { createClient } from "npm:@supabase/supabase-js@2";

const OWNER_EMAIL = "srdesign.id@gmail.com";
const LOGIN_DOMAIN = "accounts.srsp-orderhub.invalid";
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
  if (!supabaseUrl || !anonKey || !serviceRoleKey) return json(500, { error: "Konfigurasi server belum lengkap." });
  const token = (req.headers.get("Authorization") ?? "").match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return json(401, { error: "Sesi login tidak ditemukan. Silakan login ulang." });
  const authClient = createClient(supabaseUrl, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: authData, error: authError } = await authClient.auth.getUser(token);
  if (authError || !authData.user) return json(401, { error: "Sesi login tidak valid atau kedaluwarsa." });
  if ((authData.user.email ?? "").trim().toLowerCase() !== OWNER_EMAIL) return json(403, { error: "Hanya pemilik SRSP yang dapat mengubah akun pengguna." });
  let body: { user_id?: unknown; display_name?: unknown; password?: unknown; username?: unknown };
  try { body = await req.json(); } catch { return json(400, { error: "Data permintaan tidak valid." }); }
  const userId = typeof body.user_id === "string" ? body.user_id : "";
  const displayName = typeof body.display_name === "string" ? body.display_name.trim() : "";
  const password = typeof body.password === "string" ? body.password : "";
  const username = typeof body.username === "string" ? body.username.trim().toLowerCase() : "";
  if (!userId || userId === authData.user.id) return json(400, { error: "Akun tujuan tidak valid. Akun pemilik tidak dapat diubah di sini." });
  if (!displayName || displayName.length > 80) return json(400, { error: "Nama tampilan wajib diisi (maksimal 80 karakter)." });
  if (username && !/^[a-z0-9._-]{3,32}$/.test(username)) return json(400, { error: "Username harus 3–32 karakter dengan huruf kecil, angka, titik, garis bawah, atau tanda minus." });
  const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    const { data: targetResult, error: targetError } = await admin.auth.admin.getUserById(userId);
    if (targetError || !targetResult.user) return json(404, { error: "Akun pengguna tidak ditemukan." });
    const target = targetResult.user;
    if ((target.email ?? "").trim().toLowerCase() === OWNER_EMAIL) return json(403, { error: "Akun pemilik tidak dapat diubah dari panel ini." });
    const isUsernamePin = (target.email ?? "").toLowerCase().endsWith("@" + LOGIN_DOMAIN)
      && target.user_metadata?.login_method === "username_pin";
    if (username && !isUsernamePin) return json(400, { error: "Username hanya dapat diubah untuk akun yang menggunakan login username + PIN." });
    if (password && (isUsernamePin ? !/^\d{6}$/.test(password) : password.length < 8)) {
      return json(400, { error: isUsernamePin ? "PIN harus tepat 6 angka." : "Password baru minimal 8 karakter." });
    }
    let nextEmail = target.email ?? "";
    if (username) {
      nextEmail = username + "@" + LOGIN_DOMAIN;
      if (nextEmail.toLowerCase() !== (target.email ?? "").toLowerCase()) {
        const { data: users, error: listError } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
        if (listError) return json(500, { error: "Tidak dapat memeriksa username yang tersedia. Tidak ada perubahan disimpan." });
        if ((users.users || []).some((u) => u.id !== userId && (u.email ?? "").toLowerCase() === nextEmail.toLowerCase())) {
          return json(409, { error: "Username tersebut sudah digunakan. Pilih username lain." });
        }
      }
    }
    const userMetadata = { ...(target.user_metadata || {}), display_name: displayName, ...(username ? { username, login_method: "username_pin" } : {}) };
    const updates: Record<string, unknown> = { user_metadata: userMetadata };
    if (password) updates.password = password;
    if (username) { updates.email = nextEmail; updates.email_confirm = true; }
    const { error: authUpdateError } = await admin.auth.admin.updateUserById(userId, updates);
    if (authUpdateError) return json(400, { error: "Perubahan autentikasi gagal: " + authUpdateError.message });
    const { error: profileError } = await admin.from("profiles").update({ display_name: displayName, email: nextEmail, updated_at: new Date().toISOString() }).eq("id", userId);
    if (profileError) return json(500, { error: "Data autentikasi sudah diperbarui, tetapi profil gagal disinkronkan. Jangan hapus akun; muat ulang dan hubungi administrator. Detail: " + profileError.message });
    const { error: accessError } = await admin.from("orderhub_user_app_access").update({ display_name: displayName, email: nextEmail, updated_at: new Date().toISOString() }).eq("user_id", userId);
    if (accessError) console.warn("Profil akses aplikasi tidak dapat disinkronkan:", accessError.message);
    return json(200, { success: true, message: "Akun berhasil diperbarui." });
  } catch (error) {
    console.error("Kesalahan pengelolaan akun:", error instanceof Error ? error.message : error);
    return json(500, { error: "Terjadi kesalahan server saat memperbarui akun." });
  }
});