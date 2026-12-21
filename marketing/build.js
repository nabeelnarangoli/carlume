const pptxgen = require("pptxgenjs");
const React = require("react");
const ReactDOMServer = require("react-dom/server");
const sharp = require("sharp");
const fa = require("react-icons/fa6");
const { applyTheme } = require("/root/.claude/skills/synced/8479b9a3-907b-4b79-9db8-0403e3426f22_a3b89488-b6ed-4f4a-81d0-f071b604f86c/pptx/scripts/apply_theme.js");

const THEME = {
  name: "Carlume",
  headFontFace: "Arial",
  bodyFontFace: "Calibri",
  colors: {
    dk1: "0B1530", lt1: "FFFFFF", dk2: "16264D", lt2: "A9B8D6",
    accent1: "3AD4FF", accent2: "30D158", accent3: "FF9F0A", accent4: "FF453A", accent5: "5E5CE6", accent6: "64D2FF",
    hlink: "3AD4FF", folHlink: "A9B8D6",
  },
};
const HEX = THEME.colors;

const PHONE_RATIO = 560 / 1203;

async function icon(name, color = "#FFFFFF", size = 256) {
  const svg = ReactDOMServer.renderToStaticMarkup(React.createElement(fa[name], { color, size: String(size) }));
  const buf = await sharp(Buffer.from(svg)).png().toBuffer();
  return "image/png;base64," + buf.toString("base64");
}

(async () => {
  const pres = new pptxgen();
  pres.layout = "LAYOUT_WIDE"; // 13.333 x 7.5
  pres.title = "Carlume: fleet health, daily checks and records";
  pres.subject = "Carlume product overview";
  pres.theme = { headFontFace: THEME.headFontFace, bodyFontFace: THEME.bodyFontFace };
  const C = pres.SchemeColor;

  // ---- Layouts
  pres.defineSlideMaster({
    title: "Cover",
    background: { path: "bg-glow.png" },
    objects: [
      { placeholder: { options: { name: "title", type: "title", x: 0.8, y: 2.35, w: 7.4, h: 1.3, fontSize: 60, bold: true, color: C.background1, valign: "middle", align: "left", margin: 0 }, text: "" } },
      { placeholder: { options: { name: "body", type: "body", x: 0.8, y: 3.7, w: 7.0, h: 1.4, fontSize: 22, color: C.background2, valign: "top", align: "left", margin: 0 }, text: "" } },
    ],
  });
  pres.defineSlideMaster({
    title: "Content",
    background: { color: C.text1 },
    objects: [
      { placeholder: { options: { name: "title", type: "title", x: 0.6, y: 0.45, w: 12.1, h: 0.85, fontSize: 34, bold: true, color: C.background1, valign: "middle", align: "left", margin: 0 }, text: "" } },
      { text: { text: "Carlume", options: { x: 0.6, y: 6.95, w: 3, h: 0.3, fontSize: 10, color: C.background2, margin: 0 } } },
    ],
    slideNumber: { x: 12.2, y: 6.95, w: 0.5, h: 0.3, fontSize: 10, color: C.background2, align: "right" },
  });
  pres.defineSlideMaster({
    title: "Feature",
    background: { color: C.text1 },
    objects: [
      { placeholder: { options: { name: "title", type: "title", x: 0.6, y: 0.45, w: 7.9, h: 0.85, fontSize: 34, bold: true, color: C.background1, valign: "middle", align: "left", margin: 0 }, text: "" } },
      { placeholder: { options: { name: "body", type: "body", x: 0.6, y: 1.3, w: 7.6, h: 0.6, fontSize: 18, color: C.accent1, valign: "top", align: "left", margin: 0 }, text: "" } },
      { text: { text: "Carlume", options: { x: 0.6, y: 6.95, w: 3, h: 0.3, fontSize: 10, color: C.background2, margin: 0 } } },
    ],
    slideNumber: { x: 12.2, y: 6.95, w: 0.5, h: 0.3, fontSize: 10, color: C.background2, align: "right" },
  });

  const card = (slide, x, y, w, h, name) =>
    slide.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y, w, h, rectRadius: 0.15, fill: { color: C.text2 }, line: { color: C.text2 }, objectName: name });

  const circleIcon = async (slide, x, y, d, iconName, fillColor, name) => {
    slide.addShape(pres.shapes.OVAL, { x, y, w: d, h: d, fill: { color: fillColor }, line: { color: fillColor }, objectName: name + " circle" });
    const pad = d * 0.26;
    slide.addImage({ data: await icon(iconName), x: x + pad, y: y + pad, w: d - 2 * pad, h: d - 2 * pad, altText: name, objectName: name + " icon" });
  };

  const phone = (slide, file, x, y, h, alt) =>
    slide.addImage({ path: file, x, y, h, w: h * PHONE_RATIO, altText: alt, objectName: "Phone screen" });

  // Feature rows: icon in a coloured circle, bold header, one line below.
  const featureRows = async (slide, rows, top = 2.2, gap = 1.12) => {
    for (let i = 0; i < rows.length; i++) {
      const [ic, color, head, text] = rows[i];
      const y = top + i * gap;
      await circleIcon(slide, 0.6, y, 0.62, ic, color, head);
      slide.addText([
        { text: head, options: { bold: true, fontSize: 18, color: C.background1, breakLine: true } },
        { text, options: { fontSize: 15, color: C.background2 } },
      ], { x: 1.45, y: y - 0.06, w: 6.9, h: 0.98, valign: "top", margin: 0, isTextBox: true, objectName: head });
    }
  };

  // ================================================================ 1. Cover
  pres.addSection({ title: "Introduction" });
  let s = pres.addSlide({ masterName: "Cover", sectionTitle: "Introduction" });
  s.addImage({ path: "icon.png", x: 0.8, y: 1.15, w: 1.0, h: 1.0, altText: "Carlume app icon", objectName: "App icon" });
  s.addText("Carlume", { placeholder: "title" });
  s.addText("Every vehicle's health, live. Every driver's day, on record.", { placeholder: "body" });
  s.addText("Fleet health  ·  Daily checks  ·  Incidents  ·  Documents  ·  Attendance", {
    x: 0.8, y: 5.35, w: 7.4, h: 0.4, fontSize: 14, color: C.accent1, margin: 0, isTextBox: true, objectName: "Feature line" });
  phone(s, "phone-live.png", 8.9, 0.45, 6.6, "Carlume live dashboard on iPhone");
  s.addNotes("Carlume turns a small plug-in reader and the driver's iPhone into a live link between every vehicle and the fleet manager.");

  // ================================================================ 2. Problems
  s = pres.addSlide({ masterName: "Content", sectionTitle: "Introduction" });
  s.addText("Running a fleet shouldn't mean finding out too late", { placeholder: "title" });
  const problems = [
    ["FaTemperatureHigh", C.accent4, "Breakdowns arrive without warning", "A warning light gets ignored until the van stops on the road."],
    ["FaClipboardCheck", C.accent3, "Paper checklists go missing", "Walk-round checks are skipped, lost or filled in after the fact."],
    ["FaCarBurst", C.accent5, "Accidents with half the details", "No photos, no plate number, no police report when the claim starts."],
    ["FaIdCard", C.accent1, "Licences and insurance lapse", "An expired licence or policy is found during a stop or a claim."],
  ];
  for (let i = 0; i < 4; i++) {
    const x = 0.6 + (i % 2) * 6.15, y = 1.9 + Math.floor(i / 2) * 2.35;
    card(s, x, y, 5.95, 2.05, problems[i][2] + " card");
    await circleIcon(s, x + 0.4, y + 0.4, 0.85, problems[i][0], problems[i][1], problems[i][2]);
    s.addText([
      { text: problems[i][2], options: { bold: true, fontSize: 21, color: C.background1, breakLine: true } },
      { text: problems[i][3], options: { fontSize: 16, color: C.background2 } },
    ], { x: x + 1.5, y: y + 0.35, w: 4.15, h: 1.45, valign: "top", margin: 0, isTextBox: true, paraSpaceAfter: 6, objectName: problems[i][2] + " text" });
  }

  // ================================================================ 3. How it works
  s = pres.addSlide({ masterName: "Content", sectionTitle: "Introduction" });
  s.addText("Up and running in three steps", { placeholder: "title" });
  const steps = [
    ["FaPlug", "1", "Plug in a reader", "A standard OBD-II reader (Bluetooth or Wi-Fi) goes into the port under the dashboard. No wiring, no garage visit."],
    ["FaMobileScreen", "2", "Driver signs in", "The driver opens Carlume on iPhone with the login the manager made. The vehicle is already linked."],
    ["FaLaptop", "3", "Manager sees it all", "Every vehicle, check, incident and document in the manager app and the web portal, live."],
  ];
  for (let i = 0; i < 3; i++) {
    const x = 0.6 + i * 4.1;
    card(s, x, 1.85, 3.85, 4.3, steps[i][2] + " card");
    await circleIcon(s, x + 0.4, 2.25, 1.0, steps[i][0], C.accent1, steps[i][2]);
    s.addText(steps[i][1], { x: x + 2.75, y: 2.15, w: 0.8, h: 1.0, fontSize: 54, bold: true, color: C.background2, align: "right", margin: 0, isTextBox: true, objectName: "Step " + steps[i][1] });
    s.addText([
      { text: steps[i][2], options: { bold: true, fontSize: 22, color: C.background1, breakLine: true } },
      { text: steps[i][3], options: { fontSize: 16, color: C.background2 } },
    ], { x: x + 0.4, y: 3.55, w: 3.1, h: 2.4, valign: "top", margin: 0, isTextBox: true, paraSpaceAfter: 8, objectName: steps[i][2] + " text" });
  }

  // ================================================================ 4. Live health
  pres.addSection({ title: "For every vehicle" });
  s = pres.addSlide({ masterName: "Feature", sectionTitle: "For every vehicle" });
  s.addText("Live health for every vehicle", { placeholder: "title" });
  s.addText("Problems spotted early, while they are still cheap", { placeholder: "body" });
  await featureRows(s, [
    ["FaTemperatureHigh", C.accent4, "Early warnings", "Overheating, a weak battery or a failing alternator flagged before a breakdown."],
    ["FaGaugeHigh", C.accent1, "Every sensor, every second", "Speed, engine load, temperatures, fuel and battery from the car's own computer."],
    ["FaScrewdriverWrench", C.accent2, "Service on time", "Reminders by kilometres, by date or by engine hours, for each vehicle."],
    ["FaBatteryThreeQuarters", C.accent3, "Battery health", "Starting voltage tracked over weeks, so a tired battery is replaced before it fails."],
  ]);
  phone(s, "phone-live.png", 9.0, 0.45, 6.6, "Live dashboard with dials, service and coolant");

  // ================================================================ 5. Fault codes
  s = pres.addSlide({ masterName: "Feature", sectionTitle: "For every vehicle" });
  s.addText("Fault codes in plain words", { placeholder: "title" });
  s.addText("Drivers and managers know what to do, not just what broke", { placeholder: "body" });
  await featureRows(s, [
    ["FaTriangleExclamation", C.accent3, "What it means", "Each code explained in everyday language, with the part of the car it affects."],
    ["FaCircleCheck", C.accent2, "Can we keep driving?", "A clear verdict: carry on, book a garage soon, or stop now."],
    ["FaCoins", C.accent1, "Rough repair cost", "An estimate in the local currency, so there are no surprises at the garage."],
    ["FaFilePdf", C.accent5, "Report for the mechanic", "One tap makes a PDF with the codes, readings and history to share."],
  ]);
  phone(s, "phone-codes.png", 9.0, 0.45, 6.6, "Fault code screen with verdict and cost");

  // ================================================================ 6. Daily checks
  pres.addSection({ title: "For drivers" });
  s = pres.addSlide({ masterName: "Feature", sectionTitle: "For drivers" });
  s.addText("Daily check-in and check-out", { placeholder: "title" });
  s.addText("A walk-round check every driver can finish in two minutes", { placeholder: "body" });
  await featureRows(s, [
    ["FaClipboardCheck", C.accent3, "Start and end of every day", "Tyres, lights, body, glass, leaks, brakes, belts, safety kit and papers, each with an icon."],
    ["FaCamera", C.accent4, "Problems never slip through", "Any item marked Problem needs a short note and goes to the manager straight away."],
    ["FaGaugeHigh", C.accent1, "Readings fill themselves", "Odometer, fuel, battery and fault codes come from the car, not from guesswork."],
    ["FaBell", C.accent2, "Reminders built in", "A nudge if the engine starts with no check-in, and another to check out at day's end."],
  ]);
  phone(s, "phone-checkin.png", 9.0, 0.45, 6.6, "Start of day check-in form");

  // ================================================================ 7. Incidents
  s = pres.addSlide({ masterName: "Feature", sectionTitle: "For drivers" });
  s.addText("Incidents and accidents, on record", { placeholder: "title" });
  s.addText("Everything an insurer asks for, captured at the scene", { placeholder: "body" });
  await featureRows(s, [
    ["FaCarBurst", C.accent4, "Report in under a minute", "Issue or accident, how serious, when and where, from the driver's phone."],
    ["FaCamera", C.accent3, "Photos and the other party", "Up to six photos, the other vehicle's plate and the police report number."],
    ["FaUserCheck", C.accent2, "Followed through to the end", "Managers mark each case Open, Being handled or Resolved, with a note the driver sees."],
    ["FaFileLines", C.accent1, "A complete history", "Every incident per vehicle and driver, ready for claims, audits and reviews."],
  ]);
  phone(s, "phone-incident.png", 9.0, 0.45, 6.6, "Accident report form with photos");

  // ================================================================ 8. Documents
  s = pres.addSlide({ masterName: "Feature", sectionTitle: "For drivers" });
  s.addText("Documents and renewals", { placeholder: "title" });
  s.addText("No more expired licences, visas or insurance", { placeholder: "body" });
  await featureRows(s, [
    ["FaIdCard", C.accent1, "Drivers' papers", "Licence, national ID, passport, visa and permits, with numbers, dates and a copy."],
    ["FaFileContract", C.accent5, "Vehicle papers", "Registration, insurance and inspection for every vehicle, with a photo or PDF."],
    ["FaHourglassHalf", C.accent3, "Reminders before expiry", "Choose 1 week to 3 months ahead; phones remind again on the expiry day."],
    ["FaCalendarCheck", C.accent2, "Add as many as you need", "The + button adds any document, for drivers and managers alike."],
  ]);
  phone(s, "phone-docs.png", 9.0, 0.45, 6.6, "Documents screen with expiry status");

  // ================================================================ 9. Manager view
  pres.addSection({ title: "For managers" });
  s = pres.addSlide({ masterName: "Feature", sectionTitle: "For managers" });
  s.addText("One view of the whole fleet", { placeholder: "title" });
  s.addText("In the manager app and the web portal", { placeholder: "body" });
  await featureRows(s, [
    ["FaCarSide", C.accent1, "Every vehicle at a glance", "Status, driver, battery, fuel, odometer, fault codes and today's check, updated live."],
    ["FaUsers", C.accent2, "Drivers made in seconds", "Create a login, pick the vehicle, send it. Change vehicles or reset passwords anytime."],
    ["FaBell", C.accent4, "Alerts that matter", "Warnings, failed checks and accidents arrive as they happen, not at month end."],
    ["FaRoute", C.accent3, "Trips and driving scores", "Distance, time, hard braking, idling and fuel cost for every trip."],
  ]);
  phone(s, "phone-fleet.png", 9.0, 0.45, 6.6, "Manager vehicle board");

  // ================================================================ 10. Reports
  s = pres.addSlide({ masterName: "Content", sectionTitle: "For managers" });
  s.addText("Reports your team will actually use", { placeholder: "title" });
  s.addText("Driver attendance, built from check-ins and check-outs", {
    x: 0.6, y: 1.35, w: 7, h: 0.45, fontSize: 18, color: C.accent1, margin: 0, isTextBox: true, objectName: "Table heading" });
  const hdr = (t) => ({ text: t, options: { bold: true, color: C.background1, fill: { color: C.text2 } } });
  const cell = (t, color) => ({ text: t, options: { color: color || C.background1 } });
  s.addTable([
    [hdr("Driver"), hdr("Days worked"), hdr("Total time"), hdr("Average day"), hdr("Usual start"), hdr("Missing check")],
    [cell("Ahmed"), cell("22"), cell("198 h 40 min"), cell("9 h 01 min"), cell("07:40"), cell("0")],
    [cell("Ravi"), cell("21"), cell("186 h 15 min"), cell("8 h 52 min"), cell("07:15"), cell("1", C.accent3)],
    [cell("Joseph"), cell("20"), cell("181 h 05 min"), cell("9 h 03 min"), cell("06:55"), cell("0")],
    [cell("Sara"), cell("22"), cell("190 h 30 min"), cell("8 h 40 min"), cell("08:05"), cell("2", C.accent3)],
  ], {
    x: 0.6, y: 1.95, w: 7.6, colW: [1.3, 1.25, 1.45, 1.35, 1.1, 1.15], fontSize: 13, fontFace: "Calibri",
    border: { type: "solid", pt: 0.75, color: HEX.dk2 }, fill: { color: HEX.dk1 }, rowH: 0.48, valign: "middle", objectName: "Sample attendance table",
  });
  s.addText("Sample figures for illustration.", { x: 0.6, y: 4.5, w: 7.6, h: 0.3, fontSize: 11, italic: true, color: C.background2, margin: 0, isTextBox: true, objectName: "Sample note" });
  const reports = [
    ["FaUserClock", C.accent1, "Attendance", "Days, hours, start times and missed checks per driver"],
    ["FaRoute", C.accent3, "Trips", "Distance, driving score and fuel cost"],
    ["FaCarBurst", C.accent4, "Incidents", "Every issue and accident with photos"],
    ["FaFileExcel", C.accent2, "Spreadsheet export", "Download any report for payroll or accounts"],
  ];
  for (let i = 0; i < 4; i++) {
    const y = 1.35 + i * 1.33;
    card(s, 8.75, y, 3.95, 1.15, reports[i][2] + " card");
    await circleIcon(s, 8.95, y + 0.25, 0.65, reports[i][0], reports[i][1], reports[i][2]);
    s.addText([
      { text: reports[i][2], options: { bold: true, fontSize: 16, color: C.background1, breakLine: true } },
      { text: reports[i][3], options: { fontSize: 12, color: C.background2 } },
    ], { x: 9.8, y: y + 0.15, w: 2.75, h: 0.9, valign: "middle", margin: 0, isTextBox: true, objectName: reports[i][2] + " text" });
  }
  s.addText([
    { text: "Daily checks  ·  Alerts history  ·  Service due list  ·  Documents needing renewal", options: { color: C.background2 } },
  ], { x: 0.6, y: 5.1, w: 7.6, h: 0.9, fontSize: 14, margin: 0, isTextBox: true, objectName: "More reports" });

  // ================================================================ 11. Trust
  pres.addSection({ title: "Trust and plans" });
  s = pres.addSlide({ masterName: "Content", sectionTitle: "Trust and plans" });
  s.addText("Safe for your vehicles, private for your people", { placeholder: "title" });
  const trust = [
    ["FaLock", C.accent2, "Read-only, always", "Carlume only reads from the car. It never clears codes or changes a setting, on any plan."],
    ["FaLocationPinLock", C.accent1, "No location tracking", "Drivers' phones send vehicle health, checks and trips. Never where they are."],
    ["FaShieldHalved", C.accent5, "Your data stays yours", "Each company sees only its own vehicles, drivers and records."],
    ["FaEarthAsia", C.accent3, "Ready for your country", "Units, currency and emergency numbers for more than 50 countries."],
  ];
  for (let i = 0; i < 4; i++) {
    const x = 0.6 + i * 3.08;
    card(s, x, 1.85, 2.88, 4.1, trust[i][2] + " card");
    await circleIcon(s, x + 0.35, 2.25, 0.95, trust[i][0], trust[i][1], trust[i][2]);
    s.addText([
      { text: trust[i][2], options: { bold: true, fontSize: 19, color: C.background1, breakLine: true } },
      { text: trust[i][3], options: { fontSize: 16, color: C.background2 } },
    ], { x: x + 0.35, y: 3.45, w: 2.25, h: 2.35, valign: "top", margin: 0, isTextBox: true, paraSpaceAfter: 8, objectName: trust[i][2] + " text" });
  }

  // ================================================================ 12. Plans
  s = pres.addSlide({ masterName: "Content", sectionTitle: "Trust and plans" });
  s.addText("Simple plans that grow with your fleet", { placeholder: "title" });
  const plans = [
    ["Free", "$0", "Up to 2 vehicles", ["Live health and alerts", "Daily checks and incidents", "Documents and reminders"], false],
    ["Fleet 10", "$29", "Up to 10 vehicles", ["Everything in Free", "Attendance and trip reports", "Spreadsheet exports"], true],
    ["Fleet 50", "$99", "Up to 50 vehicles", ["Everything in Fleet 10", "Priority support", "Room to grow to 50 vehicles"], false],
  ];
  for (let i = 0; i < 3; i++) {
    const [name, price, cars, items, pick] = plans[i];
    const x = 0.85 + i * 4.0;
    s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y: 1.9, w: 3.65, h: 4.4, rectRadius: 0.15,
      fill: { color: C.text2 }, line: { color: pick ? C.accent1 : C.text2, width: pick ? 2.5 : 1 }, objectName: name + " plan card" });
    if (pick) s.addText("Most popular", { x: x + 1.025, y: 1.72, w: 1.6, h: 0.36, fontSize: 12, bold: true, color: C.text1,
      fill: { color: C.accent1 }, align: "center", valign: "middle", margin: 0, isTextBox: true, objectName: "Most popular badge" });
    s.addText(name, { x: x + 0.35, y: 2.25, w: 3.0, h: 0.5, fontSize: 22, bold: true, color: C.background1, margin: 0, isTextBox: true, objectName: name + " name" });
    s.addText([
      { text: price, options: { fontSize: 48, bold: true, color: pick ? C.accent1 : C.background1 } },
      { text: " / month", options: { fontSize: 16, color: C.background2 } },
    ], { x: x + 0.35, y: 2.8, w: 3.0, h: 0.85, margin: 0, valign: "middle", isTextBox: true, objectName: name + " price" });
    s.addText(cars, { x: x + 0.35, y: 3.7, w: 3.0, h: 0.4, fontSize: 16, bold: true, color: C.accent2, margin: 0, isTextBox: true, objectName: name + " vehicles" });
    s.addText(items.map((t, k) => ({ text: t, options: { bullet: true, breakLine: k < items.length - 1 } })), {
      x: x + 0.35, y: 4.25, w: 3.0, h: 1.85, fontSize: 16, color: C.background2, valign: "top", margin: 0, paraSpaceAfter: 8, isTextBox: true, objectName: name + " features" });
  }
  s.addText("Prices in US dollars per month. Start free, upgrade any time, cancel any time.", {
    x: 0.85, y: 6.45, w: 11.6, h: 0.3, fontSize: 12, color: C.background2, margin: 0, isTextBox: true, objectName: "Price note" });

  // ================================================================ 13. Close
  s = pres.addSlide({ masterName: "Cover", sectionTitle: "Trust and plans" });
  s.addImage({ path: "icon.png", x: 0.8, y: 1.15, w: 1.0, h: 1.0, altText: "Carlume app icon", objectName: "App icon" });
  s.addText("Start free today", { placeholder: "title" });
  s.addText("Two vehicles free, no card needed. Add your vehicles and drivers in minutes and see your fleet live by tomorrow.", { placeholder: "body" });
  const close = [["FaPlug", "Plug in"], ["FaUsers", "Add drivers"], ["FaChartLine", "See it live"]];
  for (let i = 0; i < 3; i++) {
    const x = 0.8 + i * 2.35;
    await circleIcon(s, x, 5.35, 0.6, close[i][0], C.accent1, close[i][1]);
    s.addText(close[i][1], { x: x + 0.72, y: 5.35, w: 1.5, h: 0.6, fontSize: 15, bold: true, color: C.background1, valign: "middle", margin: 0, isTextBox: true, objectName: close[i][1] + " label" });
  }
  phone(s, "phone-fleet.png", 8.9, 0.45, 6.6, "Manager vehicle board");

  await pres.writeFile({ fileName: "Carlume-Product-Overview.pptx" });
  await applyTheme("Carlume-Product-Overview.pptx", THEME);
  console.log("written");
})();
