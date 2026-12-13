// Supabase Edge Function: admin-create-user (DINONAKTIFKAN)
// Endpoint aktif dan terautentikasi untuk pembuatan akun berada di Vercel Serverless Function: /api/admin-create-user
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

serve((_req) => {
  return new Response(
    JSON.stringify({
      success: false,
      error:
        "Edge Function admin-create-user telah dinonaktifkan demi keamanan. Gunakan endpoint resmi /api/admin-create-user.",
    }),
    {
      status: 410,
      headers: {
        "Content-Type": "application/json",
        "Cache-Control": "no-store",
      },
    }
  );
});
