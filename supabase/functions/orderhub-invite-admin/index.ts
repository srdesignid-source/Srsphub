import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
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
    console.error("Konfigurasi Supabase Edge Function belum lengkap.");
    return json(500, { error: "Konfigurasi server belum lengkap. Periksa secrets Supabase." });
  }
  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return json(401, { error: "Sesi login tidak ditemukan. Silakan login ulang." });
  const authClient = createClient(supabaseUrl, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: authData, error: authError } = await authClient.auth.getUser(token);
  if (authError || !authData.user) return json(401, { error: "Sesi login tidak valid atau sudah kedaluwarsa." });
  if ((authData.user.email ?? "").trim().toLowerCase() !== "srdesign.id@gmail.com") {
    return json(403, { error: "Hanya pemilik SRSP yang dapat menambahkan admin." });
  }
  let body: { email?: unknown; display_name?: unknown };
  try { body = await req.json(); } catch { return json(400, { error: "Data permintaan tidak valid." }); }
  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  const displayName = typeof body.display_name === "string" ? body.display_name.trim() : "";
  if (!displayName || displayName.length > 80) return json(400, { error: "Nama admin wajib diisi (maksimal 80 karakter)." });
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) return json(400, { error: "Format email admin tidak valid." });
  if (email === "srdesign.id@gmail.com") return json(400, { error: "Email pemilik tidak boleh diundang sebagai admin." });
  const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    const { data: inviteData, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
      data: { display_name: displayName, invited_by: authData.user.id, invited_role: "admin" },
    });
    if (inviteError) {
      const message = inviteError.message || "Undangan gagal dikirim.";
      if (/already|registered|exists|duplicate/i.test(message)) return json(409, { error: "Email tersebut sudah terdaftar di Supabase. Gunakan email lain atau kelola akses akun yang sudah ada." });
      console.error("Gagal mengirim undangan admin:", message);
      return json(400, { error: message });
    }
    const invitedUser = inviteData.user;
    if (!invitedUser?.id) return json(500, { error: "Undangan diproses tetapi ID akun tidak diterima. Periksa daftar pengguna sebelum mencoba lagi." });
    const { error: profileError } = await admin.from("profiles").upsert({
      id: invitedUser.id, email, display_name: displayName, role: "admin", access_status: "pending",
    }, { onConflict: "id" });
    if (profileError) {
      console.error("Undangan terkirim tetapi profil admin gagal disiapkan:", profileError.message);
      return json(500, { error: "Email undangan sudah dikirim, tetapi profil admin belum selesai disiapkan. Jangan kirim ulang; periksa profil akun di Manajemen Pengguna." });
    }
    return json(200, { success: true, message: "Undangan berhasil dikirim. Status admin menunggu persetujuan.", user_id: invitedUser.id, email, access_status: "pending" });
  } catch (error) {
    console.error("Kesalahan internal undangan admin:", error instanceof Error ? error.message : error);
    return json(500, { error: "Terjadi kesalahan server saat mengirim undangan admin." });
  }
});