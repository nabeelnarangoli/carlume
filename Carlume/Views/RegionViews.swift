import SwiftUI

// MARK: - Region

struct RegionSettingsView: View {
    @ObservedObject private var region = RegionStore.shared
    @State private var search = ""
    @AppStorage(TripTracker.priceKey) private var fuelPrice = 0.0

    private var countries: [Country] {
        let list = Country.all + [Country.other]
        guard !search.isEmpty else { return list }
        return list.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.code.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Country", value: region.country.name)
                LabeledContent("Currency", value: region.country.currency)
                LabeledContent("Climate", value: region.climate.rawValue.capitalized)
                LabeledContent("Emergency number", value: region.country.emergency)
            } footer: {
                Text(climateText)
            }
            Section("Units") {
                Toggle("Miles instead of km", isOn: Binding(
                    get: { region.useMiles }, set: { region.milesOverride = $0 }))
                Toggle("°F instead of °C", isOn: Binding(
                    get: { region.useFahrenheit }, set: { region.fahrenheitOverride = $0 }))
            }
            Section {
                HStack {
                    Text("Fuel price per litre (\(region.country.currency))")
                    TextField("Optional", value: $fuelPrice, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                }
            } footer: {
                Text("Used to work out what each trip cost. Prices change, so update it now and then.")
            }
            Section("Choose your country") {
                TextField("Search", text: $search)
                ForEach(countries) { c in
                    Button {
                        region.countryCode = c.code
                    } label: {
                        HStack {
                            Text(c.name).foregroundStyle(.primary)
                            Spacer()
                            if c.code == region.countryCode { Image(systemName: "checkmark").foregroundStyle(.blue) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Region")
    }

    private var climateText: String {
        var t = "Sets the currency for repair costs, km or miles, °C or °F, which inspection the app checks you for, and the emergency number. Dates and numbers follow your iPhone's own settings."
        switch region.climate {
        case .hot: t += " Hot climate: battery advice allows for heat, which shortens battery life."
        case .cold: t += " Cold climate: the app allows 10 more minutes to warm up and expects a battery to read a little lower in the cold."
        case .temperate: break
        }
        return t
    }
}

// MARK: - Family alerts

struct FamilyAlertsView: View {
    @ObservedObject private var family = FamilyAlerts.shared
    @ObservedObject private var vehicles = VehicleStore.shared
    @State private var share: SharePayload?

    var body: some View {
        Form {
            Section {
                Toggle("Send alerts to family", isOn: $family.enabled)
                Picker("Which alerts", selection: $family.level) {
                    ForEach(FamilyAlerts.Level.allCases) { Text($0.rawValue).tag($0) }
                }
            } footer: {
                Text("Serious warnings go to a family member's phone too, for example a teenager's car overheating. They install the free ntfy app and subscribe to this car's channel. Only the alert's words go out; nothing else about you or the car.")
            }
            Section {
                LabeledContent("Channel", value: family.topic)
                Button("Invite a family member") {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("Carlume-family-invite.txt")
                    try? family.inviteText.write(to: url, atomically: true, encoding: .utf8)
                    share = SharePayload(items: [url])
                }
                Button("Send a test alert") { family.sendTest(carName: vehicles.profile.displayName) }
                if let r = family.lastResult { Text(r).font(.footnote).foregroundStyle(.secondary) }
                Button("Make a new channel", role: .destructive) { family.topic = FamilyAlerts.newTopic() }
            } footer: {
                Text("Anyone who knows the channel name can read its alerts, so share it only with family. A new channel stops alerts reaching everyone on the old one.")
            }
            Section {
                TextField("Server", text: $family.server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            } header: {
                Text("Server")
            } footer: {
                Text("Leave as https://ntfy.sh unless you run your own ntfy server.")
            }
        }
        .navigationTitle("Family alerts")
        .sheet(item: $share) { ShareSheet(items: $0.items) }
    }
}

// MARK: - What the app has learned

struct LearnedView: View {
    @EnvironmentObject var engine: MonitorEngine
    @State private var confirm = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Drives learned", value: "\(engine.learner.drivesLearned)")
                LabeledContent("Usual warm-up", value: engine.learner.usualWarmup.map { "\(Int($0.rounded())) min" } ?? "Learning")
                LabeledContent("Usual running temperature", value: engine.learner.usualRunning.map { Units.tempText($0) } ?? "Learning")
            } header: {
                Text("Normal for this car")
            } footer: {
                Text("After \(WarmupLearner.minDrives) drives the app knows how this car normally warms up and runs, and warns you early when a drive is clearly different: a slow warm-up or running hotter than usual, before it reaches the overheating level.")
            }
            Section {
                LabeledContent("Battery health", value: engine.battery.grade.rawValue)
                if let v = engine.battery.latestResting { LabeledContent("Rests at", value: String(format: "%.2f V", v)) }
                if let v = engine.battery.latestCharging { LabeledContent("Charges at", value: String(format: "%.2f V", v)) }
                LabeledContent("Starts checked", value: "\(engine.battery.starts.count)")
            } header: {
                Text("Battery")
            } footer: {
                Text(engine.battery.summary + (engine.battery.climateNote.map { " " + $0 } ?? ""))
            }
            Section {
                Button("Start learning again", role: .destructive) { confirm = true }
            } footer: {
                Text("Use this after a big repair, such as a new thermostat or battery, so the app learns the car's new normal.")
            }
        }
        .navigationTitle("Learned")
        .confirmationDialog("Forget what the app learned about this car?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Forget warm-up and battery history", role: .destructive) {
                engine.learner.forget()
                engine.battery.forget()
            }
        }
    }
}
