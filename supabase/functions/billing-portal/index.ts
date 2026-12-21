// Opens Stripe's billing page where a manager changes card, plan or cancels.
import { admin, cors, json, managesFleet, stripe, userFrom } from "../_shared/common.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const user = await userFrom(req);
    if (!user) return json({ error: "Sign in first." }, 401);
    const { fleet_id } = await req.json();
    if (!(await managesFleet(user.id, fleet_id))) return json({ error: "Only the fleet's manager can do this." }, 403);
    const { data: fleet } = await admin().from("fleets").select("stripe_customer_id").eq("id", fleet_id).single();
    if (!fleet?.stripe_customer_id) return json({ error: "This fleet has no subscription yet." }, 400);
    const portal = await stripe("billing_portal/sessions", {
      customer: fleet.stripe_customer_id,
      return_url: (Deno.env.get("WEB_APP_URL") ?? "") + "/#billing",
    });
    return json({ url: portal.url });
  } catch (e) {
    return json({ error: String((e as Error).message ?? e) }, 500);
  }
});
