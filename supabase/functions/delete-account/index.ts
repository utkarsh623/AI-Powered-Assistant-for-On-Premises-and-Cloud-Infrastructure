// Only the caller's account can be removed. Never accept a target ID for admin operations.
import { createClient } from "npm:@supabase/supabase-js@2.120.0";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type, x-supabase-api-version",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};
const reply = (status: number, code: string) =>
  Response.json({ code }, { status, headers });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return reply(405, "post_required");
  const token = req.headers.get("authorization")?.match(/^Bearer (\S+)$/i)?.[1];
  if (!token) return reply(401, "sign_in_required");
  try {
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const { data: { user }, error } = await admin.auth.getUser(token);
    if (error || !user) return reply(401, "sign_in_required");

    // Read only claims from the token verified above. Refreshing an old session
    // changes iat, so require the timestamp of a password sign-in instead.
    const payload = token.split(".")[1].replaceAll("-", "+").replaceAll("_", "/");
    const claims = JSON.parse(atob(payload));
    const now = Date.now() / 1000;
    if (claims.sub !== user.id || !Array.isArray(claims.amr) ||
        !claims.amr.some((entry: { method: string; timestamp: number }) =>
          entry.method === "password" && Number.isFinite(entry.timestamp) &&
          entry.timestamp > now - 120 && entry.timestamp <= now + 5)) {
      return reply(403, "password_sign_in_required");
    }
    const body = await req.json().catch(() => null);
    if (body?.confirm !== "delete:" + user.id || Object.keys(body).length !== 1) {
      return reply(400, "confirmation_required");
    }
    const { data: profile, error: lookupError } = await admin.from("profiles")
      .select("role").eq("id", user.id).single();
    if (lookupError || profile?.role !== "user") return reply(403, "role_restricted");
    const result = await admin.auth.admin.deleteUser(user.id);
    if (result.error) return reply(503, "deletion_failed");
    return reply(200, "deleted");
  } catch {
    return reply(503, "service_unavailable");
  }
});
