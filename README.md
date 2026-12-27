# Carlume — iPhone app

Carlume is a native iPhone app, first built for the 2019 GMC Acadia (GCC). It connects straight to an OBD
reader (your Konnwei KW906, or any ELM327-type Bluetooth LE or Wi-Fi reader), reads the
car, and alerts you the moment something looks wrong. No Raspberry Pi, no server, no
internet needed.

**What it does**
- **New fault code** (stored, pending or permanent) or the **check engine light**
  coming on: an iPhone notification with what it means in plain words, how serious it
  is (high / medium / low) and what to do next.
- **Early warnings before a code sets**, from live data, aimed at thermostat and
  coolant trouble: coolant high (108 °C warning, 115 °C "pull over"), slow warm-up,
  cooling down while driving, temperature swings, fast rise, sudden drop (possible low
  coolant), battery not charging, battery low, voltage too high, plus big fuel trims,
  high RPM and transmission fluid temperature.
- **Works in the background.** Lock the phone or use other apps; it keeps reading and
  notifies you. When you start the car, it reconnects to the reader by itself.
- **Animated live dashboard**, one card per part of the car:
  - RPM and speed dials with moving needles (RPM red zone from 5,500)
  - coolant thermometer with moving liquid that changes colour (blue warming up, green
    normal, orange hot, red overheating), with bubbles when hot and a pulse when overheating
  - battery that fills with voltage and shows a pulsing bolt while the alternator charges
  - fuel tank with sloshing fuel, engine load and throttle bars, an air-flow fan that spins
    faster as you accelerate, fuel-mixture bars, and other temperatures
  - pulsing warning banners, a pulsing check-engine icon, and a radar while it looks for
    the reader. Turning on Reduce Motion in iPhone Settings stops the continuous motion.
- **All data tab:** every standard OBD-II value (about 90, SAE J1979 mode 01), each with
  an icon, plain name and unit, grouped as Engine, Fuel & air, Temperatures, Electrical,
  Driving, Emissions & oxygen sensors, and Diagnostic status. When the reader connects,
  the app asks the car which values it supports (01 00 up to 01 C0), reads only those,
  and lists the rest under "Not available on this car". Also shows the **VIN**, engine
  computer name and calibration ID (mode 09).
- **3D car tab:** a 3D model of the vehicle you can turn, pinch to zoom and tap. The
  body is see-through (X-ray) so you can see the engine, cooling, air intake, fuel tank,
  exhaust with catalyst and O2 sensors, transmission and drivetrain, battery, computers,
  wheels and brakes. Each part is coloured by what the reader sees: **green** working
  (its live values arrive), **orange** watch (pending code or warning), **red** fault
  (stored code or danger warning, pulses, with a marker above it), **grey** no data yet.
  Wheels spin with road speed, the engine shakes and its pistons move with RPM, the
  radiator fan speeds up when the coolant is hot, and the exhaust puffs. Tap a part (on
  the model or in the list) for its codes, warnings, live values and what to do.
  - **Vehicle:** the model is built from the vehicle profile: body type (SUV, sedan,
    hatchback, pickup, van), number of cylinders and drive (FWD, RWD, AWD). Set it in
    **3D car > Vehicle**, by hand or from the **VIN**: the app reads the VIN from the car,
    checks it offline (maker and model year), and, only when you tap **Look up online**,
    asks NHTSA's free vPIC database for model, body, cylinders and drive. Only the VIN is
    sent. NHTSA covers US-market cars; GCC GM cars usually decode, but some fields can
    come back empty, so you can always pick by hand.
  - It's a general model drawn from shapes, not an exact copy of your car's body.
- **Pauses when the engine is off.** After a minute with RPM 0 (or no answer from the
  engine computer) and the battery not charging (under 13.2 V), the app stops asking the
  car for data, so its computers can go to sleep and the battery isn't drained. The Live
  tab shows "Engine off, paused" with **Check now** and **Read anyway (5 min)**. While
  paused it only reads the voltage at the OBD socket every 30 seconds (ATRV, measured by
  the reader itself, nothing goes out on the car's network) and starts reading again
  when the voltage rises to 13.2 V or jumps by 0.5 V (engine started). It warns you if
  the battery drops below 12.0 V while parked. If the car doesn't answer at all when the
  reader connects, it waits the same way instead of asking every 5 seconds. Switch it
  off in Settings > Engine off. In Demo mode the pretend engine switches off from about
  2 to 3.5 minutes so you can watch it pause and resume.
- **Demo mode** is kept apart from your car: turning it off clears every demo value,
  code, warning and alert; demo codes are never saved as "already seen", and demo values
  aren't written to the CSV logs.
- **Settings** is now the gear button at the top of the Live tab (iPhone shows only five
  tabs at the bottom).
- **Your vehicle:** Settings > **Create your vehicle**: give it a name (e.g. "My Acadia"),
  set make, model, body, cylinders and drive by hand or from the VIN, and optionally the
  fuel tank size. The Live tab then shows the name at the top with small **battery** and
  **fuel** readouts next to it (fuel also in litres if you entered the tank size), and the
  big Battery and Fuel cards are switched off to save space.
- **Arrange the Live tab:** hold any card and drag it onto another to swap places, or tap
  **Arrange** (top left) to drag cards into order and switch them on or off. The order
  is saved and also used when the phone is turned sideways.
- **Freeze frame** on the Codes tab: what the engine was doing when a code was stored.
- **Fault code list, alert history, CSV logs** (Files app).

**Readers it works with**
- **Bluetooth Low Energy** OBD readers of the ELM327 type, any brand (KW906, Vgate
  iCar Pro BLE, OBDLink CX, Veepeak BLE and similar). The app finds the reader's data
  channel itself.
- **Wi-Fi** ELM327 readers: choose Wi-Fi in Settings, join the reader's Wi-Fi in iPhone
  Settings, and keep the default address 192.168.0.10, port 35000 (or what the reader's
  manual says). iOS doesn't keep Wi-Fi connections running in the background, so with a
  Wi-Fi reader the app watches the car only while it's open.
- **Not possible:** readers that only use **Classic Bluetooth** (you pair them in iPhone
  Settings with a PIN like 1234, often sold as "Android only"). Apple doesn't let iPhone
  apps use those unless the reader is Apple-certified (MFi).

**Strictly read-only.** Every command goes through `ReadOnlyGuard.swift`, which only lets
read requests out (01, 02, 03, 07, 09, 0A, 22 and the reader's own settings). Clearing
codes (04) and every write, control or programming command is blocked in the code. The
app has no button to clear codes.

**What OBD can't see.** Coolant *level* isn't a standard OBD value, so the app only sees
the effect of low coolant on temperature: keep checking the reservoir. Leaks, belts,
hoses, oil level, tyres and brakes aren't visible. Airbag and many ABS/body codes need a
GM-level scan tool. **Raw CAN data** (doors, steering angle, seat belts, tyre pressures
and similar) travels on the car's other networks in GM's own format; ELM327-type
readers can't read it reliably, so the app doesn't show it or make it up. The app warns
you; a mechanic confirms the cause.

## What you need

- Your **Mac** with **Xcode 16 or newer** (free, Mac App Store).
- Your **iPhone** on iOS 17 or newer, and its USB cable.
- Your **Apple ID**. With a free Apple ID the app works for 7 days, then you connect the
  phone and press Run in Xcode again to renew it. With Apple's paid Developer Program
  it lasts a year.
- The KW906 you already have.


## Worldwide: Region

Settings > Region sets the country (51 countries plus "Other"). It decides:
- the currency for repair costs and trip fuel costs (fuel price per litre is typed there),
- km or miles and °C or °F (each can be switched on its own),
- the climate the warnings allow for (cold countries get 10 more minutes to warm up and a
  little lower battery voltages; hot countries get battery advice that allows for heat),
- which inspection the app checks you for (MOT, smog check, TÜV, NCT and so on),
- the emergency number shown with a "Stop now" verdict.
The app keeps everything in km and °C inside; only what you see changes. Dates and numbers
follow the iPhone's own settings. The app's text is English only for now; translating it is
a separate job.

## Diagnosis features
- **Safe to drive?** Every fault code gets a verdict: Drive on, Book a garage, Garage
  today or Stop now, and a rough repair cost range in your currency. Ranges come from typical
  US parts-and-labour prices scaled by a rough local price level; they're not quotes.
- **Report for mechanic:** Codes tab > document button. A PDF with the car, codes,
  verdicts, freeze frame, self-tests, live values, battery health and recent warnings.
- **Inspection check:** Codes > Checks. Reads the self-tests (readiness monitors) and the
  check engine light and compares them with what your country's test looks at.
- **Used-car check:** Codes > Checks. Distance, warm-ups and time since the codes were last
  cleared, plus incomplete self-tests: signs a seller cleared codes before a sale.
- **Safety recalls:** Codes > Checks. Looks up the make, model and year in the US NHTSA
  recall database (only those three go out). Other countries are told to also ask a dealer.
- **Fault black box:** when a new code or warning appears, the 60 seconds before it and 30
  after are saved as a file: Logs > Fault snapshots, and listed in the PDF.

## Learning this car
- **Early overheat warning:** after 3 drives the app knows how long this car takes to warm up
  from cold and how hot it normally runs. It warns when a warm-up takes 1.5 times as long as
  usual, or when the engine runs 6 °C hotter than usual for 3 minutes, before the fixed
  warning level. Settings > Learned about this car shows it and can start again after a repair.
- **Battery health:** each time the engine starts after 30 minutes or more parked, the app
  notes the resting voltage and then the charging voltage. Live > Battery health card grades it
  Good, Fair or Weak and warns at most once a week when it's weak.

## Trips, fuel and service history
- **Trips:** every drive of 2 minutes or more, with a driving score (hard acceleration, hard
  braking, idling, high revs), fuel used (from the car's fuel rate or its air flow) and the cost
  at your fuel price. Live > Trips card > all trips, with a 7-day summary and spreadsheet export.
- **Engine hours** are counted while the app is connected; services can also be due by hours.
- **Service history:** "I just had a service" saves an entry (with what was done); add past
  services with +; share the history as a spreadsheet for resale.

## Family alerts
Settings > Family alerts sends urgent warnings (or urgent and warnings) to a family member's
phone through ntfy, a free open-source push service. They install the free ntfy app and
subscribe to this car's channel, shared with "Invite a family member". Only the alert text is
sent. Anyone who knows the channel name can read it, so it's long and random; a business
version should use its own ntfy server (the Server field).

## Fleet mode and daily checks
Built, and off until you connect a server: see FLEET_MODE.md for the setup steps.
The app opens at a sign-in screen (Driver or Fleet manager); "Use without an account" keeps
everything working with no server. Drivers get a daily check-in and check-out list on the
Live screen. Managers see every vehicle in the app and in the web app (the `web` folder).
Payments use Stripe on the web and stay off until you add your own Stripe keys.

## Odometer and service reminder

The Live tab shows the odometer next to the battery and fuel, with the next service under it
and a thin bar that fills up towards it. Set it in Settings > Your vehicle > Odometer and service:
the odometer now, the last service (km and optionally the date), how often (10,000 km and 12 months
by default) and how early to warn (500 km). Tap "I just had a service" after each service.

- If the car reports its odometer (standard PID A6, on some 2019 and newer cars), it's read from the
  car. Not confirmed for the 2019 GCC Acadia. If it doesn't, type your dashboard reading once and the
  app adds the distance you drive with the app connected (worked out from the speed each second).
  Check it against the dashboard now and then.
- You get a notification once when the service is due soon and once when it's due. The date
  reminder is booked with iOS, so it arrives at 9 AM on the day even if the app isn't running.
- The Next service card on Live shows the distance or days left. Move or hide it with Arrange.

## The name Carlume

Everything is named Carlume: the Xcode project (`Carlume.xcodeproj`), the target, the
folder, the app on the Home Screen, alerts and the Live screen. The bundle ID stays
`app.acadiamonitor.k7q3x`, so the app on your phone keeps its saved vehicle, settings and
logs. Customers never see the bundle ID, and it can't be changed once the app is on the
App Store.

Moving from the old AcadiaMonitor project: close it, open `Carlume.xcodeproj` from this
folder, click the project > target **Carlume** > **Signing & Capabilities** > **All** >
Team: your team. Then press Run. You can delete the old AcadiaMonitor folder afterwards.

The App Store name, subtitle, keywords and description are ready to paste in
`AppStore/AppStoreListing.md`.

## Install, step by step

1. **Install Xcode** from the Mac App Store and open it once (let it install extras).
2. **Open the project:** unzip `acadia-iphone-app.zip` and double-click
   `Carlume.xcodeproj`.
3. **Sign in:** Xcode menu > Settings > Accounts > **+** > Apple ID.
4. **Set signing:** in the left panel click **Carlume** (blue icon) > target
   **Carlume** > **Signing & Capabilities** > **Team**: pick
   "Your Name (Personal Team)".
   If Xcode says the bundle identifier isn't available, change **Bundle Identifier** to
   something only you would use, e.g. `com.nabeel.acadiamonitor`.
5. **Try it on the Mac first:** at the top of Xcode choose an iPhone simulator, press
   **Run** (▶). In the app tap the **gear** on the Live tab > **Demo mode**. After about a minute
   you'll see fault codes, a thermostat warning and overheating alerts, and the 3D car
   tab shows the exhaust (P0420), engine (P0300) and fuel (P0171) parts in red. (The simulator has no
   Bluetooth, so demo mode is the only way to try it there.)
6. **Put it on your iPhone:**
   - Plug the iPhone into the Mac and tap **Trust** on the phone.
   - On the iPhone: Settings > Privacy & Security > **Developer Mode** > on, and restart.
   - In Xcode choose your iPhone at the top and press **Run**.
   - The first time, on the iPhone: Settings > General > VPN & Device Management >
     your Apple ID > **Trust**. Then open the app.
   - Allow **Bluetooth** and **Notifications** when asked.
7. **Connect the reader (in the car):**
   - Plug the KW906 in (under the dashboard, driver's side), ignition on, press its button.
   - **Close Car Scanner** or any other OBD app: the reader takes one connection at a time.
     Don't pair it in the iPhone's Bluetooth settings; the app connects directly.
   - In the app: gear on the Live tab > **Find my reader**, tap your reader (usually at the top,
     named something like KW906, OBD, OBDII or IOS-Vlink).
   - The Live tab fills in within a few seconds.
8. **Check alerts reach you:** gear on the Live tab > **Send a test notification**.

## Everyday use

- Leave the app running in the background. **Don't swipe it away** in the app switcher:
  iOS then stops it until you open it again.
- After the iPhone restarts, open the app once.
- When you start the car, it reconnects by itself and starts watching. While you're near
  the parked car with the reader switched on, the app keeps checking whether the car has
  started, which uses a little phone battery. If you park for several days, press the
  KW906's button to switch it off so it doesn't draw from the car battery.
- Optional: Settings > **Keep screen on while connected**, if the phone sits on a mount.
- Tune the coolant and battery limits in **Settings** after a week of normal driving.
  Your daily logs are in the app: Settings > Logs, or the Logs button on the Alerts tab. Open one to look inside, or share it to Save to Files, WhatsApp, Mail or AirDrop. Share all logs makes one zip file. They're also in the Files app > On My iPhone > Carlume > logs.
- Each problem is notified once, then not again for 30 minutes. A fault code is notified
  once when it first appears (remembered across restarts); if it clears and comes back,
  you're told again.

## Updating your copy in Xcode

If you already have the project on your Mac: unzip the new version, then copy its
`Carlume` folder (the one with the .swift files) over the `Carlume` folder in
your project and choose **Replace**. Keep your own `Carlume.xcodeproj` so your
signing team stays set. Xcode picks up new files by itself. Press **Run**.

## Share it with testers (TestFlight)

Needs a paid Apple Developer Program membership (US$99 a year). A free Apple ID can only
put the app on your own devices.

1. Join at developer.apple.com/programs (approval usually takes a day or two).
2. **App icon:** the project now has one (`Assets.xcassets`). If you kept your own
   `Carlume.xcodeproj`, check once: click the project > target **Carlume** >
   **General** > **App Icons and Launch Screen** > App Icon = **AppIcon**.
3. In Xcode: **Signing & Capabilities** > Team = your paid team. Give the app a bundle ID
   of your own if Xcode asks.
4. App Store Connect (appstoreconnect.apple.com) > **Apps** > **+** > **New App**, pick that
   bundle ID.
5. In Xcode choose **Any iOS Device (arm64)** at the top, then **Product > Archive** >
   **Distribute App** > **TestFlight & App Store** > Distribute.
6. App Store Connect > your app > **TestFlight**:
   - People on your team (up to 100): add them under Internal Testing. No review.
   - Anyone else: make an External group and turn on the **public link**. Apple reviews
     the first build, usually within a day. In the review notes say: "Read-only OBD
     reader app. Without a reader, open the gear on the Live tab and turn on Demo mode."
7. Testers install the free **TestFlight** app and open your link. Each build lasts 90
   days; to send a fix, raise the Build number (target > General) and archive again.

The app already tells Apple it uses no special encryption, so uploads skip that question.

## Not confirmed yet

- **The KW906's Bluetooth channels.** Konnwei doesn't publish them. The app tries the IDs
  cheap BLE readers usually use, then picks any channel that can send and receive. If
  the app says "Connected, but this doesn't look like an OBD reader", send me a
  screenshot of Settings and I'll adjust it.
- **Transmission fluid temperature** uses GM request `22 1940` to the transmission
  computer, common in apps like Torque, but not confirmed for the 2019 GCC Acadia. If the
  car doesn't answer it shows "not supported". You can switch it off in Settings.
- **Which values your Acadia reports.** The All data tab shows what the car actually
  answers; no car reports all ~90 standard values.
- **Resuming after the engine starts while the phone is locked.** iOS doesn't run an
  app's timers in the background, so a paused app checks again only when iOS wakes it:
  when the reader reconnects (many readers sleep when the car is off and wake when it
  starts) or when you open the app. Test this on the car; if it stays paused while you
  drive with the phone locked, switch the pause off in Settings and tell me.
- **GM voltage control.** The Acadia's alternator sometimes charges at only about
  12.8-13.0 V while driving. That can't pause the app (RPM is above 250 then), and on
  start-up GM charges at about 14 V, which the app looks for.
- **Wi-Fi readers** are untested here; the address and port vary by brand.
- **The 3D view uses SceneKit.** Apple stopped adding features to SceneKit in 2025 but
  it still works on current iOS and apps that use it keep working. If Apple ever removes
  it, the 3D tab would move to RealityKit.
- **The newest changes haven't been built on a Mac yet.** If Xcode shows a red error
  when you press Run, send me a screenshot and I'll fix it.

## If Xcode won't open the project

Older Xcode versions can't open this project format. Update Xcode, or: File > New >
Project > iOS App, name it `Carlume`, interface SwiftUI. Delete the two Swift files
it made, drag in everything from the `Carlume` folder (tick "Copy items if
needed"), then in the target:
- **Info** tab: add "Privacy - Bluetooth Always Usage Description" with a short reason.
- **Signing & Capabilities** > **+ Capability** > **Background Modes** > tick
  "Uses Bluetooth LE accessories".
- **Build Settings** > Info.plist File: `Carlume/Info.plist` (it also turns on
  showing the logs in the Files app).

## Files

```
Carlume/ReadOnlyGuard.swift   blocks anything that isn't a read
Carlume/BLELink.swift         Bluetooth connection, auto-reconnect, background
Carlume/ELM327.swift          sends commands to the reader, reads answers
Carlume/WiFiLink.swift        Wi-Fi reader connection (TCP)
Carlume/PIDCatalog.swift      every standard OBD-II value: name, unit, icon, formula
Carlume/OBD.swift             decodes live values, fault codes, freeze frame, VIN
Carlume/DTCCodes.swift        plain-language meanings, severity, next step
Carlume/Health.swift          early warnings (cooling, battery)
Carlume/MonitorEngine.swift   the reading loop, alerts, logs
Carlume/Notifier.swift        iPhone notifications
Carlume/DemoTransport.swift   pretend car for Demo mode
Carlume/VehicleProfile.swift  body/cylinders/drive, VIN check and NHTSA lookup
Carlume/CarSystems.swift      which part each code or warning belongs to
Carlume/Car3DScene.swift      builds and animates the 3D car (SceneKit)
Carlume/Views/                Live, 3D car, All data, Codes, Alerts and Settings screens
Carlume/Views/VehicleView.swift  the 3D car tab, part details, vehicle setup
Carlume/Views/DashboardLayout.swift  card order, Arrange screen, battery/fuel readouts
Carlume/Views/Visuals.swift   the animated gauges, thermometer, battery, tank, fan
Carlume/Views/LogsView.swift  Logs screen: open, save and share log files, zip all
Carlume/Checklist.swift       daily check-in and check-out: items, today's shift, upload
Carlume/Views/ChecklistViews.swift  the check form, shift card, past checks
Carlume/Backend/              server sign-in, driver/manager accounts, status upload
Carlume/Views/Fleet/          sign-in screen, vehicle code, manager screens
supabase/schema.sql           database tables and access rules (run once)
supabase/functions/           payment functions (checkout, billing portal, webhook)
web/                          web app for managers and admin (static files)
```

## CarPlay

Carlume shows three tabs on the car's screen: **Live** (status, coolant, battery, fuel, speed, engine speed, check engine light, fault codes, service), **Codes** and **Alerts**, with a pop-up when an urgent warning starts. It only shows what the phone already reads and never sends anything to the car.

- Code: `Carlume/CarPlaySceneDelegate.swift`, scene setup in `Carlume/Info.plist`.
- **Simulator:** the iOS Simulator build signs with `CarPlaySimulator.entitlements`. Run the app in an iPhone simulator, then choose I/O > External Displays > CarPlay.
- **Real car:** Apple has to grant the CarPlay driving task entitlement first (request it at developer.apple.com/contact/carplay with a paid Apple Developer account). Once granted, set `CODE_SIGN_ENTITLEMENTS` for all builds to a file with `com.apple.developer.carplay-driving-task` and make sure the provisioning profile includes it.

## Driver safety and fleet rules

All of these only read from the car. Limits are in Settings on the Live screen (gear button); a fleet manager sets fleet rules in Manage > Rules for drivers.

- **Speeding** (`DrivingWatch.swift`): after 3 s over the limit; Urgent at 20 over. A fleet speed limit applies when lower than the driver's own.
- **Harsh acceleration and braking**, **over-revving** (`Trips.swift`): from speed change per second and RPM; counted in the trip score.
- **Sharp corners** (`CorneringWatch`): sideways force = speed × the phone's turning rate, held for about 0.7 s.
- **Possible crash**: a stop from 30 km/h or more at about 40 km/h per second shows a 30-second countdown, then sends the family alert (ntfy) with the phone's location.
- **Long idling**, **break reminder**, **daily driving limit** (heads-up 30 min before, Urgent once passed; a fleet or per-driver limit applies instead of the phone's own).
- **Low fuel** with a button to find petrol stations in Apple Maps.
- **After-hours use** for fleet vehicles.
- **Weekly report card**: Trips > Weekly report card on the phone, Manage > Weekly report card for managers, plus a Sunday 6 PM notification.
- **Tyre pressure**: All data shows it only if the car sends it; standard OBD-II doesn't, so most cars show "Not shared by this car".

## Any car, several vehicles, guest mode

- **Protocols:** tries the protocol that last worked for this vehicle, then CAN 11-bit 500k, then lets the reader search all of them (CAN 11/29-bit 500k/250k, KWP2000, ISO 9141-2, J1850), learning which one answered with ATDPN. Replies from every protocol are read (`OBD.parseCANLines`), and several computers answering one request (engine, gearbox) each keep their own answer. Supported values are read fresh for each connection, from every computer that answers. GM's own transmission-temperature request is only sent to GM vehicles.
- **Engine off:** decided by RPM when the car answers it; otherwise only when the car stops answering altogether. While paused, the car is asked once every 2 minutes too, for cars whose voltage barely rises when started.
- **Car not answering:** the Live screen says so and Carlume keeps retrying.
- **Vehicles:** Settings > Your vehicles: add, edit, remove, tap to switch. A car reporting a VIN that matches a saved vehicle switches to it.
- **VIN:** read from the car (09 02) or scanned with the camera (VisionKit), in Your vehicles and in the manager's Add a vehicle.
- **Guest and accounts:** each account and the guest keep their own vehicles and trips (`DataScope`). The vehicle saved before this change moves to the first account that signs in.

## Location

Carlume doesn't follow the phone's location. It reads it once, only when a possible crash is detected, to put a map link in the alert to the emergency contacts (`LocationWatch.fetchOnce`). While driving with crash detection on, it only asks for permission so that reading works when needed. The fleet "stay inside an area" rule was removed because it needed the location all the time; saving the rules switches off any area set before.

## Alert sound

Notifications use the iPhone's sound, which the ring switch mutes. So Carlume also plays its own short tone (`AlertSound`, made in code): one beep for information, two for a warning, four for urgent. It plays on screen, in the background (`audio` background mode) and on silent, at media volume, and only lowers other audio for a moment. On screen the notification's own sound is left out so the tone isn't doubled. Settings > Notifications > Play an alarm sound for alerts turns it off. Urgent alerts are marked Time Sensitive; to let them through a Focus, add the Time Sensitive Notifications capability in Xcode.

## Reading the VIN

Your vehicles > Read the VIN from the car connects to the reader if needed (waits up to 60 s), then asks mode 09 PID 02 and, on CAN cars that don't answer it, 22 F190 (the standard VIN data request). Both are read-only. Camera scanning only appears if the car won't share it.

Alert notifications can be switched off inside the app (bell on the Live screen, or Settings > Notifications > Alert notifications). Off means no iPhone notifications and no alarm tone; warnings still show on Carlume's own screens, and family contacts and the fleet manager are still told. The test notification always goes through.

## Reader log

Settings > Reader > Reader log shows the last 500 lines of the conversation with the reader (→ sent, ← answered, ✕ no answer) and which Bluetooth channels were picked, with Share and Copy. It's kept in memory only. Bluetooth set-up now also listens on every notify channel of the chosen service, tries short vendor-style services first for unknown readers, and if the reader doesn't answer ATZ it switches between writing with and without response once.

## Learning (warm-up and running temperature)

A drive's usual running temperature is saved when the engine stops, when the reader disconnects (often the first thing at key-off), and when the app closes; while driving it's also kept every minute as a "pending" value, which is counted the next time the app opens if the drive never ended cleanly. A start counts as cold below 50 °C, or up to 20 °C above the outside air temperature (max 65 °C) when the car reports it, so hot-climate starts are learned too. Warm-up, running temperature and battery history are kept per vehicle; what was learned before goes to the vehicle in use at the update.
