// Shared helpers for Carlume's server functions (Supabase Edge Functions, Deno).
// Secrets are set with: supabase secrets set STRIPE_SECRET_KEY=... STRIPE_WEBHOOK_SECRET=... WEB_APP_URL=...
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

export function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

/** A database client that acts as the server (bypasses row rules). Use only after checking who is asking. */
export function admin() {
  return createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
}

/** The signed-in user behind a request, or null. */
export async function userFrom(req: Request) {
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  if (!token) return null;
  const { data } = await admin().auth.getUser(token);
  return data.user ?? null;
}

/** Calls Stripe's API with a form body. */
export async function stripe(path: string, params: Record<string, string> = {}, method = "POST") {
  const key = Deno.env.get("STRIPE_SECRET_KEY");
  if (!key) throw new Error("Payments aren't switched on yet (STRIPE_SECRET_KEY is not set).");
  const body = method === "GET" ? undefined : new URLSearchParams(params).toString();
  const url = "https://api.stripe.com/v1/" + path + (method === "GET" && Object.keys(params).length
    ? "?" + new URLSearchParams(params).toString() : "");
  const r = await fetch(url, {
    method,
    headers: { Authorization: "Bearer " + key, "Content-Type": "application/x-www-form-urlencoded" },
    body,
  });
  const data = await r.json();
  if (!r.ok) throw new Error(data?.error?.message ?? "Stripe error");
  return data;
}

/** Checks that the person manages the fleet. */
export async function managesFleet(userId: string, fleetId: string) {
  const { data } = await admin().from("fleet_members").select("role")
    .eq("fleet_id", fleetId).eq("user_id", userId).eq("role", "manager").maybeSingle();
  return !!data;
}
