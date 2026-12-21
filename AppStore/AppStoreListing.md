# Carlume: App Store listing

Paste these into App Store Connect > your app > the version page (App Information for the
name and subtitle). Apple's search reads only the **name, subtitle and keywords**, so those
three carry the search words. The description is for people reading the page, and Google
uses it for web search.

Rules followed: no word repeated across name, subtitle and keywords (Apple counts each word
once); no other app or car brand names (Apple rejects those); plurals and spaces left out of
the keywords to save room.

## App name (30 max): 25
Carlume: OBD2 Car Scanner

## Subtitle (30 max): 28
Engine codes & live car data

## Keywords (100 max): 99
obd,elm327,diagnostic,check,light,dtc,reader,fault,trouble,alert,bluetooth,wifi,coolant,battery,vin

Together these cover searches like "obd2 scanner", "car diagnostic", "check engine light",
"engine fault codes", "dtc reader", "elm327 bluetooth", "obd wifi", "car battery voltage",
"coolant temperature" and "vin decoder".

## Promotional text (170 max): 153
Know what your car is telling you. Carlume reads your OBD2 reader, explains warning codes in plain words and alerts you the moment something looks wrong.

## Description

Carlume turns your phone and a small OBD2 reader into a live car monitor. Plug the reader
into your car's OBD2 port, connect over Bluetooth or Wi-Fi, and see what your engine is
doing as you drive.

READ-ONLY BY DESIGN
Carlume only reads. It never clears codes, changes settings or sends anything that could
change your car. A built-in guard blocks every write command.

CHECK ENGINE LIGHT, EXPLAINED
• Reads stored, pending and permanent fault codes (DTCs)
• Plain-language meaning, how serious it is and what to do next
• Freeze-frame data from the moment a fault was saved

ALERTS THE MOMENT SOMETHING CHANGES
• Notifies you when a new warning code appears
• Early warnings for overheating coolant and low or high battery voltage
• Keeps watching while the app runs in the background with a Bluetooth reader

LIVE DATA AND GAUGES
• Speed, RPM, coolant and intake temperature, engine load, throttle, fuel level, fuel trims,
  battery voltage and every other standard OBD2 value your car reports
• Animated dashboard you can rearrange, in portrait or landscape
• Every value saved to a daily log you can open, save or share as a spreadsheet file

SAFE TO DRIVE?
• Every fault gets a clear verdict: drive on, book a garage, garage today or stop now
• A rough repair cost in your own currency
• One-tap PDF report to hand your mechanic

LEARNS YOUR CAR
• Learns how your engine normally warms up and runs, and warns early when it doesn't
• Checks battery health every time you start the engine

BUYING OR TESTING A CAR
• Used-car check: spot fault codes that were cleared just before a sale
• Inspection check for your country's test (MOT, smog check, TÜV and more)
• Safety recall lookup

TRIPS AND FAMILY
• Driving score and fuel cost for every trip, in your currency
• Send serious alerts to a family member's phone

ODOMETER AND SERVICE REMINDERS
• Odometer next to your battery and fuel, read from the car where it reports it
• Service reminders by distance, date or engine hours, with a service history to share when you sell

YOUR VEHICLE IN 3D
• Create your vehicle by VIN or by hand
• A 3D model lights up the part each warning belongs to

KIND TO YOUR BATTERY
Carlume pauses reading when the engine is off and starts again when you start the car.

WORKS WORLDWIDE
Choose your country for currency, km or miles, °C or °F and climate.

WORKS WITH
ELM327-type OBD2 readers that use Bluetooth Low Energy or Wi-Fi, on cars with an OBD2
port. Classic Bluetooth readers that pair in iPhone Settings with a PIN can't be used by
iPhone apps. Which values you see depends on what your car reports.

Try Demo mode to explore the app without a car.

## What's New (first version)
First release: live OBD2 data, fault codes in plain words, instant alerts, 3D vehicle view
and an engine-off pause to protect your battery.

## For Google Play later
Short description (80 max): 79
Read-only OBD2 car scanner: fault codes explained, live data and instant alerts

## Graphics (in AppStore/screenshots and the carlume-app-store-graphics folder)

- **App icon:** Carlume-AppStore-icon-1024.png, 1024 x 1024, no transparency. Xcode uses the same
  icon from Assets, so App Store Connect takes it from the build. Nothing to upload.
- **iPhone screenshots:** six at 1320 x 2868 (the 6.9-inch size). Apple uses these for every
  smaller iPhone too. Upload them in this order under App Store Connect > your version >
  iPhone > 6.9" Display.
- **iPad screenshots:** not needed. The app is iPhone only.
- **App preview video:** optional, not made.

The phone screens in these screenshots are drawn to match the app's screens. Before you submit,
build the app and compare. If a screen looks different, swap in a real screenshot: in the iPhone
16 Pro Max simulator, turn on Demo mode, take a screenshot (Cmd+S), and replace the phone screen
in the image. source/make_shots.py redraws them.
