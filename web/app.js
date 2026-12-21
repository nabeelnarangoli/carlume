// Carlume Fleet web app: managers see and manage their fleet; the admin (the app's owner)
// sees everything and edits plans. Plain JavaScript, no build step: host the folder anywhere.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cfg = window.CARLUME_CONFIG || {};
const app = document.getElementById("app");
const nav = document.getElementById("nav");

if (!cfg.supabaseUrl || !cfg.supabaseAnonKey) {
  app.innerHTML = `<div class="panel"><h1>Almost there</h1><p class="muted">Add your Supabase address and public key to <b>config.js</b>, then reload.</p></div>`;
  throw new Error("config.js is empty");
}
const db = createClient(cfg.supabaseUrl, cfg.supabaseAnonKey);

// ---------------------------------------------------------------- helpers
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const ago = (d) => {
  if (!d) return "never";
  const m = Math.round((Date.now() - new Date(d)) / 60000);
  if (m < 1) return "just now"; if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60); if (h < 48) return `${h} h ago`;
  return new Date(d).toLocaleDateString();
};
const when = (d) => (d ? new Date(d).toLocaleString([], { dateStyle: "medium", timeStyle: "short" }) : "–");
const km = (v) => (v == null ? "–" : `${Math.round(v).toLocaleString()} km`);
const money = (v, cur) => (v == null ? "–" : new Intl.NumberFormat(undefined, { style: "currency", currency: cur || "USD", maximumFractionDigits: 0 }).format(v));
const statusDot = (s) => `<span class="dot ${esc(s || "none")}"></span>`;
const msg = (text, ok) => `<div class="msg ${ok ? "ok-msg" : ""}">${esc(text)}</div>`;
async function call(fn, body) {
  const { data, error } = await db.functions.invoke(fn, { body });
  if (error) throw new Error((await error.context?.json?.().catch(() => null))?.error || error.message);
  if (data?.error) throw new Error(data.error);
  return data;
}

// ---------------------------------------------------------------- state
const state = { user: null, profile: null, admin: false, fleets: [], fleet: null, plans: [] };

async function loadMe() {
  const { data: { user } } = await db.auth.getUser();
  state.user = user;
  if (!user) { state.profile = null; state.admin = false; state.fleets = []; state.fleet = null; return; }
  const [{ data: profile }, { data: isAdmin }, { data: fleets }] = await Promise.all([
    db.from("profiles").select("*").eq("id", user.id).maybeSingle(),
    db.rpc("is_admin"),
    db.from("fleets").select("*").order("created_at"),
  ]);
  state.profile = profile;
  state.admin = !!isAdmin;
  // Admins can read every fleet; "my fleets" are the ones I'm a manager of.
  const { data: mine } = await db.from("fleet_members").select("fleet_id").eq("user_id", user.id).eq("role", "manager");
  const ids = new Set((mine || []).map((m) => m.fleet_id));
  state.fleets = (fleets || []).filter((f) => ids.has(f.id));
  // A manager who confirmed their email before signing in gets the fleet they named at sign-up.
  const wanted = user.user_metadata?.fleet_name;
  if (!state.fleets.length && wanted && profile?.role === "manager" && !localStorage.getItem("fleetMade:" + user.id)) {
    localStorage.setItem("fleetMade:" + user.id, "1");
    const { error } = await db.rpc("create_fleet", { fleet_name: wanted, fleet_country: "XX" });
    if (!error) return loadMe();
  }
  const saved = localStorage.getItem("fleet");
  state.fleet = state.fleets.find((f) => f.id === saved) || state.fleets[0] || null;
}

async function loadPlans() {
  const { data } = await db.from("plans").select("*").eq("active", true).order("sort");
  state.plans = data || [];
}

function drawNav() {
  const r = location.hash || "#/";
  const link = (h, t) => `<a href="${h}" class="${r.startsWith(h) ? "on" : ""}">${t}</a>`;
  if (!state.user) {
    nav.innerHTML = link("#/pricing", "Pricing") + link("#/login", "Sign in");
    return;
  }
  nav.innerHTML =
    (state.fleet ? link("#/dashboard", "Vehicles") + link("#/checks", "Daily checks") + link("#/attendance", "Attendance") + link("#/incidents", "Incidents") +
      link("#/documents", "Documents") + link("#/alerts", "Alerts") + link("#/trips", "Trips") +
      link("#/drivers", "Drivers") + link("#/billing", "Plan") : link("#/start", "Start a fleet")) +
    (state.admin ? link("#/admin", "Admin") : "") +
    `<button id="signout">Sign out</button>`;
  document.getElementById("signout").onclick = async () => { await db.auth.signOut(); location.hash = "#/"; };
}

// ---------------------------------------------------------------- pages
const pages = {
  async "/"() {
    if (state.user) return (location.hash = state.fleet ? "#/dashboard" : (state.admin ? "#/admin" : "#/start"));
    await loadPlans();
    app.innerHTML = `
      <section class="hero">
        <h1>Every vehicle's health, live</h1>
        <p class="muted">Drivers plug a small OBD reader into the car and use the Carlume iPhone app.
        You see warnings, fault codes in plain words, battery, fuel, service and trips for the whole fleet.</p>
        <p class="row" style="justify-content:center"><a class="btn" href="#/login?new=1">Start free</a>
        <a href="#/pricing">See plans</a></p>
      </section>
      ${plansHtml(null)}`;
    bindPlanButtons();
  },

  async "/pricing"() {
    await loadPlans();
    app.innerHTML = `<h1>Plans</h1><p class="muted">Start free with 2 vehicles. Upgrade any time; cancel any time.</p>${plansHtml(state.fleet)}`;
    bindPlanButtons();
  },

  async "/login"(q) {
    let creating = q.get("new") === "1";
    const draw = (note) => {
      app.innerHTML = `
        <div class="auth panel">
          <h1>${creating ? "Create a manager account" : "Sign in"}</h1>
          <p class="muted small">${creating ? "For fleet managers. Drivers sign up in the iPhone app." : "Managers and admin."}</p>
          ${note || ""}
          <form id="f">
            ${creating ? `<label>Your name</label><input name="name" required>
            <label>Company or fleet name</label><input name="fleet" required>` : ""}
            <label>Email</label><input name="email" type="email" required autocomplete="email">
            <label>Password</label><input name="password" type="password" minlength="6" required
              autocomplete="${creating ? "new-password" : "current-password"}">
            <button class="btn" type="submit">${creating ? "Create account" : "Sign in"}</button>
          </form>
          <p class="small"><a href="#" id="toggle">${creating ? "I already have an account" : "Create a manager account"}</a>
          ${creating ? "" : ` · <a href="#" id="forgot">Forgot password</a>`}</p>
        </div>`;
      document.getElementById("toggle").onclick = (e) => { e.preventDefault(); creating = !creating; draw(); };
      const forgot = document.getElementById("forgot");
      if (forgot) forgot.onclick = async (e) => {
        e.preventDefault();
        const email = app.querySelector("input[name=email]").value;
        if (!email) return draw(msg("Type your email first."));
        await db.auth.resetPasswordForEmail(email, { redirectTo: location.origin + location.pathname });
        draw(msg("If that email has an account, a link to set a new password is on its way.", true));
      };
      document.getElementById("f").onsubmit = async (e) => {
        e.preventDefault();
        const f = Object.fromEntries(new FormData(e.target));
        try {
          if (creating) {
            const { data, error } = await db.auth.signUp({ email: f.email, password: f.password,
              options: { data: { full_name: f.name, role: "manager", fleet_name: f.fleet } } });
            if (error) throw error;
            if (!data.session) return draw(msg("Check your email and tap the link to confirm, then sign in.", true));
            // loadMe below makes the fleet from the name saved with the account.
          } else {
            const { error } = await db.auth.signInWithPassword({ email: f.email, password: f.password });
            if (error) throw error;
          }
          await loadMe();
          location.hash = state.fleet ? "#/dashboard" : (state.admin ? "#/admin" : "#/start");
        } catch (err) { draw(msg(err.message)); }
      };
    };
    draw();
  },

  async "/start"() {
    if (!state.user) return (location.hash = "#/login");
    app.innerHTML = `<div class="auth panel"><h1>Start a fleet</h1>
      <p class="muted">Name your fleet. You can add vehicles straight after.</p>
      <form id="f"><label>Company or fleet name</label><input name="name" required>
      <button class="btn">Create fleet</button></form></div>`;
    document.getElementById("f").onsubmit = async (e) => {
      e.preventDefault();
      const name = new FormData(e.target).get("name");
      const { error } = await db.rpc("create_fleet", { fleet_name: name, fleet_country: "XX" });
      if (error) return alert(error.message);
      await db.from("profiles").update({ role: "manager" }).eq("id", state.user.id);
      await loadMe();
      location.hash = "#/dashboard";
    };
  },

  async "/dashboard"() {
    if (!(await needFleet())) return;
    const { data: vehicles } = await db.from("vehicles").select("*").eq("fleet_id", state.fleet.id).order("name");
    const ids = (vehicles || []).map((v) => v.id);
    const { data: statuses } = ids.length ? await db.from("vehicle_status").select("vehicle_id,driver_id,updated_at,connected,engine_running,status,battery_v,fuel_pct,odometer_km,coolant_c,speed_kmh,mil_on,codes,next_service,service_state,battery_grade,last_trip").in("vehicle_id", ids) : { data: [] };
    const st = Object.fromEntries((statuses || []).map((s) => [s.vehicle_id, s]));
    const names = await driverNames();
    const today = await todayChecks(ids);
    const urgent = (statuses || []).filter((s) => s.status === "urgent").length;
    const warn = (statuses || []).filter((s) => s.status === "warning").length;
    const driving = (statuses || []).filter((s) => s.engine_running && Date.now() - new Date(s.updated_at) < 15 * 60000).length;
    app.innerHTML = `
      ${fleetHeader("Vehicles")}
      <div class="grid">
        <div class="panel stat"><b>${vehicles.length}</b><span>Vehicles (plan allows ${state.fleet.vehicle_limit})</span></div>
        <div class="panel stat"><b style="color:var(--red)">${urgent}</b><span>Urgent</span></div>
        <div class="panel stat"><b style="color:var(--orange)">${warn}</b><span>Warnings</span></div>
        <div class="panel stat"><b style="color:var(--green)">${driving}</b><span>Driving now</span></div>
      </div>
      <h2 class="spread">Vehicles <button class="btn" id="add">Add a vehicle</button></h2>
      <div class="panel">
        ${vehicles.length ? `<table><tr><th>Vehicle</th><th>Driver</th><th>Battery</th><th>Fuel</th><th>Odometer</th><th>Codes</th><th>Today's check</th><th>Updated</th></tr>
        ${vehicles.map((v) => { const s = st[v.id] || {}; return `
          <tr class="click" data-id="${v.id}">
            <td>${statusDot(s.status)}<b>${esc(v.name)}</b> <span class="muted small">${esc(v.plate)}</span></td>
            <td>${esc(names[v.driver_id] || (v.driver_id ? "Driver" : "–"))}</td>
            <td>${s.battery_v ? s.battery_v.toFixed(1) + " V" : "–"}</td>
            <td>${s.fuel_pct != null ? Math.round(s.fuel_pct) + "%" : "–"}</td>
            <td>${km(s.odometer_km)}</td>
            <td>${(s.codes || []).map((c) => esc(c.code)).join(", ") || "–"}</td>
            <td>${checkBadge(today[v.id], v.driver_id)}</td>
            <td class="muted small">${ago(s.updated_at)}</td></tr>`; }).join("")}</table>`
        : `<p class="muted">No vehicles yet. Add one, then give its code to the driver: they sign in to the Carlume iPhone app as a driver and enter it.</p>`}
      </div>`;
    app.querySelectorAll("tr.click").forEach((tr) => (tr.onclick = () => (location.hash = "#/vehicle/" + tr.dataset.id)));
    document.getElementById("add").onclick = addVehicle;
  },

  async "/vehicle"(q, id) {
    if (!(await needFleet())) return;
    const { data: v } = await db.from("vehicles").select("*").eq("id", id).single();
    const [{ data: s }, { data: alerts }, { data: trips }, { data: checks }] = await Promise.all([
      db.from("vehicle_status").select("*").eq("vehicle_id", id).maybeSingle(),
      db.from("alerts").select("*").eq("vehicle_id", id).order("created_at", { ascending: false }).limit(50),
      db.from("trips").select("*").eq("vehicle_id", id).order("started_at", { ascending: false }).limit(50),
      db.from("vehicle_checks").select("*").eq("vehicle_id", id).order("created_at", { ascending: false }).limit(30),
    ]);
    const names = await driverNames();
    app.innerHTML = `
      <p><a href="#/dashboard">← Vehicles</a></p>
      <div class="spread"><h1>${statusDot(s?.status)}${esc(v.name)} <span class="muted small">${esc(v.plate)}</span></h1>
        <div class="row"><button class="ghost" id="code">New driver code</button><button class="danger" id="remove">Remove</button></div></div>
      <p class="muted">${esc([v.year, v.make, v.model].filter(Boolean).join(" "))} · Driver: ${esc(names[v.driver_id] || "none yet")}
        · Code <span class="code">${esc(v.join_code)}</span></p>
      <div class="grid">
        ${stat(s?.battery_v ? s.battery_v.toFixed(1) + " V" : "–", "Battery" + (s?.battery_grade ? " · " + esc(s.battery_grade) : ""))}
        ${stat(s?.fuel_pct != null ? Math.round(s.fuel_pct) + "%" : "–", "Fuel")}
        ${stat(km(s?.odometer_km), "Odometer")}
        ${stat(s?.coolant_c != null ? Math.round(s.coolant_c) + " °C" : "–", "Coolant")}
        ${stat(esc(s?.next_service || "–"), "Next service")}
        ${stat(ago(s?.updated_at), "Last update")}
      </div>
      <h2>Fault codes</h2>
      <div class="panel">${(s?.codes || []).length ? `<table><tr><th>Code</th><th>Meaning</th><th>What to do</th></tr>
        ${s.codes.map((c) => `<tr><td><b>${esc(c.code)}</b> <span class="pill">${esc(c.kind)}</span></td><td>${esc(c.text)}</td><td>${esc(c.verdict)}</td></tr>`).join("")}</table>`
        : `<p class="muted">No fault codes${s?.mil_on ? "" : ", check engine light off"}.</p>`}</div>
      <h2>Daily checks</h2>
      ${checksTable(checks || [], { [v.id]: v.name }, names)}
      <h2>Warnings</h2>
      <div class="panel">${(alerts || []).length ? `<table>${alerts.map((a) => `<tr><td>${statusDot(a.level)}${esc(a.message)}<div class="muted small">${esc(a.advice)}</div></td><td class="muted small">${when(a.created_at)}</td></tr>`).join("")}</table>` : `<p class="muted">No warnings.</p>`}</div>
      <h2>Trips</h2>
      ${tripsTable(trips || [], { [v.id]: v.name }, names)}`;
    bindCheckRows();
    document.getElementById("code").onclick = async () => {
      if (!confirm("Make a new code? The old code stops working; drivers already joined stay joined.")) return;
      const { error } = await db.rpc("new_vehicle_code", { v: id });
      if (error) alert(error.message); route();
    };
    document.getElementById("remove").onclick = async () => {
      if (!confirm(`Remove ${v.name} and all its history? This can't be undone.`)) return;
      const { error } = await db.from("vehicles").delete().eq("id", id);
      if (error) return alert(error.message);
      location.hash = "#/dashboard";
    };
  },

  async "/checks"(q) {
    if (!(await needFleet())) return;
    const vehicles = await fleetVehicles();
    const ids = Object.keys(vehicles);
    const day = q.get("day") || new Date().toISOString().slice(0, 10);
    const from = new Date(day + "T00:00:00"), to = new Date(from.getTime() + 86400000);
    const { data } = ids.length ? await db.from("vehicle_checks").select("*").in("vehicle_id", ids)
      .gte("created_at", from.toISOString()).lt("created_at", to.toISOString()).order("created_at", { ascending: false }) : { data: [] };
    const names = await driverNames();
    const { data: vs } = await db.from("vehicles").select("id, name, driver_id").eq("fleet_id", state.fleet.id).order("name");
    const byVehicle = {}; (data || []).forEach((c) => (byVehicle[c.vehicle_id] ||= []).push(c));
    const checkedIn = (vs || []).filter((v) => byVehicle[v.id]?.some((c) => c.kind === "check_in")).length;
    const out = (vs || []).filter((v) => byVehicle[v.id]?.some((c) => c.kind === "check_out")).length;
    const problems = (data || []).reduce((n, c) => n + c.issue_count, 0);
    const missing = (vs || []).filter((v) => v.driver_id && !byVehicle[v.id]);
    app.innerHTML = `${fleetHeader("Daily checks")}
      <div class="row" style="margin-bottom:14px"><label class="small muted">Day</label>
        <input type="date" id="day" value="${esc(day)}" style="width:auto">
        <a class="ghost btn" href="#/checklist">Edit the checklist</a></div>
      <div class="grid">
        ${stat(checkedIn, "Checked in")}${stat(out, "Checked out")}
        ${stat(`<span style="color:${problems ? "var(--orange)" : "inherit"}">${problems}</span>`, "Problems reported")}
        ${stat(`<span style="color:${missing.length ? "var(--orange)" : "inherit"}">${missing.length}</span>`, "Vehicles with a driver and no check")}
      </div>
      ${missing.length ? `<div class="panel small">No check yet: ${missing.map((v) => `<b>${esc(v.name)}</b> (${esc(names[v.driver_id] || "driver")})`).join(", ")}</div>` : ""}
      <h2>Checks</h2>${checksTable(data || [], vehicles, names)}`;
    document.getElementById("day").onchange = (e) => (location.hash = "#/checks?day=" + e.target.value);
    bindCheckRows();
  },

  async "/check"(q, id) {
    if (!(await needFleet())) return;
    const { data: c, error } = await db.from("vehicle_checks").select("*").eq("id", id).single();
    if (error) throw error;
    const vehicles = await fleetVehicles();
    const names = await driverNames();
    const isIn = c.kind === "check_in";
    app.innerHTML = `<p><a href="#/checks">← Daily checks</a></p>
      <div class="check-hero ${isIn ? "in" : "out"}"><div class="check-icon">${isIn ? "☀️" : "🌙"}</div>
        <div><h1>${isIn ? "Check-in" : "Check-out"} · ${esc(vehicles[c.vehicle_id] || "")}</h1>
        <p>${when(c.created_at)} · ${esc(names[c.driver_id] || "Driver")}${c.shift_minutes != null ? ` · shift ${Math.floor(c.shift_minutes / 60)} h ${c.shift_minutes % 60} min` : ""}</p></div></div>
      <div class="grid">${stat(km(c.odometer_km), "Odometer")}${stat(c.fuel_pct != null ? Math.round(c.fuel_pct) + "%" : "–", "Fuel")}
        ${stat(c.battery_v ? Number(c.battery_v).toFixed(1) + " V" : "–", "Battery")}${stat(c.codes?.length ? esc(c.codes.join(", ")) : "None", "Fault codes")}</div>
      <div class="panel"><ul class="checklist">${(c.items || []).map((a) => `
        <li class="r-${esc(a.result)}"><span class="res">${a.result === "ok" ? "✓" : a.result === "issue" ? "!" : "–"}</span>
          <div><b>${esc(a.label)}</b>${a.note ? `<div class="note">${esc(a.note)}</div>` : ""}</div>
          <span class="pill">${a.result === "ok" ? "OK" : a.result === "issue" ? "Problem" : "N/A"}</span></li>`).join("")}</ul>
        ${c.notes ? `<p><b>Driver's note:</b> ${esc(c.notes)}</p>` : ""}</div>`;
  },

  async "/checklist"() {
    if (!(await needFleet())) return;
    const { data } = await db.from("fleets").select("checklist").eq("id", state.fleet.id).single();
    let items = (data?.checklist?.length ? data.checklist : DEFAULT_CHECKLIST).map((i) => ({ ...i }));
    const draw = (note) => {
      app.innerHTML = `${fleetHeader("Checklist")}
        <p class="muted">What drivers check at check-in (start of day) and check-out (end of day). Changes reach drivers' phones the next time the app opens.</p>
        ${note || ""}
        <div class="panel"><table><tr><th>Item</th><th>What to look for</th><th>Section</th><th>When</th><th></th></tr>
        ${items.map((i, n) => `<tr data-n="${n}">
          <td><input name="label" value="${esc(i.label)}"></td><td><input name="hint" value="${esc(i.hint)}"></td>
          <td><select name="group">${GROUPS.map((g) => `<option ${g === i.group ? "selected" : ""}>${esc(g)}</option>`).join("")}</select></td>
          <td><select name="phase">${[["in", "Check-in"], ["out", "Check-out"], ["both", "Both"]].map(([v, t]) => `<option value="${v}" ${v === i.phase ? "selected" : ""}>${t}</option>`).join("")}</select></td>
          <td class="row"><button class="ghost" data-up="${n}" title="Move up">↑</button><button class="danger" data-del="${n}">Remove</button></td></tr>`).join("")}
        </table>
        <p class="row"><button class="ghost" id="addItem">Add an item</button><button class="btn" id="saveList">Save checklist</button>
          <button class="ghost" id="resetList">Use the standard list</button></p></div>`;
      const read = () => app.querySelectorAll("tr[data-n]").forEach((tr) => {
        const i = items[tr.dataset.n];
        ["label", "hint", "group", "phase"].forEach((k) => (i[k] = tr.querySelector(`[name=${k}]`).value.trim()));
      });
      app.querySelectorAll("[data-del]").forEach((b) => (b.onclick = () => { read(); items.splice(b.dataset.del, 1); draw(); }));
      app.querySelectorAll("[data-up]").forEach((b) => (b.onclick = () => {
        read(); const n = +b.dataset.up; if (n > 0) [items[n - 1], items[n]] = [items[n], items[n - 1]]; draw();
      }));
      document.getElementById("addItem").onclick = () => {
        read(); items.push({ id: "item_" + Date.now().toString(36), label: "New item", hint: "", icon: "checkmark.circle", group: GROUPS[0], phase: "in" }); draw();
      };
      document.getElementById("resetList").onclick = () => { items = DEFAULT_CHECKLIST.map((i) => ({ ...i })); draw(msg("Standard list loaded. Save to use it.", true)); };
      document.getElementById("saveList").onclick = async () => {
        read();
        items = items.filter((i) => i.label);
        const { error } = await db.from("fleets").update({ checklist: items }).eq("id", state.fleet.id);
        draw(error ? msg(error.message) : msg("Saved. Drivers get the new list next time they open Carlume.", true));
      };
    };
    draw();
  },

  async "/incidents"(q) {
    if (!(await needFleet())) return;
    const vehicles = await fleetVehicles();
    const names = await driverNames();
    const filter = q.get("show") || "open";
    let query = db.from("incidents").select("*").eq("fleet_id", state.fleet.id).order("happened_at", { ascending: false }).limit(300);
    if (filter === "open") query = query.neq("status", "resolved");
    if (filter === "resolved") query = query.eq("status", "resolved");
    const { data } = await query;
    const tabs = [["open", "Open"], ["resolved", "Resolved"], ["all", "All"]].map(([k, t]) =>
      `<button class="${k === filter ? "on" : ""}" data-show="${k}">${t}</button>`).join("");
    app.innerHTML = `${fleetHeader("Incidents")}
      <div class="spread"><div class="tabs">${tabs}</div><button class="btn" id="newIncident">Report an incident</button></div>
      <div id="incidentForm"></div>
      <div class="panel">${(data || []).length ? `<table><tr><th>When</th><th></th><th>What</th><th>Vehicle</th><th>Driver</th><th>Status</th></tr>
      ${data.map((i) => `<tr class="click" data-incident="${esc(i.id)}"><td>${when(i.happened_at)}</td>
        <td>${i.kind === "accident" ? "💥 Accident" : "🔧 Issue"}</td>
        <td><b>${esc(i.title)}</b> <span class="pill ${i.severity === "high" ? "warn" : ""}">${esc(i.severity)}</span>${i.photos?.length ? ` 📷 ${i.photos.length}` : ""}</td>
        <td>${esc(vehicles[i.vehicle_id] || "–")}</td><td>${esc(names[i.driver_id] || names[i.reported_by] || "–")}</td>
        <td><span class="pill ${i.status === "resolved" ? "good" : "warn"}">${statusText(i.status)}</span></td></tr>`).join("")}</table>`
        : `<p class="muted">Nothing here. Drivers report issues and accidents from the Live screen of the app.</p>`}</div>`;
    app.querySelectorAll("[data-show]").forEach((b) => (b.onclick = () => (location.hash = "#/incidents?show=" + b.dataset.show)));
    app.querySelectorAll("tr[data-incident]").forEach((tr) => (tr.onclick = () => (location.hash = "#/incident/" + tr.dataset.incident)));
    document.getElementById("newIncident").onclick = () => incidentForm(vehicles);
  },

  async "/incident"(q, id) {
    if (!(await needFleet())) return;
    const { data: i, error } = await db.from("incidents").select("*").eq("id", id).single();
    if (error) throw error;
    const vehicles = await fleetVehicles();
    const names = await driverNames();
    const urls = await Promise.all((i.photos || []).map(async (p) =>
      (await db.storage.from("fleet-files").createSignedUrl(p, 3600)).data?.signedUrl));
    app.innerHTML = `<p><a href="#/incidents">← Incidents</a></p>
      <div class="check-hero ${i.kind === "accident" ? "in" : "out"}"><div class="check-icon">${i.kind === "accident" ? "💥" : "🔧"}</div>
        <div><h1>${esc(i.title)}</h1><p>${i.kind === "accident" ? "Accident" : "Issue"} · ${when(i.happened_at)} · ${esc(vehicles[i.vehicle_id] || "no vehicle")}
        · ${esc(names[i.driver_id] || names[i.reported_by] || "")}</p></div></div>
      <div class="grid">${stat(esc(i.severity), "How serious")}${stat(statusText(i.status), "Status")}
        ${stat(km(i.odometer_km), "Odometer")}${i.kind === "accident" ? stat(i.injuries ? "Yes" : "No", "Injuries") : ""}</div>
      <div class="panel">
        ${i.description ? `<p>${esc(i.description)}</p>` : ""}
        ${i.location ? `<p><b>Where:</b> ${esc(i.location)}</p>` : ""}
        ${i.other_party ? `<p><b>Other party:</b> ${esc(i.other_party)}</p>` : ""}
        ${i.police_report ? `<p><b>Police report:</b> ${esc(i.police_report)}</p>` : ""}
        ${urls.filter(Boolean).length ? `<div class="photos">${urls.filter(Boolean).map((u) =>
          `<a href="${esc(u)}" target="_blank" rel="noopener"><img src="${esc(u)}" alt="Incident photo"></a>`).join("")}</div>` : ""}
      </div>
      <h2>Follow-up</h2>
      <div class="panel"><form id="follow">
        <label>Status</label><select name="status">${["open", "in_progress", "resolved"].map((s) =>
          `<option value="${s}" ${s === i.status ? "selected" : ""}>${statusText(s)}</option>`).join("")}</select>
        <label>Note for the driver and the record</label><textarea name="manager_note" rows="3">${esc(i.manager_note)}</textarea>
        <p class="row"><button class="btn">Save</button><span id="saved" class="muted small"></span></p></form></div>`;
    document.getElementById("follow").onsubmit = async (e) => {
      e.preventDefault();
      const f = Object.fromEntries(new FormData(e.target));
      const { error } = await db.from("incidents").update(f).eq("id", id);
      document.getElementById("saved").textContent = error ? error.message : "Saved.";
    };
  },

  async "/documents"(q) {
    if (!(await needFleet())) return;
    const tab = q.get("tab") || "drivers";
    const { data: docs } = await db.from("documents").select("*").eq("fleet_id", state.fleet.id).order("expires_on", { ascending: true, nullsFirst: false });
    const { data: vs } = await db.from("vehicles").select("id, name").eq("fleet_id", state.fleet.id).order("name");
    const { data: members } = await db.from("fleet_members").select("user_id").eq("fleet_id", state.fleet.id).eq("role", "driver");
    const names = await driverNames();
    const owners = tab === "drivers"
      ? (members || []).map((m) => ({ id: m.user_id, name: names[m.user_id] || "Driver", type: "driver" }))
      : (vs || []).map((v) => ({ id: v.id, name: v.name, type: "vehicle" }));
    const ownerName = (d) => d.owner_type === "vehicle" ? ((vs || []).find((v) => v.id === d.vehicle_id)?.name || "Vehicle") : (names[d.driver_id] || "Driver");
    const due = (docs || []).filter((d) => ["soon", "expired"].includes(docState(d)));
    const tabs = [["drivers", "Drivers"], ["vehicles", "Vehicles"]].map(([k, t]) =>
      `<button class="${k === tab ? "on" : ""}" data-tab="${k}">${t}</button>`).join("");
    app.innerHTML = `${fleetHeader("Documents")}
      ${due.length ? `<div class="panel"><h3 style="margin-top:0">⚠️ Need renewing</h3><table>${due.map((d) => docRow(d, ownerName(d))).join("")}</table></div>` : ""}
      <div class="tabs">${tabs}</div><div id="docForm"></div>
      ${owners.length ? owners.map((o) => {
        const mine = (docs || []).filter((d) => o.type === "driver" ? (d.owner_type === "driver" && d.driver_id === o.id) : (d.owner_type === "vehicle" && d.vehicle_id === o.id));
        return `<div class="panel"><div class="spread"><h3 style="margin:0">${o.type === "driver" ? "👤" : "🚗"} ${esc(o.name)}</h3>
          <button class="ghost" data-add="${esc(o.id)}" data-type="${o.type}" data-name="${esc(o.name)}">+ Add document</button></div>
          ${mine.length ? `<table>${mine.map((d) => docRow(d, null)).join("")}</table>` : `<p class="muted small">No documents yet.</p>`}</div>`;
      }).join("") : `<div class="panel"><p class="muted">No ${tab} yet.</p></div>`}`;
    app.querySelectorAll("[data-tab]").forEach((b) => (b.onclick = () => (location.hash = "#/documents?tab=" + b.dataset.tab)));
    app.querySelectorAll("[data-add]").forEach((b) => (b.onclick = () => docForm({ id: b.dataset.add, type: b.dataset.type, name: b.dataset.name })));
    app.querySelectorAll("[data-open]").forEach((b) => (b.onclick = async () => {
      const { data } = await db.storage.from("fleet-files").createSignedUrl(b.dataset.open, 600);
      if (data?.signedUrl) window.open(data.signedUrl, "_blank", "noopener");
    }));
    app.querySelectorAll("[data-del]").forEach((b) => (b.onclick = async () => {
      if (!confirm("Delete this document and its saved copy? This can't be undone.")) return;
      const d = (docs || []).find((x) => x.id === b.dataset.del);
      await db.from("documents").delete().eq("id", d.id);
      if (d.file_path) await db.storage.from("fleet-files").remove([d.file_path]);
      route();
    }));
  },

  async "/attendance"(q) {
    if (!(await needFleet())) return;
    const today = new Date();
    const first = new Date(today.getFullYear(), today.getMonth(), 1);
    const iso = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
    const from = q.get("from") || iso(first), to = q.get("to") || iso(today), who = q.get("driver") || "";
    const vehicles = await fleetVehicles();
    const ids = Object.keys(vehicles);
    const names = await driverNames();
    const start = new Date(from + "T00:00:00"), end = new Date(new Date(to + "T00:00:00").getTime() + 86400000);
    const { data } = ids.length ? await db.from("vehicle_checks").select("id, vehicle_id, driver_id, kind, created_at, issue_count")
      .in("vehicle_id", ids).gte("created_at", start.toISOString()).lt("created_at", end.toISOString()).order("created_at") : { data: [] };
    const shifts = buildShifts(data || []).filter((s) => !who || s.driver === who);
    const drivers = [...new Set(shifts.map((s) => s.driver))].sort((a, b) => (names[a] || "").localeCompare(names[b] || ""));
    const dayKey = (s) => new Date(s.in || s.out).toDateString();
    const hm = (m) => (m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`);
    const t = (d) => (d ? new Date(d).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }) : "–");
    app.innerHTML = `${fleetHeader("Attendance")}
      <form id="range" class="row" style="flex-wrap:wrap;align-items:flex-end;margin-bottom:14px">
        <div><label class="small">From</label><input type="date" name="from" value="${esc(from)}"></div>
        <div><label class="small">To</label><input type="date" name="to" value="${esc(to)}"></div>
        <div><label class="small">Driver</label><select name="driver"><option value="">All drivers</option>
          ${Object.entries(names).map(([id, n]) => `<option value="${esc(id)}" ${id === who ? "selected" : ""}>${esc(n)}</option>`).join("")}</select></div>
        <button class="btn">Show</button><button class="ghost" type="button" id="csv">Download spreadsheet (CSV)</button></form>
      <div class="panel">${drivers.length ? `<table><tr><th>Driver</th><th>Days worked</th><th>Total time</th><th>Average day</th><th>Usual start</th><th>Missing check</th></tr>
        ${drivers.map((d) => {
          const mine = shifts.filter((s) => s.driver === d);
          const days = new Set(mine.map(dayKey)).size;
          const total = mine.reduce((n, s) => n + (s.minutes || 0), 0);
          const starts = mine.filter((s) => s.in).map((s) => { const x = new Date(s.in); return x.getHours() * 60 + x.getMinutes(); }).sort((a, b) => a - b);
          const median = starts.length ? starts[Math.floor(starts.length / 2)] : null;
          const missing = mine.filter((s) => !s.in || !s.out).length;
          return `<tr><td><b>${esc(names[d] || "Driver")}</b></td><td>${days}</td><td>${hm(total)}</td><td>${days ? hm(Math.round(total / days)) : "–"}</td>
            <td>${median == null ? "–" : `${String(Math.floor(median / 60)).padStart(2, "0")}:${String(median % 60).padStart(2, "0")}`}</td>
            <td>${missing ? `<span class="pill warn">${missing}</span>` : "0"}</td></tr>`;
        }).join("")}</table>` : `<p class="muted">No check-ins in these dates.</p>`}</div>
      <h2>Day by day</h2>
      <div class="panel">${shifts.length ? `<table><tr><th>Date</th><th>Driver</th><th>Vehicle</th><th>Check-in</th><th>Check-out</th><th>Time</th></tr>
        ${shifts.map((s) => `<tr><td>${new Date(s.in || s.out).toLocaleDateString()}</td><td>${esc(names[s.driver] || "Driver")}</td>
          <td>${esc(vehicles[s.vehicle] || "")}</td><td>${t(s.in)}</td><td>${t(s.out)}</td>
          <td>${s.minutes != null ? hm(s.minutes) : `<span class="pill warn">${s.out ? "No check-in" : "No check-out"}</span>`}</td></tr>`).join("")}</table>` : `<p class="muted">Nothing to show.</p>`}</div>`;
    document.getElementById("range").onsubmit = (e) => {
      e.preventDefault();
      const f = new URLSearchParams(new FormData(e.target));
      location.hash = "#/attendance?" + f.toString();
    };
    document.getElementById("csv").onclick = () => {
      const rows = [["date", "driver", "vehicle", "check_in", "check_out", "hours", "problems_reported"]].concat(shifts.slice().reverse().map((s) => [
        new Date(s.in || s.out).toISOString().slice(0, 10), names[s.driver] || "", vehicles[s.vehicle] || "",
        s.in ? new Date(s.in).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false }) : "",
        s.out ? new Date(s.out).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false }) : "",
        s.minutes != null ? (s.minutes / 60).toFixed(2) : "", s.problems]));
      downloadCSV(rows, `carlume-attendance-${from}-to-${to}.csv`);
    };
  },

  async "/alerts"() {
    if (!(await needFleet())) return;
    const vehicles = await fleetVehicles();
    const ids = Object.keys(vehicles);
    const { data } = ids.length ? await db.from("alerts").select("*").in("vehicle_id", ids).order("created_at", { ascending: false }).limit(200) : { data: [] };
    app.innerHTML = `${fleetHeader("Alerts")}<div class="panel">${(data || []).length ? `<table><tr><th>Vehicle</th><th>Warning</th><th>When</th></tr>
      ${data.map((a) => `<tr class="click" data-id="${a.vehicle_id}"><td>${statusDot(a.level)}${esc(vehicles[a.vehicle_id])}</td><td>${esc(a.message)}<div class="muted small">${esc(a.advice)}</div></td><td class="muted small">${when(a.created_at)}</td></tr>`).join("")}</table>`
      : `<p class="muted">No warnings from your vehicles.</p>`}</div>`;
    app.querySelectorAll("tr.click").forEach((tr) => (tr.onclick = () => (location.hash = "#/vehicle/" + tr.dataset.id)));
  },

  async "/trips"() {
    if (!(await needFleet())) return;
    const vehicles = await fleetVehicles();
    const ids = Object.keys(vehicles);
    const { data } = ids.length ? await db.from("trips").select("*").in("vehicle_id", ids).order("started_at", { ascending: false }).limit(500) : { data: [] };
    const names = await driverNames();
    app.innerHTML = `${fleetHeader("Trips")}<p class="row"><button class="ghost" id="csv">Download as spreadsheet (CSV)</button></p>${tripsTable(data || [], vehicles, names)}`;
    document.getElementById("csv").onclick = () => {
      const rows = [["start", "end", "vehicle", "driver", "km", "minutes", "score", "idle_pct", "hard_accel", "hard_brake", "litres", "cost", "currency"]]
        .concat((data || []).map((t) => [t.started_at, t.ended_at, vehicles[t.vehicle_id], names[t.driver_id] || "", t.km?.toFixed(1), Math.round(t.minutes),
          t.score, Math.round(t.idle_pct), t.harsh_accel, t.harsh_brake, t.litres?.toFixed(2) ?? "", t.cost?.toFixed(2) ?? "", t.currency ?? ""]));
      const csv = rows.map((r) => r.map((c) => `"${String(c ?? "").replace(/"/g, '""')}"`).join(",")).join("\n");
      const a = document.createElement("a");
      a.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" }));
      a.download = `carlume-trips-${new Date().toISOString().slice(0, 10)}.csv`;
      a.click();
    };
  },

  async "/drivers"() {
    if (!(await needFleet())) return;
    const { data: members } = await db.from("fleet_members").select("user_id, role, created_at").eq("fleet_id", state.fleet.id);
    const uids = (members || []).map((m) => m.user_id);
    const { data: people } = uids.length ? await db.from("profiles").select("id, full_name, email").in("id", uids) : { data: [] };
    const byId = Object.fromEntries((people || []).map((p) => [p.id, p]));
    const { data: vehicles } = await db.from("vehicles").select("id, name, driver_id").eq("fleet_id", state.fleet.id).order("name");
    const vOptions = (sel) => `<option value="">No vehicle</option>` + (vehicles || []).map((v) =>
      `<option value="${esc(v.id)}" ${v.id === sel ? "selected" : ""}>${esc(v.name)}</option>`).join("");
    const drivesOf = (uid) => (vehicles || []).find((v) => v.driver_id === uid)?.id || "";
    const drivers = (members || []).filter((m) => m.role === "driver");
    const managers = (members || []).filter((m) => m.role === "manager");
    app.innerHTML = `${fleetHeader("Drivers")}
      <div class="panel"><h3 style="margin-top:0">Add a driver</h3>
        <p class="muted small">Make a login for the driver. They open Carlume, tap Driver and sign in with this driver ID and password; the vehicle you pick is linked straight away.</p>
        <form id="addDriver" class="row" style="flex-wrap:wrap;align-items:flex-end">
          <div><label class="small">Name</label><input name="full_name" required></div>
          <div><label class="small">Driver ID or email</label><input name="login" required minlength="3" placeholder="ahmed.van3" autocapitalize="none"></div>
          <div><label class="small">Password</label><input name="password" required minlength="8" value="${esc(makePassword())}"></div>
          <div><label class="small">Vehicle</label><select name="vehicle_id">${vOptions("")}</select></div>
          <button class="btn">Add driver</button>
        </form><div id="made"></div></div>
      <h2>Drivers</h2>
      <div class="panel">${drivers.length ? `<table><tr><th>Name</th><th>Driver ID</th><th>Vehicle</th><th></th></tr>
      ${drivers.map((m) => `<tr data-uid="${esc(m.user_id)}"><td>${esc(byId[m.user_id]?.full_name || "–")}</td>
        <td class="code">${esc(shownLogin(byId[m.user_id]?.email || ""))}</td>
        <td><select class="assign">${vOptions(drivesOf(m.user_id))}</select></td>
        <td class="row"><button class="ghost reset">New password</button><button class="danger remove">Remove</button></td></tr>`).join("")}</table>`
        : `<p class="muted">No drivers yet. Add one above.</p>`}</div>
      <h2>Managers</h2>
      <div class="panel"><table>${managers.map((m) => `<tr><td>${esc(byId[m.user_id]?.full_name || "–")}</td><td>${esc(byId[m.user_id]?.email || "")}</td></tr>`).join("")}</table></div>`;

    const driverCall = (body) => call("manage-driver", { fleet_id: state.fleet.id, ...body });
    document.getElementById("addDriver").onsubmit = async (e) => {
      e.preventDefault();
      const f = Object.fromEntries(new FormData(e.target));
      const btn = e.target.querySelector("button"); btn.disabled = true;
      try {
        const r = await driverCall({ action: "create", full_name: f.full_name.trim(), login: f.login.trim().toLowerCase(),
          password: f.password, vehicle_id: f.vehicle_id || undefined });
        await pages["/drivers"]();
        document.getElementById("made").innerHTML = credentials(f.full_name, r.login, f.password);
      } catch (err) { alert(err.message); btn.disabled = false; }
    };
    app.querySelectorAll("tr[data-uid]").forEach((tr) => {
      const uid = tr.dataset.uid, name = tr.cells[0].textContent, login = tr.cells[1].textContent;
      tr.querySelector(".assign").onchange = async (e) => {
        try { await driverCall({ action: "assign", user_id: uid, vehicle_id: e.target.value || null }); route(); }
        catch (err) { alert(err.message); }
      };
      tr.querySelector(".reset").onclick = async () => {
        if (!confirm(`Set a new password for ${name}? The old one stops working straight away.`)) return;
        const password = makePassword();
        try {
          await driverCall({ action: "reset_password", user_id: uid, password });
          document.getElementById("made").innerHTML = credentials(name, login, password);
          window.scrollTo({ top: 0, behavior: "smooth" });
        } catch (err) { alert(err.message); }
      };
      tr.querySelector(".remove").onclick = async () => {
        if (!confirm(`Remove ${name} from the fleet? Their phone stops reporting for your vehicles, and a login you made for them stops working.`)) return;
        try { await driverCall({ action: "remove", user_id: uid }); route(); } catch (err) { alert(err.message); }
      };
    });
  },

  async "/billing"(q) {
    if (!(await needFleet())) return;
    await loadMe(); await loadPlans();
    const f = state.fleet;
    app.innerHTML = `${fleetHeader("Plan")}
      ${q.get("done") ? msg("Thanks! Your plan updates here as soon as the payment goes through.", true) : ""}
      <div class="panel"><p>Current plan: <b>${esc(planName(f.plan))}</b> · up to ${f.vehicle_limit} vehicles
        · status <span class="pill">${esc(f.subscription_status)}</span>
        ${f.current_period_end ? ` · renews ${new Date(f.current_period_end).toLocaleDateString()}` : ""}</p>
        ${f.stripe_customer_id ? `<button class="ghost" id="portal">Change card, plan or cancel</button>` : ""}</div>
      ${plansHtml(f)}`;
    bindPlanButtons();
    const portal = document.getElementById("portal");
    if (portal) portal.onclick = async () => {
      try { location.href = (await call("billing-portal", { fleet_id: f.id })).url; } catch (e) { alert(e.message); }
    };
  },

  async "/admin"(q) {
    if (!state.admin) return (location.hash = "#/");
    const tab = q.get("tab") || "overview";
    const tabs = ["overview", "fleets", "users", "plans"].map((t) =>
      `<button class="${t === tab ? "on" : ""}" data-tab="${t}">${t[0].toUpperCase() + t.slice(1)}</button>`).join("");
    app.innerHTML = `<h1>Admin</h1><div class="tabs">${tabs}</div><div id="admin"></div>`;
    app.querySelectorAll("[data-tab]").forEach((b) => (b.onclick = () => (location.hash = "#/admin?tab=" + b.dataset.tab)));
    const box = document.getElementById("admin");
    if (tab === "overview") {
      const { data: o, error } = await db.rpc("admin_overview");
      if (error) return (box.innerHTML = msg(error.message));
      box.innerHTML = `<div class="grid" style="margin-top:16px">
        ${stat(o.fleets, "Fleets")}${stat(o.paying_fleets, "Paying fleets")}${stat(money(o.monthly_revenue_usd, "USD"), "Monthly revenue (list price)")}
        ${stat(o.vehicles, "Vehicles")}${stat(o.users, "People")}${stat(o.drivers_online, "Reporting in the last 15 min")}${stat(o.urgent_now, "Urgent right now")}</div>`;
    }
    if (tab === "fleets") {
      await loadPlans();
      const { data: fleets } = await db.from("fleets").select("*").order("created_at", { ascending: false });
      const { data: vs } = await db.from("vehicles").select("fleet_id");
      const counts = {}; (vs || []).forEach((v) => (counts[v.fleet_id] = (counts[v.fleet_id] || 0) + 1));
      const { data: owners } = await db.from("profiles").select("id, email, full_name");
      const own = Object.fromEntries((owners || []).map((p) => [p.id, p]));
      box.innerHTML = `<div class="panel" style="margin-top:16px"><table><tr><th>Fleet</th><th>Owner</th><th>Vehicles</th><th>Plan</th><th>Status</th><th>Created</th></tr>
        ${(fleets || []).map((f) => `<tr><td><b>${esc(f.name)}</b></td><td>${esc(own[f.owner_id]?.email || "")}</td>
          <td>${counts[f.id] || 0} / ${f.vehicle_limit}</td>
          <td><select data-fleet="${f.id}">${state.plans.map((p) => `<option value="${esc(p.id)}" ${p.id === f.plan ? "selected" : ""}>${esc(p.name)}</option>`).join("")}</select></td>
          <td><span class="pill">${esc(f.subscription_status)}</span></td><td class="muted small">${when(f.created_at)}</td></tr>`).join("")}</table>
        <p class="muted small">Changing a plan here sets it by hand (for example a free trial or a partner). Paid plans normally change by themselves when a customer pays or cancels.</p></div>`;
      box.querySelectorAll("select[data-fleet]").forEach((s) => (s.onchange = async () => {
        const plan = state.plans.find((p) => p.id === s.value);
        const { error } = await db.from("fleets").update({ plan: plan.id, vehicle_limit: plan.vehicle_limit }).eq("id", s.dataset.fleet);
        alert(error ? error.message : `Set to ${plan.name}.`);
      }));
    }
    if (tab === "users") {
      const { data: people } = await db.from("profiles").select("*").order("created_at", { ascending: false }).limit(500);
      box.innerHTML = `<div class="panel" style="margin-top:16px"><table><tr><th>Name</th><th>Email</th><th>Role</th><th>Joined</th></tr>
        ${(people || []).map((p) => `<tr><td>${esc(p.full_name)}</td><td>${esc(p.email)}</td><td><span class="pill">${esc(p.role)}</span></td><td class="muted small">${when(p.created_at)}</td></tr>`).join("")}</table></div>`;
    }
    if (tab === "plans") {
      const { data: plans } = await db.from("plans").select("*").order("sort");
      box.innerHTML = `<div class="panel" style="margin-top:16px">
        <p class="muted small">Prices are what the pricing page shows (US dollars a month). The actual charge comes from the payment provider's price ID. A plan without a price ID shows as "coming soon".</p>
        <table><tr><th>ID</th><th>Name</th><th>$ / month</th><th>Vehicles</th><th>Payment price ID</th><th>Shown</th><th></th></tr>
        ${(plans || []).map((p) => `<tr data-plan="${esc(p.id)}"><td>${esc(p.id)}</td>
          <td><input name="name" value="${esc(p.name)}"></td><td><input name="price_usd_month" type="number" value="${p.price_usd_month}"></td>
          <td><input name="vehicle_limit" type="number" value="${p.vehicle_limit}"></td><td><input name="stripe_price_id" value="${esc(p.stripe_price_id || "")}" placeholder="price_..."></td>
          <td><input name="active" type="checkbox" ${p.active ? "checked" : ""} style="width:auto"></td><td><button class="ghost">Save</button></td></tr>
          <tr><td></td><td colspan="6"><input name="features" data-for="${esc(p.id)}" value="${esc(p.features)}"></td></tr>`).join("")}</table></div>`;
      box.querySelectorAll("tr[data-plan] button").forEach((b) => (b.onclick = async () => {
        const tr = b.closest("tr"); const id = tr.dataset.plan;
        const get = (n) => tr.querySelector(`[name=${n}]`);
        const { error } = await db.from("plans").update({
          name: get("name").value, price_usd_month: Number(get("price_usd_month").value),
          vehicle_limit: Number(get("vehicle_limit").value), stripe_price_id: get("stripe_price_id").value || null,
          active: get("active").checked, features: box.querySelector(`[data-for="${id}"]`).value,
        }).eq("id", id);
        alert(error ? error.message : "Saved.");
      }));
    }
  },
};

// ---------------------------------------------------------------- pieces
const stat = (v, label) => `<div class="panel stat"><b>${v}</b><span>${label}</span></div>`;
const planName = (id) => state.plans.find((p) => p.id === id)?.name || id || "Free";

function fleetHeader(title) {
  const pick = state.fleets.length > 1
    ? `<select id="fleetpick" style="width:auto">${state.fleets.map((f) => `<option value="${f.id}" ${f.id === state.fleet.id ? "selected" : ""}>${esc(f.name)}</option>`).join("")}</select>` : "";
  setTimeout(() => {
    const s = document.getElementById("fleetpick");
    if (s) s.onchange = () => { localStorage.setItem("fleet", s.value); state.fleet = state.fleets.find((f) => f.id === s.value); route(); };
  });
  return `<div class="spread"><div><h1>${esc(title)}</h1><p class="muted">${esc(state.fleet.name)} · ${esc(planName(state.fleet.plan))} plan</p></div>${pick}</div>`;
}

async function needFleet() {
  if (!state.user) { location.hash = "#/login"; return false; }
  if (!state.fleet) { location.hash = state.admin ? "#/admin" : "#/start"; return false; }
  if (!state.plans.length) await loadPlans();
  return true;
}

async function fleetVehicles() {
  const { data } = await db.from("vehicles").select("id, name").eq("fleet_id", state.fleet.id);
  return Object.fromEntries((data || []).map((v) => [v.id, v.name]));
}

async function driverNames() {
  const { data: members } = await db.from("fleet_members").select("user_id").eq("fleet_id", state.fleet.id);
  const uids = (members || []).map((m) => m.user_id);
  if (!uids.length) return {};
  const { data } = await db.from("profiles").select("id, full_name").in("id", uids);
  return Object.fromEntries((data || []).map((p) => [p.id, p.full_name || "Driver"]));
}

const DRIVER_DOMAIN = "drivers.carlume.invalid";
const shownLogin = (email) => (email.endsWith("@" + DRIVER_DOMAIN) ? email.slice(0, -(DRIVER_DOMAIN.length + 1)) : email);
function makePassword() {
  const pick = (set, n) => Array.from(crypto.getRandomValues(new Uint32Array(n)), (x) => set[x % set.length]).join("");
  const w = (n) => pick("abcdefghjkmnpqrstuvwxyz", n);
  const first = w(4);
  return first[0].toUpperCase() + first.slice(1) + "-" + w(4) + "-" + pick("23456789", 4);
}
function credentials(name, login, password) {
  const text = `Your Carlume login\nOpen Carlume, tap Driver, and sign in with:\nDriver ID: ${login}\nPassword: ${password}`;
  setTimeout(() => {
    const b = document.getElementById("copyLogin");
    if (b) b.onclick = () => navigator.clipboard.writeText(text).then(() => (b.textContent = "Copied"));
  });
  return `<div class="msg ok-msg" style="margin-top:12px"><b>${esc(name)}</b> can sign in now.<br>
    Driver ID: <span class="code">${esc(login)}</span> · Password: <span class="code">${esc(password)}</span><br>
    <span class="small">Carlume doesn't show this password again.</span>
    <p class="row"><button class="ghost" id="copyLogin" type="button">Copy login to send</button></p></div>`;
}

// The list drivers see when the fleet hasn't made its own. Same as CheckItem.standard in the app.
const GROUPS = ["Outside", "Inside", "Safety and papers", "Finishing up"];
const DEFAULT_CHECKLIST = [
  ["tyres", "Tyres", "No flat or low tyre, no cuts or bulges", "circle.circle", 0, "in"],
  ["lights", "Lights and indicators", "Headlights, brake lights and indicators work", "headlight.high.beam.fill", 0, "in"],
  ["body", "Body and mirrors", "No new dents, scratches or broken mirrors", "car.side", 0, "both"],
  ["glass", "Windscreen and wipers", "No cracks, wipers clean the glass", "windshield.front.and.wiper", 0, "in"],
  ["leaks", "Nothing leaking", "No puddle of oil, coolant or fuel under the car", "drop.fill", 0, "in"],
  ["warning_lights", "Dashboard warning lights", "No warning lights stay on after starting", "exclamationmark.triangle.fill", 1, "in"],
  ["brakes", "Brakes", "Pedal feels firm, handbrake holds", "exclamationmark.brakesignal", 1, "in"],
  ["seatbelts", "Seat belts", "All belts lock and release", "figure.seated.seatbelt", 1, "in"],
  ["horn", "Horn", "Horn sounds", "speaker.wave.2.fill", 1, "in"],
  ["ac", "Air conditioning", "Blows cold air", "snowflake", 1, "in"],
  ["clean", "Clean inside", "No rubbish, seats and floor clean", "sparkles", 1, "both"],
  ["kit", "Safety kit", "Fire extinguisher, first aid kit and warning triangle on board", "cross.case.fill", 2, "in"],
  ["papers", "Papers", "Registration card and your licence with you", "doc.text.fill", 2, "in"],
  ["drive_problems", "No problems on the road", "No noises, shaking or warning lights while driving", "road.lanes", 3, "out"],
  ["parked", "Parked safely", "Parked in the right place, handbrake on", "parkingsign.circle.fill", 3, "out"],
  ["locked", "Lights off and locked", "Lights and AC off, windows closed, car locked", "lock.fill", 3, "out"],
  ["keys", "Keys handed in", "Keys and fuel card back where they belong", "key.fill", 3, "out"],
].map(([id, label, hint, icon, g, phase]) => ({ id, label, hint, icon, group: GROUPS[g], phase }));

async function todayChecks(ids) {
  if (!ids.length) return {};
  const start = new Date(); start.setHours(0, 0, 0, 0);
  const { data } = await db.from("vehicle_checks").select("vehicle_id, kind, created_at, issue_count")
    .in("vehicle_id", ids).gte("created_at", start.toISOString()).order("created_at");
  const out = {}; (data || []).forEach((c) => (out[c.vehicle_id] ||= []).push(c));
  return out;
}

function checkBadge(list, hasDriver) {
  if (!list?.length) return hasDriver ? `<span class="muted small">Not yet</span>` : "–";
  const last = list[list.length - 1];
  const problems = list.reduce((n, c) => n + c.issue_count, 0);
  const t = new Date(last.created_at).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  return `<span class="pill ${problems ? "warn" : "good"}">${last.kind === "check_in" ? "In" : "Out"} ${t}${problems ? ` · ${problems} problem${problems === 1 ? "" : "s"}` : ""}</span>`;
}

function checksTable(checks, vehicles, names) {
  if (!checks.length) return `<div class="panel"><p class="muted">No checks yet. Drivers check in and out from the Live screen of the Carlume app.</p></div>`;
  return `<div class="panel"><table><tr><th>When</th><th></th><th>Vehicle</th><th>Driver</th><th>Result</th><th>Odometer</th><th>Fuel</th></tr>
    ${checks.map((c) => { const bad = (c.items || []).filter((a) => a.result === "issue"); return `
      <tr class="click" data-check="${esc(c.id)}"><td>${when(c.created_at)}</td>
      <td>${c.kind === "check_in" ? "☀️ In" : "🌙 Out"}</td><td>${esc(vehicles[c.vehicle_id] || "")}</td>
      <td>${esc(names[c.driver_id] || "")}</td>
      <td>${bad.length ? `<span class="pill warn">${bad.length} problem${bad.length === 1 ? "" : "s"}</span> <span class="small">${esc(bad.map((a) => a.label).join(", "))}</span>` : `<span class="pill good">All OK</span>`}</td>
      <td>${km(c.odometer_km)}</td><td>${c.fuel_pct != null ? Math.round(c.fuel_pct) + "%" : "–"}</td></tr>`; }).join("")}</table></div>`;
}

function bindCheckRows() {
  app.querySelectorAll("tr[data-check]").forEach((tr) => (tr.onclick = (e) => { e.stopPropagation(); location.hash = "#/check/" + tr.dataset.check; }));
}

const statusText = (s) => ({ open: "Open", in_progress: "Being handled", resolved: "Resolved" }[s] || s);

function downloadCSV(rows, filename) {
  const csv = rows.map((r) => r.map((c) => `"${String(c ?? "").replace(/"/g, '""')}"`).join(",")).join("\n");
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" }));
  a.download = filename;
  a.click();
}

// Pairs each check-in with the same driver's next check-out (within 20 hours), like the app.
function buildShifts(checks) {
  const out = [], open = {};
  for (const c of checks) {
    if (!c.driver_id) continue;
    const o = open[c.driver_id];
    if (c.kind === "check_in") {
      if (o) out.push({ driver: c.driver_id, vehicle: o.vehicle_id, in: o.created_at, out: null, minutes: null, problems: o.issue_count });
      open[c.driver_id] = c;
    } else if (o && new Date(c.created_at) - new Date(o.created_at) < 20 * 3600 * 1000) {
      out.push({ driver: c.driver_id, vehicle: o.vehicle_id, in: o.created_at, out: c.created_at,
        minutes: Math.round((new Date(c.created_at) - new Date(o.created_at)) / 60000), problems: o.issue_count + c.issue_count });
      delete open[c.driver_id];
    } else {
      out.push({ driver: c.driver_id, vehicle: c.vehicle_id, in: null, out: c.created_at, minutes: null, problems: c.issue_count });
    }
  }
  Object.values(open).forEach((o) => out.push({ driver: o.driver_id, vehicle: o.vehicle_id, in: o.created_at, out: null, minutes: null, problems: o.issue_count }));
  return out.sort((a, b) => new Date(b.in || b.out) - new Date(a.in || a.out));
}

// Documents --------------------------------------------------------------------------------
const DOC_KINDS = {
  licence: ["🪪", "Driving licence"], emirates_id: ["🆔", "National ID"], passport: ["📕", "Passport"], visa: ["🌍", "Visa / residence"],
  registration: ["🚗", "Vehicle registration"], insurance: ["🛡️", "Insurance"], inspection: ["✅", "Inspection / test"],
  permit: ["📄", "Permit"], other: ["📁", "Other"],
};
const DRIVER_KINDS = ["licence", "emirates_id", "passport", "visa", "permit", "other"];
const VEHICLE_KINDS = ["registration", "insurance", "inspection", "permit", "other"];

function docState(d) {
  if (!d.expires_on) return "none";
  const days = Math.round((new Date(d.expires_on + "T00:00:00") - new Date(new Date().toDateString())) / 86400000);
  if (days < 0) return "expired";
  return days <= d.remind_days ? "soon" : "ok";
}

function docRow(d, owner) {
  const [icon, kindName] = DOC_KINDS[d.kind] || DOC_KINDS.other;
  const st = docState(d);
  const days = d.expires_on ? Math.round((new Date(d.expires_on + "T00:00:00") - new Date(new Date().toDateString())) / 86400000) : null;
  const label = st === "none" ? "No expiry" : st === "expired" ? `Expired ${-days} day${days === -1 ? "" : "s"} ago`
    : st === "soon" ? `Expires in ${days} day${days === 1 ? "" : "s"}` : `Valid until ${new Date(d.expires_on).toLocaleDateString()}`;
  return `<tr><td>${icon} <b>${esc(d.title || kindName)}</b>${owner ? ` <span class="muted small">· ${esc(owner)}</span>` : ""}</td>
    <td class="small">${esc(d.number || "")}</td>
    <td><span class="pill ${st === "ok" ? "good" : st === "none" ? "" : "warn"}">${label}</span></td>
    <td class="row">${d.file_path ? `<button class="ghost" data-open="${esc(d.file_path)}">Open copy</button>` : ""}
      <button class="danger" data-del="${esc(d.id)}">Delete</button></td></tr>`;
}

function docForm(owner) {
  const kinds = owner.type === "driver" ? DRIVER_KINDS : VEHICLE_KINDS;
  const box = document.getElementById("docForm");
  const inAYear = new Date(Date.now() + 365 * 86400000).toISOString().slice(0, 10);
  box.innerHTML = `<div class="panel"><h3 style="margin-top:0">Add a document for ${esc(owner.name)}</h3>
    <form id="newDoc" class="row" style="flex-wrap:wrap;align-items:flex-end">
      <div><label class="small">Type</label><select name="kind">${kinds.map((k) => `<option value="${k}">${DOC_KINDS[k][0]} ${DOC_KINDS[k][1]}</option>`).join("")}</select></div>
      <div><label class="small">Name (for Permit or Other)</label><input name="title"></div>
      <div><label class="small">Number</label><input name="number"></div>
      <div><label class="small">Issued</label><input type="date" name="issued_on"></div>
      <div><label class="small">Expires</label><input type="date" name="expires_on" value="${inAYear}"></div>
      <div><label class="small">Remind</label><select name="remind_days"><option value="7">1 week before</option><option value="14">2 weeks before</option>
        <option value="30" selected>1 month before</option><option value="60">2 months before</option><option value="90">3 months before</option></select></div>
      <div><label class="small">Copy (photo or PDF, up to 10 MB)</label><input type="file" name="file" accept="image/jpeg,image/png,application/pdf"></div>
      <button class="btn">Save</button><button class="ghost" type="button" id="cancelDoc">Cancel</button>
    </form></div>`;
  box.scrollIntoView({ behavior: "smooth" });
  document.getElementById("cancelDoc").onclick = () => (box.innerHTML = "");
  document.getElementById("newDoc").onsubmit = async (e) => {
    e.preventDefault();
    const f = Object.fromEntries(new FormData(e.target));
    const btn = e.target.querySelector("button"); btn.disabled = true; btn.textContent = "Saving…";
    try {
      let file_path = null;
      if (f.file && f.file.size) {
        if (f.file.size > 10485760) throw new Error("That file is over 10 MB.");
        const ext = f.file.type === "application/pdf" ? "pdf" : f.file.type === "image/png" ? "png" : "jpg";
        file_path = `${state.fleet.id}/${state.user.id}/${crypto.randomUUID()}.${ext}`;
        const { error } = await db.storage.from("fleet-files").upload(file_path, f.file, { contentType: f.file.type });
        if (error) throw error;
      }
      const { error } = await db.from("documents").insert({
        fleet_id: state.fleet.id, owner_type: owner.type,
        driver_id: owner.type === "driver" ? owner.id : null, vehicle_id: owner.type === "vehicle" ? owner.id : null,
        kind: f.kind, title: ["other", "permit"].includes(f.kind) ? f.title : "", number: f.number,
        issued_on: f.issued_on || null, expires_on: f.expires_on || null, remind_days: Number(f.remind_days),
        file_path, created_by: state.user.id,
      });
      if (error) throw error;
      route();
    } catch (err) { alert(err.message); btn.disabled = false; btn.textContent = "Save"; }
  };
}

// Incidents reported by a manager from the portal.
function incidentForm(vehicles) {
  const box = document.getElementById("incidentForm");
  box.innerHTML = `<div class="panel"><h3 style="margin-top:0">Report an incident</h3><form id="newIncidentForm">
    <div class="row" style="flex-wrap:wrap">
      <div><label class="small">Type</label><select name="kind"><option value="issue">🔧 Issue</option><option value="accident">💥 Accident</option></select></div>
      <div><label class="small">How serious</label><select name="severity"><option value="low">Low</option><option value="medium" selected>Medium</option><option value="high">High</option></select></div>
      <div><label class="small">Vehicle</label><select name="vehicle_id"><option value="">None</option>
        ${Object.entries(vehicles).map(([id, n]) => `<option value="${esc(id)}">${esc(n)}</option>`).join("")}</select></div>
      <div><label class="small">When</label><input type="datetime-local" name="happened_at" value="${new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().slice(0, 16)}"></div>
    </div>
    <label>Title</label><input name="title" required>
    <label>Details</label><textarea name="description" rows="3"></textarea>
    <label>Where</label><input name="location">
    <label>Photos (up to 6)</label><input type="file" name="photos" accept="image/jpeg,image/png" multiple>
    <p class="row"><button class="btn">Save</button><button class="ghost" type="button" id="cancelIncident">Cancel</button></p></form></div>`;
  document.getElementById("cancelIncident").onclick = () => (box.innerHTML = "");
  document.getElementById("newIncidentForm").onsubmit = async (e) => {
    e.preventDefault();
    const form = new FormData(e.target);
    const btn = e.target.querySelector("button"); btn.disabled = true; btn.textContent = "Saving…";
    try {
      const photos = [];
      for (const file of form.getAll("photos").filter((x) => x.size).slice(0, 6)) {
        const path = `${state.fleet.id}/${state.user.id}/${crypto.randomUUID()}.${file.type === "image/png" ? "png" : "jpg"}`;
        const { error } = await db.storage.from("fleet-files").upload(path, file, { contentType: file.type });
        if (error) throw error;
        photos.push(path);
      }
      const vid = form.get("vehicle_id") || null;
      const { data: v } = vid ? await db.from("vehicles").select("driver_id").eq("id", vid).maybeSingle() : { data: null };
      const { error } = await db.from("incidents").insert({
        fleet_id: state.fleet.id, vehicle_id: vid, reported_by: state.user.id, driver_id: v?.driver_id || null,
        kind: form.get("kind"), severity: form.get("severity"), title: form.get("title"), description: form.get("description"),
        location: form.get("location"), happened_at: new Date(form.get("happened_at")).toISOString(), photos,
      });
      if (error) throw error;
      route();
    } catch (err) { alert(err.message); btn.disabled = false; btn.textContent = "Save"; }
  };
}

function tripsTable(trips, vehicles, names) {
  if (!trips.length) return `<div class="panel"><p class="muted">No trips yet. They appear after each drive of 2 minutes or more.</p></div>`;
  return `<div class="panel"><table><tr><th>Start</th><th>Vehicle</th><th>Driver</th><th>Distance</th><th>Time</th><th>Score</th><th>Hard events</th><th>Fuel cost</th></tr>
    ${trips.map((t) => `<tr><td>${when(t.started_at)}</td><td>${esc(vehicles[t.vehicle_id] || "")}</td><td>${esc(names[t.driver_id] || "")}</td>
      <td>${km(t.km)}</td><td>${Math.round(t.minutes)} min</td><td><b>${t.score}</b></td><td>${t.harsh_accel + t.harsh_brake}</td>
      <td>${t.cost != null ? money(t.cost, t.currency) : "–"}</td></tr>`).join("")}</table></div>`;
}

function plansHtml(fleet) {
  return `<div class="plans">${state.plans.map((p) => `
    <div class="panel plan ${fleet?.plan === p.id ? "current" : ""}">
      <h3>${esc(p.name)}</h3>
      <div class="price">${Number(p.price_usd_month) ? "$" + esc(p.price_usd_month) : "Free"}<span class="muted small">${Number(p.price_usd_month) ? " / month" : ""}</span></div>
      <p class="muted">Up to ${p.vehicle_limit} vehicles</p>
      <p class="small">${esc(p.features)}</p>
      ${fleet?.plan === p.id ? `<span class="pill">Your plan</span>`
        : Number(p.price_usd_month) === 0 ? (fleet ? "" : `<a class="btn" href="#/login?new=1">Start free</a>`)
        : p.stripe_price_id ? `<button class="btn" data-plan="${esc(p.id)}">${fleet ? "Choose" : "Subscribe"}</button>`
        : `<button class="btn" data-demo="${esc(p.id)}">${fleet ? "Choose" : "Subscribe"}</button>`}
    </div>`).join("")}</div>`;
}

// Until real payments are switched on, paid plans go through a demo checkout that takes no money.
function demoCheckout(plan) {
  const box = document.createElement("div");
  box.className = "demo-overlay";
  box.innerHTML = `<div class="panel demo-pay">
      <div class="demo-card"><div class="small">CARLUME</div><h2>${esc(plan.name)}</h2>
        <div>Up to ${plan.vehicle_limit} vehicles</div><div class="price">$${esc(plan.price_usd_month)}<span class="small"> / month</span></div></div>
      <div class="msg">Demo payment: no card is asked for and no money is taken.</div>
      <p class="row"><button class="btn" id="demoPay">Pay $${esc(plan.price_usd_month)} (demo)</button>
        <button class="ghost" id="demoCancel">Cancel</button></p></div>`;
  document.body.appendChild(box);
  box.querySelector("#demoCancel").onclick = () => box.remove();
  box.querySelector("#demoPay").onclick = async (e) => {
    e.target.disabled = true; e.target.textContent = "Processing payment…";
    await new Promise((r) => setTimeout(r, 1500));
    box.querySelector(".demo-pay").innerHTML = `<div style="text-align:center;padding:20px">
      <div style="font-size:54px">✅</div><h2>Payment done (demo)</h2>
      <p class="muted">No money was taken. Your plan stays as it is until real payments are switched on; an admin can set the plan by hand.</p>
      <button class="btn" id="demoDone">Done</button></div>`;
    box.querySelector("#demoDone").onclick = () => { box.remove(); if (!state.user) location.hash = "#/login?new=1"; };
  };
}

function bindPlanButtons() {
  app.querySelectorAll("button[data-demo]").forEach((b) => (b.onclick = () => {
    const plan = state.plans.find((p) => p.id === b.dataset.demo);
    if (plan) demoCheckout(plan);
  }));
  app.querySelectorAll("button[data-plan]").forEach((b) => (b.onclick = async () => {
    if (!state.user) { location.hash = "#/login?new=1"; return; }
    if (!state.fleet) { location.hash = "#/start"; return; }
    b.disabled = true; b.textContent = "Opening checkout…";
    try { location.href = (await call("create-checkout", { fleet_id: state.fleet.id, plan_id: b.dataset.plan })).url; }
    catch (e) { alert(e.message); b.disabled = false; b.textContent = "Choose"; }
  }));
}

async function addVehicle() {
  const name = prompt("Vehicle name, for example Van 3");
  if (!name) return;
  const plate = prompt("Number plate (optional)") || "";
  const { data, error } = await db.from("vehicles").insert({ fleet_id: state.fleet.id, name, plate }).select().single();
  if (error) return alert(error.message);
  alert(`${data.name} added. Driver code: ${data.join_code}\n\nThe driver signs in to the Carlume iPhone app as a driver and enters this code.`);
  route();
}

// ---------------------------------------------------------------- router
async function route() {
  const raw = (location.hash || "#/").slice(1);
  const [path, query] = raw.split("?");
  const q = new URLSearchParams(query || "");
  const parts = path.split("/").filter(Boolean);
  const key = "/" + (parts[0] || "");
  drawNav();
  const page = pages[key] || pages["/"];
  app.innerHTML = `<p class="muted">Loading…</p>`;
  try { await page(q, parts[1]); } catch (e) { app.innerHTML = msg(e.message); }
  drawNav();
}

db.auth.onAuthStateChange(async (event) => {
  if (event === "SIGNED_IN" || event === "SIGNED_OUT") { await loadMe(); drawNav(); }
});
window.addEventListener("hashchange", route);
setInterval(() => { if (["#/dashboard", "#/alerts", "#/checks"].some((h) => (location.hash || "").startsWith(h))) route(); }, 30000);
await loadMe();
route();
