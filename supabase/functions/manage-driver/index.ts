// Managers create and look after driver accounts, so a driver only has to sign in with the
// driver ID (or email) and password the manager gives them.
//   create          {fleet_id, full_name, login, password, vehicle_id?}
//   assign          {fleet_id, user_id, vehicle_id | null}
//   reset_password  {fleet_id, user_id, password}   only for accounts this fleet created
//   remove          {fleet_id, user_id}
import { admin, cors, json, managesFleet, userFrom } from "../_shared/common.ts";

// Driver IDs without an @ become an address on a reserved domain that can never receive mail.
const DRIVER_DOMAIN = "drivers.carlume.invalid";
const toEmail = (login: string) => (login.includes("@") ? login : `${login}@${DRIVER_DOMAIN}`);

class Problem extends Error {}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const me = await userFrom(req);
    if (!me) return json({ error: "Sign in first." }, 401);
    const body = await req.json();
    const fleetId = String(body.fleet_id ?? "");
    if (!fleetId || !(await managesFleet(me.id, fleetId))) {
      return json({ error: "Only this fleet's managers can do that." }, 403);
    }
    const db = admin();

    if (body.action === "create") {
      const name = String(body.full_name ?? "").trim();
      const login = String(body.login ?? "").trim().toLowerCase();
      const password = String(body.password ?? "");
      if (!name) throw new Problem("Type the driver's name.");
      if (!/^[a-z0-9][a-z0-9._+-]{2,40}(@[a-z0-9.-]+\.[a-z]{2,})?$/.test(login)) {
        throw new Problem("Driver ID: 3 to 40 letters, numbers, dots or dashes, or a full email address.");
      }
      if (password.length < 8) throw new Problem("The password needs at least 8 characters.");
      const { data, error } = await db.auth.admin.createUser({
        email: toEmail(login), password, email_confirm: true,
        user_metadata: { full_name: name, role: "driver" },
        app_metadata: { created_by: me.id, fleet_id: fleetId },
      });
      if (error) {
        throw new Problem(/already|registered|exists/i.test(error.message)
          ? "That driver ID or email is already used. Pick another." : error.message);
      }
      const uid = data.user.id;
      await db.from("profiles").upsert({ id: uid, full_name: name, email: toEmail(login), role: "driver" });
      const { error: mErr } = await db.from("fleet_members").insert({ fleet_id: fleetId, user_id: uid, role: "driver" });
      if (mErr) throw new Error(mErr.message);
      if (body.vehicle_id) await assign(db, fleetId, String(body.vehicle_id), uid);
      return json({ user_id: uid, login });
    }

    // Everything else is about one driver of this fleet.
    const uid = String(body.user_id ?? "");
    const { data: member } = await db.from("fleet_members").select("role")
      .eq("fleet_id", fleetId).eq("user_id", uid).maybeSingle();
    if (!member || member.role !== "driver") return json({ error: "That person isn't a driver in this fleet." }, 404);
    const { data: who } = await db.auth.admin.getUserById(uid);
    const madeHere = who?.user?.app_metadata?.fleet_id === fleetId;

    if (body.action === "assign") {
      await assign(db, fleetId, body.vehicle_id ? String(body.vehicle_id) : null, uid);
      return json({ ok: true });
    }
    if (body.action === "reset_password") {
      if (!madeHere) throw new Problem("This driver made their own account, so only they can change its password (Forgot password on the sign-in screen).");
      const password = String(body.password ?? "");
      if (password.length < 8) throw new Problem("The password needs at least 8 characters.");
      const { error } = await db.auth.admin.updateUserById(uid, { password });
      if (error) throw new Error(error.message);
      return json({ ok: true });
    }
    if (body.action === "remove") {
      const { data: vs } = await db.from("vehicles").select("id").eq("fleet_id", fleetId);
      const ids = (vs ?? []).map((v) => v.id);
      if (ids.length) await db.from("vehicles").update({ driver_id: null }).in("id", ids).eq("driver_id", uid);
      await db.from("fleet_members").delete().eq("fleet_id", fleetId).eq("user_id", uid);
      // An account this fleet made, and in no other fleet, is closed so its login stops working.
      const { count } = await db.from("fleet_members").select("*", { count: "exact", head: true }).eq("user_id", uid);
      if (madeHere && !count) await db.auth.admin.deleteUser(uid);
      return json({ ok: true });
    }
    throw new Problem("Unknown action.");
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    return json({ error: message }, e instanceof Problem ? 400 : 500);
  }
});

// A driver drives one vehicle at a time; a vehicle has one driver.
async function assign(db: ReturnType<typeof admin>, fleetId: string, vehicleId: string | null, uid: string) {
  await db.from("vehicles").update({ driver_id: null }).eq("driver_id", uid);
  if (!vehicleId) return;
  const { data: v } = await db.from("vehicles").select("fleet_id").eq("id", vehicleId).maybeSingle();
  if (!v || v.fleet_id !== fleetId) throw new Problem("That vehicle isn't in this fleet.");
  const { error } = await db.from("vehicles").update({ driver_id: uid }).eq("id", vehicleId);
  if (error) throw new Error(error.message);
}
