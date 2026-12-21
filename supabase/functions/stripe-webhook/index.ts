// Stripe tells us when a subscription starts, renews, fails or ends; this updates the fleet's plan.
// Deploy with: supabase functions deploy stripe-webhook --no-verify-jwt
import { admin, stripe } from "../_shared/common.ts";

async function verify(req: Request, payload: string) {
  const secret = Deno.env.get("STRIPE_WEBHOOK_SECRET") ?? "";
  const header = req.headers.get("stripe-signature") ?? "";
  const parts = Object.fromEntries(header.split(",").map((p) => p.split("=") as [string, string]));
  const t = parts["t"], sig = parts["v1"];
  if (!secret || !t || !sig) return false;
  if (Math.abs(Date.now() / 1000 - Number(t)) > 300) return false;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${t}.${payload}`));
  const hex = [...new Uint8Array(mac)].map((b) => b.toString(16).padStart(2, "0")).join("");
  return hex === sig;
}

async function applySubscription(sub: any) {
  const db = admin();
  const fleetId = sub.metadata?.fleet_id;
  if (!fleetId) return;
  const planId = sub.metadata?.plan_id ?? "free";
  const live = ["active", "trialing", "past_due"].includes(sub.status);
  const { data: plan } = await db.from("plans").select("vehicle_limit").eq("id", live ? planId : "free").single();
  await db.from("fleets").update({
    plan: live ? planId : "free",
    vehicle_limit: plan?.vehicle_limit ?? 2,
    subscription_status: sub.status,
    stripe_subscription_id: sub.id,
    current_period_end: sub.current_period_end ? new Date(sub.current_period_end * 1000).toISOString() : null,
  }).eq("id", fleetId);
}

Deno.serve(async (req) => {
  const payload = await req.text();
  if (!(await verify(req, payload))) return new Response("bad signature", { status: 400 });
  const event = JSON.parse(payload);
  try {
    switch (event.type) {
      case "checkout.session.completed": {
        const s = event.data.object;
        if (s.subscription) await applySubscription(await stripe("subscriptions/" + s.subscription, {}, "GET"));
        break;
      }
      case "customer.subscription.created":
      case "customer.subscription.updated":
      case "customer.subscription.deleted":
        await applySubscription(event.data.object);
        break;
    }
    return new Response("ok");
  } catch (e) {
    return new Response(String(e), { status: 500 });
  }
});
