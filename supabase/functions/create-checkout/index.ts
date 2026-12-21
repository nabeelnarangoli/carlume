// Starts a subscription: returns a Stripe Checkout page for the chosen plan.
// Called by the web app with { fleet_id, plan_id } and the manager's sign-in token.
import { admin, cors, json, managesFleet, stripe, userFrom } from "../_shared/common.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const user = await userFrom(req);
    if (!user) return json({ error: "Sign in first." }, 401);
    const { fleet_id, plan_id } = await req.json();
    if (!(await managesFleet(user.id, fleet_id))) return json({ error: "Only the fleet's manager can change its plan." }, 403);

    const db = admin();
    const { data: plan } = await db.from("plans").select("*").eq("id", plan_id).eq("active", true).single();
    if (!plan?.stripe_price_id) return json({ error: "This plan isn't on sale yet." }, 400);
    const { data: fleet } = await db.from("fleets").select("*").eq("id", fleet_id).single();

    let customer = fleet.stripe_customer_id;
    if (!customer) {
      const c = await stripe("customers", { email: user.email ?? "", name: fleet.name, "metadata[fleet_id]": fleet_id });
      customer = c.id;
      await db.from("fleets").update({ stripe_customer_id: customer }).eq("id", fleet_id);
    }
    const site = Deno.env.get("WEB_APP_URL") ?? "";
    const session = await stripe("checkout/sessions", {
      mode: "subscription",
      customer,
      "line_items[0][price]": plan.stripe_price_id,
      "line_items[0][quantity]": "1",
      "subscription_data[metadata][fleet_id]": fleet_id,
      "subscription_data[metadata][plan_id]": plan_id,
      "metadata[fleet_id]": fleet_id,
      "metadata[plan_id]": plan_id,
      allow_promotion_codes: "true",
      success_url: site + "/#billing?done=1",
      cancel_url: site + "/#billing",
    });
    return json({ url: session.url });
  } catch (e) {
    return json({ error: String((e as Error).message ?? e) }, 500);
  }
});
