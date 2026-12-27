import SwiftUI

struct SettingsView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @EnvironmentObject var engine: MonitorEngine
    @EnvironmentObject var ble: BLELink
    @EnvironmentObject var wifi: WiFiLink

    @AppStorage(AppSettings.coolantWarn) private var coolantWarn = 108.0
    @AppStorage(AppSettings.coolantDanger) private var coolantDanger = 115.0
    @AppStorage(AppSettings.warmupMaxMin) private var warmupMaxMin = 15.0
    @AppStorage(AppSettings.swingMax) private var swingMax = 15.0
    @AppStorage(AppSettings.batteryRunningMin) private var batteryRunningMin = 13.0
    @AppStorage(AppSettings.transTempEnabled) private var transTempEnabled = true
    @AppStorage(AppSettings.keepScreenOn) private var keepScreenOn = false
    @AppStorage(AppSettings.pauseWhenEngineOff) private var pauseWhenEngineOff = true
    @AppStorage(AppSettings.harshAlerts) private var harshAlerts = true
    @AppStorage(AppSettings.harshAccel) private var harshAccel = 11.0
    @AppStorage(AppSettings.harshBrake) private var harshBrake = 13.0
    @AppStorage(AppSettings.speedAlerts) private var speedAlerts = true
    @AppStorage(AppSettings.speedLimit) private var speedLimit = 120.0
    @AppStorage(AppSettings.idleAlerts) private var idleAlerts = true
    @AppStorage(AppSettings.idleMinutes) private var idleMinutes = 5.0
    @AppStorage(AppSettings.fatigueAlerts) private var fatigueAlerts = true
    @AppStorage(AppSettings.fatigueMinutes) private var fatigueMinutes = 120.0
    @AppStorage(AppSettings.dailyLimitOn) private var dailyLimitOn = true
    @AppStorage(AppSettings.dailyLimitHours) private var dailyLimitHours = 9.0
    @AppStorage(AppSettings.lowFuelAlerts) private var lowFuelAlerts = true
    @AppStorage(AppSettings.lowFuelPercent) private var lowFuelPercent = 12.0
    @AppStorage(AppSettings.revLimit) private var revLimit = 4500.0
    @AppStorage(AppSettings.corneringAlerts) private var corneringAlerts = true
    @AppStorage(AppSettings.corneringG) private var corneringG = 0.4
    @AppStorage(AppSettings.crashDetection) private var crashDetection = true
    @AppStorage(AppSettings.weeklyReport) private var weeklyReport = true
    @AppStorage(AppSettings.alertSound) private var alertSound = true
    @AppStorage(AppSettings.alertNotifications) private var alertNotifications = true
    @State private var demo = UserDefaults.standard.bool(forKey: AppSettings.demoMode)
    @State private var showPicker = false
    @State private var showVehicle = false
    @State private var editing: VehicleProfile?
    @State private var removing: VehicleProfile?
    @ObservedObject private var vehicles = VehicleStore.shared
    @State private var useWiFi = UserDefaults.standard.string(forKey: AppSettings.readerType) == "wifi"
    @AppStorage(AppSettings.wifiHost) private var wifiHost = "192.168.0.10"
    @AppStorage(AppSettings.wifiPort) private var wifiPort = 35000

    private func kmh(_ v: Double) -> String {
        let s = Units.shown(v, unit: "km/h")
        return "\(Int(s.value.rounded())) \(s.unit)"
    }

    private var speedFooter: String {
        if let fleet = FleetRules.current?.speedLimit {
            return "Your fleet manager set \(kmh(fleet)) for this vehicle. The lower of the two limits applies, and the fleet's alert can't be switched off."
        }
        return "Warns after 3 seconds over the limit, and marks it Urgent at 20 over. Time over the limit lowers the trip score."
    }

    private var dailyFooter: String {
        let today = DriveLimits.hoursText(DrivingWatch.todayMinutes())
        if let fleet = FleetRules.current?.dailyLimitMin {
            return "Driven today: \(today). Your fleet manager set \(DriveLimits.hoursText(Double(fleet))) a day, which applies instead of this setting. You get a heads-up 30 minutes before it and an urgent alert once it's passed."
        }
        return "Driven today: \(today), counting the time the engine runs. You get a heads-up 30 minutes before the limit and an urgent alert once it's passed. Check the rules that apply where you drive."
    }

    private var crashFooter: String {
        "A sudden stop from 30 km/h or more, harder than braking alone can do, shows a 30-second countdown. If you don't tap I'm OK, your family contacts get an alert with your location. It needs Family alerts set up and location allowed for Carlume. It can't detect every crash and isn't an emergency service: in an emergency, call \(RegionStore.shared.country.emergency)."
    }

    /// A speed change in one second, shown in the region's unit.
    private func perSecond(_ kmh: Double) -> String {
        let s = Units.shown(kmh, unit: "km/h")
        return "\(Int(s.value.rounded())) \(s.unit) in 1 s"
    }

    private var readerFooter: String {
        if useWiFi {
            return "Join the reader's Wi-Fi in iPhone Settings > Wi-Fi first. Most Wi-Fi readers use 192.168.0.10 and port 35000 (some 192.168.0.123 or port 23). iOS doesn't keep Wi-Fi readers running in the background, so with one the app watches the car only while it's open."
        }
        return "Works with Bluetooth Low Energy OBD readers (ELM327 type, like the KW906). Close Car Scanner or any other OBD app first: a reader takes one connection at a time. Readers that only use Classic Bluetooth (you pair them in iPhone Settings with a PIN like 1234, often sold as \"Android only\") can't be used by any iPhone app unless Apple-certified (MFi)."
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(vehicles.vehicles, id: \.id) { v in
                        let active = v.id == vehicles.profile.id
                        HStack(spacing: 12) {
                            Image(systemName: active ? "checkmark.circle.fill" : "car.fill")
                                .font(.title3)
                                .foregroundStyle(active ? Color.green : Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.displayName).foregroundStyle(.primary)
                                Text([v.title, v.body.rawValue, active ? "in use" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Edit") { editing = v }
                                .buttonStyle(.borderless)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { vehicles.activate(v.id) }
                        .swipeActions {
                            Button("Remove", role: .destructive) { removing = v }
                        }
                    }
                    Button {
                        editing = VehicleProfile()
                    } label: {
                        Label(vehicles.vehicles.isEmpty ? "Create your vehicle" : "Add a vehicle", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("Your vehicles")
                } footer: {
                    Text("Tap a vehicle to use it, Edit to change it, or swipe left to remove it. Each vehicle keeps its own details, odometer and service. Carlume works with any car, SUV, pickup or light truck with a standard OBD-II port (most petrol cars from 2001 and diesels from 2004 on, and US cars from 1996). When the car reports a VIN that matches a saved vehicle, Carlume switches to it.")
                }
                .confirmationDialog("Remove \(removing?.displayName ?? "this vehicle")?", isPresented: Binding(
                    get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
                    Button("Remove vehicle", role: .destructive) {
                        if let r = removing { vehicles.remove(r.id) }
                        removing = nil
                    }
                } message: {
                    Text("Its details, odometer and service history are deleted from this phone.")
                }

                AccountSection()

                Section {
                    NavigationLink {
                        RegionSettingsView()
                    } label: {
                        LabeledContent {
                            Text(region.country.name)
                        } label: {
                            Label("Region", systemImage: "globe")
                        }
                    }
                    NavigationLink { FamilyAlertsView() } label: {
                        Label("Family alerts", systemImage: "person.2.wave.2")
                    }
                    NavigationLink { LearnedView() } label: {
                        Label("Learned about this car", systemImage: "brain")
                    }
                } footer: {
                    Text("Region sets currency, km or miles, °C or °F and climate.")
                }

                Section(header: Text("Reader"), footer: Text(readerFooter)) {
                    Picker("Reader type", selection: $useWiFi) {
                        Text("Bluetooth").tag(false)
                        Text("Wi-Fi").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: useWiFi) { _, on in engine.setReaderType(wifi: on) }

                    if useWiFi {
                        LabeledContent("Status", value: wifi.state)
                        HStack {
                            Text("Address")
                            TextField("192.168.0.10", text: $wifiHost)
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numbersAndPunctuation)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                        HStack {
                            Text("Port")
                            TextField("35000", value: $wifiPort, format: .number.grouping(.never))
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.numberPad)
                        }
                        Button("Connect") { engine.setReaderType(wifi: true) }
                    } else {
                        LabeledContent("Reader", value: ble.readerName.isEmpty ? "Not chosen" : ble.readerName)
                        LabeledContent("Status", value: ble.state)
                        Button("Find my reader") { showPicker = true }
                        if ble.hasSavedReader {
                            Button("Forget this reader", role: .destructive) { ble.forgetReader() }
                        }
                    }
                    NavigationLink("Reader log (for troubleshooting)") { ReaderTraceView() }
                }

                Section(header: Text("Coolant and thermostat"),
                        footer: Text("Watch your car's normal temperature for a week, then tighten these.")) {
                    Stepper("Warning at \(Units.tempText(coolantWarn))", value: $coolantWarn, in: 95...125)
                    Stepper("Pull over at \(Units.tempText(coolantDanger))", value: $coolantDanger, in: 100...130)
                    Stepper("Warm-up allowed: \(Int(warmupMaxMin)) min", value: $warmupMaxMin, in: 5...30)
                    Stepper("Swing allowed: \(Units.tempDeltaText(swingMax)) in 5 min", value: $swingMax, in: 5...30)
                }

                Section(header: Text("Engine off"),
                        footer: Text("After a minute with the engine off (RPM 0 and the battery not charging), the app stops asking the car for data so its computers can sleep and the battery isn't drained. It then only reads the voltage at the OBD socket every 30 seconds, which the reader measures itself without waking the car, and starts reading again when the engine starts. It also warns you if the battery drops below 12.0 V while parked.")) {
                    Toggle("Pause when the engine is off", isOn: $pauseWhenEngineOff)
                }

                Section(header: Text("Speed"), footer: Text(speedFooter)) {
                    Toggle("Speeding alert", isOn: $speedAlerts)
                    Stepper("Limit: \(kmh(speedLimit))", value: $speedLimit, in: 40...200, step: 5)
                }

                Section(header: Text("Driving time"), footer: Text(dailyFooter)) {
                    Toggle("Daily driving limit", isOn: $dailyLimitOn)
                    Stepper("Limit: \(DriveLimits.hoursText(dailyLimitHours * 60)) a day", value: $dailyLimitHours, in: 1...16, step: 0.5)
                    Toggle("Break reminder", isOn: $fatigueAlerts)
                    Stepper("After \(DriveLimits.hoursText(fatigueMinutes)) without a break", value: $fatigueMinutes, in: 30...300, step: 15)
                }

                Section(header: Text("Idling, fuel and engine"),
                        footer: Text("Low fuel shows a button to find the nearest petrol stations in Maps. Over-revving and sharp corners lower the trip score.")) {
                    Toggle("Idling alert", isOn: $idleAlerts)
                    Stepper("After \(Int(idleMinutes)) min standing with the engine on", value: $idleMinutes, in: 1...30)
                    Toggle("Low fuel alert", isOn: $lowFuelAlerts)
                    Stepper("Below \(Int(lowFuelPercent))%", value: $lowFuelPercent, in: 5...30)
                    Stepper("Over-revving above \(Int(revLimit)) rpm", value: $revLimit, in: 3000...6500, step: 250)
                    Toggle("Sharp corner alert", isOn: $corneringAlerts)
                    Stepper(String(format: "Sharp corner above %.2f g", corneringG), value: $corneringG, in: 0.2...0.8, step: 0.05)
                }

                Section(header: Text("Crash detection"), footer: Text(crashFooter)) {
                    Toggle("Detect possible crashes", isOn: $crashDetection)
                }

                Section(header: Text("Weekly report"),
                        footer: Text("A summary of your week's driving every Sunday at 6 PM: score, harsh starts and stops, speeding and fuel cost. The full report is under Trips on the Live screen.")) {
                    Toggle("Weekly report notification", isOn: $weeklyReport)
                }

                Section(header: Text("Harsh driving"),
                        footer: Text("Worked out from how fast the speed changes, not from RPM, which jumps with every gear change. Each harsh start or stop lowers the trip score, with or without the alert.")) {
                    Toggle("Alert me", isOn: $harshAlerts)
                    Stepper("Harsh acceleration: \(perSecond(harshAccel)) faster", value: $harshAccel, in: 6...25)
                    Stepper("Harsh braking: \(perSecond(harshBrake)) slower", value: $harshBrake, in: 6...25)
                }

                Section(header: Text("Battery")) {
                    Stepper(String(format: "Not charging below %.1f V", batteryRunningMin),
                            value: $batteryRunningMin, in: 12.0...14.0, step: 0.1)
                }

                Section(header: Text("Extra"), footer: Text("Transmission temperature uses a GM request that isn't confirmed for the 2019 GCC Acadia. If the car doesn't answer, it shows \"not supported\".")) {
                    Toggle("Read transmission temperature", isOn: $transTempEnabled)
                    Toggle("Keep screen on while connected", isOn: $keepScreenOn)
                        .onChange(of: keepScreenOn) { _, _ in engine.updateScreenLock() }
                }

                Section(header: Text("Notifications"), footer: Text("With alert notifications off, warnings still show inside Carlume, but your iPhone doesn't notify you or play a sound. You can also switch them with the bell on the Live screen. Alerts also arrive with the app in the background or the phone locked, as long as you don't swipe the app away in the app switcher. The alarm sound plays even with the ring switch on silent, at your media volume, and through CarPlay or Bluetooth when connected. If you hear nothing, turn the volume up.")) {
                    Toggle("Alert notifications", isOn: $alertNotifications)
                    Toggle("Play an alarm sound for alerts", isOn: $alertSound)
                        .disabled(!alertNotifications)
                    Button("Send a test notification") { engine.sendTestNotification() }
                }

                Section(header: Text("Demo"), footer: Text("A pretend car, to try the app without the reader. After a minute it shows codes, a thermostat warning and overheating.")) {
                    Toggle("Demo mode", isOn: $demo)
                        .onChange(of: demo) { _, on in engine.setDemo(on) }
                }

                Section(header: Text("Logs"),
                        footer: Text("Every value is saved each second, one file a day. Open a log to look inside it, save it to Files or share it.")) {
                    NavigationLink {
                        LogsView()
                    } label: {
                        Label("Logs", systemImage: "doc.text.magnifyingglass")
                    }
                }

                Section {
                    Text("Read-only: the app can only send read requests to the car. Clearing codes and every write command are blocked in its code.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showPicker) { ReaderPickerView() }
            .sheet(item: $editing) { p in
                VehicleSetupView(profile: p) { saved in
                    // A new vehicle, or editing one that isn't in use, also becomes the one in use.
                    vehicles.profile = saved
                }
                .environmentObject(engine)
            }
        }
    }
}

struct ReaderPickerView: View {
    @EnvironmentObject var ble: BLELink
    @EnvironmentObject var wifi: WiFiLink
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(footer: Text("Plug the KW906 in, switch the ignition on and press its button. Your reader is usually at the top (strongest signal), with a name like KW906, OBD, OBDII or IOS-Vlink.")) {
                    if ble.found.isEmpty {
                        HStack(spacing: 10) {
                            if ble.scanning { ProgressView() }
                            Text(ble.scanning ? "Looking…" : "Nothing found. Tap Scan again.")
                        }
                    }
                    ForEach(ble.found) { r in
                        Button {
                            ble.choose(r)
                            dismiss()
                        } label: {
                            HStack {
                                Text(r.name)
                                Spacer()
                                Text("signal \(r.rssi)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Choose reader")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { ble.stopScan(); dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Scan again") { ble.startScan() } }
            }
            .onAppear { ble.startScan() }
            .onDisappear { ble.stopScan() }
        }
    }
}
