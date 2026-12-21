# Carlume Fleet: built, server set up, payments off

Fleet mode is in the app and in a web app, connected to a free Supabase server. Payments
stay off until you add your own Stripe account.
Read-only from the car on every plan: no clearing codes, no writing to the car.

## How it works
- **The app starts at a sign-in screen** with two choices: Driver or Fleet manager.
  "Use without an account" keeps Carlume working exactly as before, with no server.
- **Driver:** signs in, enters the vehicle code the manager gave them, and sees the normal
  Carlume screens. The phone sends a short status about once a minute while connected
  (battery, fuel, odometer, codes, service), each warning straight away and each finished
  trip. Never the location and never the one-second data.
- **Driver logins made by the manager:** in the app (Manage > Add a driver) or the web portal
  (Drivers), the manager types the driver's name, a driver ID such as `ahmed.van3` (or an
  email), a password (one is made up for them) and the vehicle. The driver opens Carlume, taps
  Driver and signs in with that ID and password; the vehicle is already linked, so there's no
  code to type. The manager can change the vehicle, set a new password or remove the driver.
  Driver IDs without an @ are stored as an address on a reserved domain that never receives
  mail, so a driver who forgets the password asks the manager. This runs in the server
  function `manage-driver` (deployed Dec 21).
- **Daily checks (drivers):** a card at the top of the Live screen.
  - **Check in** at the start of the day: a walk-round list (tyres, lights, body, glass,
    leaks, warning lights, brakes, belts, horn, AC, cleanliness, safety kit, papers).
    Each item gets OK, Problem or N/A; a problem needs a short note.
  - **Check out** at the end of the day: problems on the road, parked safely, locked,
    keys handed in, body and cleanliness again. The shift length is worked out.
  - Odometer, fuel, battery and fault codes fill in by themselves from the reader.
  - Problems also go to the manager as a warning. If the engine starts with no check-in
    that day, the phone reminds the driver; 10 hours after a check-in it reminds them to
    check out. Checks are kept on the phone too ("My daily checks" in Settings).
- **Incidents and accidents:** drivers tap Report on the Live screen, choose Issue or
  Accident, add details, severity, place, injuries, the other party, a police report number
  and up to 6 photos. The manager sees them in the Incidents tab (app) or page (portal),
  sets them to Open, Being handled or Resolved and adds a note the driver can read.
- **Documents:** drivers keep their licence, ID, passport, visa and permits, and their
  vehicle's registration, insurance and inspection, each with a number, dates, a photo or PDF
  copy and a reminder (1 week to 3 months before expiry). The + button adds as many as
  needed. Managers have the same for every driver and vehicle, with a "Need renewing" list.
  Phones get a reminder at 9 am when the window opens and on the expiry day.
- **Attendance:** built from check-ins and check-outs: days worked, total and average time,
  usual start time, missing check-ins or check-outs, day by day, with a spreadsheet download.
- **Manager in the app:** every vehicle with its status, today's check, warnings and trips;
  add and remove vehicles, make new driver codes, read each check. A manager can switch
  the phone to driver view to use it in a car.
- **Web app (managers):** vehicles with live status and today's check, daily checks by day
  (who hasn't checked in, problems), each check in full, alerts, trips with a spreadsheet
  download, drivers, the fleet's own checklist (add, remove, reorder items), and the plan.
- **Web app (you, as admin):** totals and monthly revenue, every fleet with its plan (set a
  plan by hand for a trial or a partner), every user, and the plans and prices.

## Plans (in the plans table; you can change them in the admin page)
| Plan | Vehicles | Price (USD a month) |
|---|---|---|
| Free | 2 | 0 |
| Fleet 10 | 10 | 29 |
| Fleet 50 | 50 | 99 |

Paying happens on the web (Stripe Checkout), not inside the iPhone app. The iPhone app
only says "Change the plan in the Carlume web app", which keeps it within Apple's rules for
business services bought outside the app. Check this with Apple's current guidelines
before you submit.

## Server (set up Dec 21)
A free Supabase project named **carlume** (Mumbai region) in the Aqlyon Brand Management
organisation holds the database, with every access rule switched on. Its address and public
key are already in `Carlume/Info.plist` and `web/config.js`.

## Your steps
1. Put the `web` folder on a static host. The quickest: drag the folder onto
   app.netlify.com/drop. Put the address you get in `CarlumeWebURL` in Info.plist.
2. In Supabase, Authentication > URL Configuration: set Site URL to that address, so the
   "confirm your email" link opens the web app. (Or switch off "Confirm email" while testing.)
3. Sign up in the web app as a manager, then ask Claude to make your account admin.
4. Payments, when you're ready: make a Stripe account, create one monthly price per paid
   plan, paste each price ID into the admin page, then deploy the three functions in
   `supabase/functions` and set their secrets (`STRIPE_SECRET_KEY`,
   `STRIPE_WEBHOOK_SECRET`, `SITE_URL`). Point a Stripe webhook at `stripe-webhook`.
   Until then, paid plans show "Coming soon" and you can set plans by hand as admin.

## Not built yet
- Push notifications to the manager's phone (the manager app refreshes every 30 seconds).
- Photos on a check (a driver writes a note instead).
- Monthly PDF reports per vehicle.
