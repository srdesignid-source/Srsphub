import { createClient } from "npm:@supabase/supabase-js@2";

const APP_URL = "https://ordermasuk.srdesign-id.workers.dev/";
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
  const token = authHeader.match(/^Bearer\\s+(.+)$/i)?.[1];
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
  if (!/^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$/.test(email) || email.length > 254) return json(400, { error: "Format email admin tidak valid." });
  if (email === "srdesign.id@gmail.com") return json(400, { error: "Email pemilik tidak boleh diundang sebagai admin." });

  const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    // Inspect an existing account first so a failed invite can be safely resumed without creating duplicates.
    const { data: userList, error: listError } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
    if (listError) {
      console.error("Gagal memeriksa akun tujuan undangan:", listError.message);
      return json(500, { error: "Tidak bisa memeriksa akun admin yang sudah ada. Tidak ada akun baru yang dibuat." });
    }
    const existingUser = (userList.users || []).find((u) => (u.email || "").trim().toLowerCase() === email);
    let invitedUser: any = null;
    let resent = false;

    if (existingUser) {
      const { data: existingProfile, error: profileLookupError } = await admin
        .from("profiles")
        .select("id, role, access_status")
        .eq("id", existingUser.id)
        .maybeSingle();
      if (profileLookupError) {
        console.error("Gagal memeriksa profil akun tujuan:", profileLookupError.message);
        return json(500, { error: "Profil akun yang sudah ada tidak dapat diperiksa. Tidak ada perubahan akun yang dilakukan." });
      }

      if (existingProfile && (existingProfile.role !== "admin" || existingProfile.access_status === "approved")) {
        return json(409, { error: "Email tersebut sudah terhubung ke akun aktif. Kelola akun yang sudah ada melalui Manajemen Pengguna." });
      }

      if (existingUser.email_confirmed_at) {
        return json(409, { error: "Akun ini sudah terverifikasi. Undangan tidak dikirim ulang agar password akun yang ada tidak terganggu. Periksa Manajemen Pengguna dan aktifkan aksesnya jika sesuai." });
      }

      const metadata = existingUser.user_metadata || {};
      const isPendingAdmin = metadata.invited_role === "admin" || (existingProfile?.role === "admin" && existingProfile?.access_status === "pending");
      if (!isPendingAdmin) {
        return json(409, { error: "Email tersebut sudah memiliki akun yang belum terverifikasi tetapi bukan undangan admin SRSP. Periksa akun tersebut sebelum melanjutkan." });
      }

      // The first invite created this unconfirmed user but its old link pointed to localhost.
      // Resend a confirmation email that explicitly returns to the production OrderHub.
      const { error: resendError } = await admin.auth.resend({
        type: "signup",
        email,
        options: { emailRedirectTo: APP_URL },
      });
      if (resendError) {
        console.error("Gagal mengirim ulang konfirmasi akun admin:", resendError.message);
        return json(400, { error: "Akun admin sudah ada, tetapi tautan baru gagal dikirim: " + resendError.message });
      }
      invitedUser = existingUser;
      resent = true;
    } else {
      const { data: inviteData, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
        redirectTo: APP_URL,
        data: { display_name: displayName, invited_by: authData.user.id, invited_role: "admin" },
      });
      if (inviteError) {
        const message = inviteError.message || "Undangan gagal dikirim.";
        if (/already|registered|exists|duplicate/i.test(message)) {
          return json(409, { error: "Email tersebut baru terdeteksi sudah terdaftar. Periksa Manajemen Pengguna sebelum mencoba lagi." });
        }
        console.error("Gagal mengirim undangan admin:", message);
        return json(400, { error: message });
      }
      invitedUser = inviteData.user;
    }

    if (!invitedUser?.id) {
      return json(500, { error: "Email diproses tetapi ID akun tidak diterima. Periksa daftar pengguna sebelum mencoba lagi." });
    }

    const { error: profileError } = await admin.from("profiles").upsert({
      id: invitedUser.id,
      email,
      display_name: displayName,
      role: "admin",
      access_status: "pending",
      updated_at: new Date().toISOString(),
    }, { onConflict: "id" });

    if (profileError) {
      console.error("Email undangan terkirim tetapi profil admin gagal disiapkan:", profileError.message);
      return json(500, { error: "Email sudah dikirim, tetapi profil admin belum selesai disiapkan: " + profileError.message + ". Jangan hapus akun; periksa Manajemen Pengguna." });
    }

    return json(200, {
      success: true,
      message: resent
        ? "Tautan konfirmasi baru dikirim ke " + email + ". Buka email terbaru dan lanjutkan aktivasi di SRSP OrderHub. Status akses tetap pending."
        : "Undangan berhasil dikirim ke " + email + ". Admin baru tetap berstatus pending sampai disetujui.",
      user_id: invitedUser.id,
      email,
      access_status: "pending",
      resent_existing_invitation: resent,
    });
  } catch (error) {
    console.error("Kesalahan internal undangan admin:", error instanceof Error ? error.message : error);
    return json(500, { error: "Terjadi kesalahan server saat mengirim undangan admin." });
  }
});