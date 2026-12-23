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
    @State private var demo = UserDefaults.standard.bool(forKey: AppSettings.demoMode)
    @State private var showPicker = false
    @State private var showVehicle = false
    @ObservedObject private var vehicles = VehicleStore.shared
    @State private var useWiFi = UserDefaults.standard.string(forKey: AppSettings.readerType) == "wifi"
    @AppStorage(AppSettings.wifiHost) private var wifiHost = "192.168.0.10"
    @AppStorage(AppSettings.wifiPort) private var wifiPort = 35000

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
                Section(header: Text("Your vehicle"),
                        footer: Text("Give it a name and set make, model, body and engine, by hand or from the VIN. The Live tab then shows the name with the battery, fuel and odometer under it, and the 3D car tab draws your vehicle.")) {
                    Button {
                        showVehicle = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: vehicles.profile.created ? "car.fill" : "plus.circle.fill")
                                .font(.title3)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(vehicles.profile.created ? vehicles.profile.displayName : "Create your vehicle")
                                    .foregroundStyle(.primary)
                                if vehicles.profile.created {
                                    Text("\(vehicles.profile.title) · \(vehicles.profile.body.rawValue)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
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

                Section(header: Text("Notifications"), footer: Text("Alerts also arrive with the app in the background or the phone locked, as long as you don't swipe the app away in the app switcher.")) {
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
            .sheet(isPresented: $showVehicle) {
                VehicleSetupView(profile: vehicles.profile) { vehicles.profile = $0 }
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
