import SwiftUI

/// The Live screen: one animated card per part of the car.
struct DashboardView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @EnvironmentObject var engine: MonitorEngine
    @EnvironmentObject var ble: BLELink
    @EnvironmentObject var wifi: WiFiLink
    @Environment(\.verticalSizeClass) private var verticalSize   // .compact = iPhone turned sideways
    @State private var showSettings = false
    @State private var showArrange = false
    @ObservedObject private var layout = DashLayout.shared
    @ObservedObject private var vehicles = VehicleStore.shared
    @ObservedObject private var account = Account.shared
    @Environment(\.viewerClose) private var viewerClose
    @Environment(\.viewerDetails) private var viewerDetails
    /// Alerts closed on the pop-up. They stay in the Alerts tab while they're still active.
    @State private var closedAlerts: Set<String> = []

    /// Set when a manager is looking at a fleet vehicle; nil on the phone in the car.
    private var remote: RemoteInfo? { engine.remote }
    private var profile: VehicleProfile { remote?.profile ?? vehicles.profile }

    @AppStorage(AppSettings.coolantWarn) private var coolantWarn = 108.0
    @AppStorage(AppSettings.alertNotifications) private var alertNotifications = true
    @AppStorage(AppSettings.coolantDanger) private var coolantDanger = 115.0
    @AppStorage(AppSettings.batteryRunningMin) private var batteryRunningMin = 13.0

    private let shownInCards: Set<String> = ["rpm", "speed", "coolant", "battery_v", "module_voltage", "fuel_level",
                                             "load", "throttle", "maf", "stft1", "ltft1", "stft2", "ltft2",
                                             "trans_temp", "intake_temp", "ambient", "oil_temp"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if remote == nil && account.mode == .driver && account.myVehicle != nil {
                        ShiftCard()
                        DriverRecordsRow()
                    }
                    if remote == nil && !vehicles.profile.created {
                        Button { showSettings = true } label: {
                            Label("Create your vehicle in Settings to see its name with the battery and fuel up here.",
                                  systemImage: "plus.circle")
                                .font(.footnote)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    if engine.enginePaused && !engine.carNotAnswering { pausedRow }
                    // Warnings pop up over the screen (see `popup`); here they take one small line.
                    if !alertGroups.isEmpty && pendingAlert == nil { activeAlertsRow }
                    if engine.milOn == true {
                        checkEngineRow
                    }
                    if engine.values.isEmpty {
                        waiting
                    } else if verticalSize == .compact {
                        landscape
                    } else {
                        ForEach(rows, id: \.self) { row in
                            if row.count == 2 {
                                HStack(alignment: .top, spacing: 14) {
                                    movable(row[0])
                                    movable(row[1])
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            } else {
                                movable(row[0])
                            }
                        }
                        Text("Hold a card and drag it onto another to move it, or tap Arrange. Every other value your car reports is in the All data tab.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Read-only: this app never sends anything that changes the car.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
                }
                .padding()
                .animation(.easeInOut(duration: 0.25), value: layout.order)
            }
            .overlay { popup }
            .onChange(of: alertGroups.map(\.popupKey)) { _, keys in
                // Forget closed alerts once they end, so they pop up again if they come back.
                closedAlerts.formIntersection(keys)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showArrange = true } label: { Label("Arrange", systemImage: "square.grid.2x2") }
                }
                ViewerCloseButton(close: viewerClose)
                if viewerDetails == nil {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button { alertNotifications.toggle() } label: {
                            Label(alertNotifications ? "Alert notifications on" : "Alert notifications off",
                                  systemImage: alertNotifications ? "bell.fill" : "bell.slash")
                        }
                        .accessibilityHint("Turns iPhone notifications and the alarm sound for alerts on or off")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if let viewerDetails {
                        NavigationLink { viewerDetails } label: { Label("Fleet details", systemImage: "list.bullet.clipboard") }
                    } else {
                        Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                // Settings moved here from the tab bar so the 3D tab fits (iPhone shows 5 tabs).
                SettingsView()
                    .environmentObject(engine)
                    .environmentObject(ble)
                    .environmentObject(wifi)
            }
            .sheet(isPresented: $showArrange) { ArrangeCardsView() }
        }
    }

    // MARK: - Header: vehicle name, then battery, fuel and odometer

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(profile.created ? profile.displayName : "Carlume")
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                statusRow
            }
            if profile.created {
                HStack(spacing: 8) {
                    batteryChip
                    fuelChip
                    odometerChip
                }
            }
        }
    }

    /// Odometer with the next service under it. The thin bar fills up towards the service.
    private var odometerChip: some View {
        let p = profile
        let s = p.service
        let caption: String
        if p.odometerKm == nil {
            caption = "Set odometer"
        } else if s.state == .unknown {
            caption = p.odometerFromCar ? "Odometer" : "Odometer, counted"
        } else {
            caption = s.short
        }
        return Button { if remote == nil { showSettings = true } } label: {
            HeaderChip(icon: s.state == .unknown ? "road.lanes" : "wrench.and.screwdriver.fill",
                       tint: s.state == .unknown ? .blue : s.color,
                       value: p.odometerKm.map { ServiceStatus.km($0) } ?? "– km",
                       caption: caption,
                       fill: s.state == .unknown ? nil : s.progress,
                       alert: s.state == .due,
                       stretch: true)
        }
        .buttonStyle(.plain)
    }

    private var batteryChip: some View {
        let volts = value("battery_v") ?? value("module_voltage")
        let state = BatteryState(volts: volts, engineRunning: (value("rpm") ?? 0) > 400, chargeMin: batteryRunningMin)
        let icon: String
        switch state {
        case .charging: icon = "battery.100.bolt"
        case .low: icon = "battery.25"
        case .unknown: icon = "battery.0"
        default: icon = "battery.75"
        }
        return HeaderChip(icon: icon, tint: state.color,
                          value: volts.map { String(format: "%.1f V", $0) } ?? "– V",
                          caption: state == .unknown ? "Battery" : state.label,
                          alert: batteryProblem,
                          stretch: true)
    }

    private var fuelChip: some View {
        let pct = value("fuel_level")
        let low = (pct ?? 100) < 12
        var caption = pct == nil ? "Fuel" : (low ? "Low fuel" : "Fuel")
        if let p = pct, let tank = profile.tankLitres {
            caption = "≈ \(Int((p / 100 * tank).rounded())) L"
        }
        return HeaderChip(icon: "fuelpump.fill", tint: low ? .red : .orange,
                          value: pct.map { "\(Int($0.rounded()))%" } ?? "–",
                          caption: caption,
                          fill: pct.map { $0 / 100 },
                          alert: low && pct != nil,
                          stretch: true)
    }

    // MARK: - Card layout

    private func available(_ card: DashCard) -> Bool {
        switch card {
        case .trims: return has("stft1") || has("ltft1")
        case .temps: return has("trans_temp") || has("intake_temp") || has("ambient") || has("oil_temp")
        default: return true
        }
    }

    private var visibleCards: [DashCard] {
        layout.order.filter { available($0) && !layout.isHidden($0, vehicleCreated: profile.created) }
    }

    /// Wide cards get a row each; the others pair up two to a row in the chosen order.
    private var rows: [[DashCard]] {
        var rows: [[DashCard]] = []
        var waiting: DashCard?
        for card in visibleCards {
            if card.wide {
                if let w = waiting { rows.append([w]); waiting = nil }
                rows.append([card])
            } else if let w = waiting {
                rows.append([w, card])
                waiting = nil
            } else {
                waiting = card
            }
        }
        if let w = waiting { rows.append([w]) }
        return rows
    }

    @ViewBuilder
    private func card(_ c: DashCard) -> some View {
        switch c {
        case .gauges: gauges
        case .service: serviceCard
        case .trip: tripCard
        case .health: healthCard
        case .coolant: coolantCard
        case .engine: engineCard
        case .battery: batteryCard
        case .fuel: fuelCard
        case .trims: trimsCard
        case .temps: tempsCard
        }
    }

    /// Hold a card and drag it onto another card to put it in that card's place.
    private func movable(_ c: DashCard) -> some View {
        card(c)
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .draggable(c.rawValue)
            .dropDestination(for: String.self) { items, _ in
                guard let raw = items.first, let dragged = DashCard(rawValue: raw), dragged != c else { return false }
                layout.move(dragged, to: c)
                return true
            }
    }

    // MARK: - Helpers

    private func value(_ key: String) -> Double? { engine.values[key]?.value }
    private func has(_ key: String) -> Bool { engine.values[key] != nil }

    private var alertGroups: [AlertGroup] { AlertGroup.from(engine.active) }
    private var pendingAlert: AlertGroup? { alertGroups.first { !closedAlerts.contains($0.popupKey) } }

    // MARK: - Alert pop-up

    @ViewBuilder private var popup: some View {
        if let a = pendingAlert {
            let left = alertGroups.filter { !closedAlerts.contains($0.popupKey) }.count - 1
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                    .onTapGesture { close(a) }
                AlertPopupCard(alert: a, more: left, action: AlertActions.action(for: a),
                               close: { close(a) },
                               closeAll: { closedAlerts.formUnion(alertGroups.map(\.popupKey)) })
                    .padding(24)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            .animation(.spring(duration: 0.3), value: a.popupKey)
        }
    }

    private func close(_ a: AlertGroup) {
        withAnimation(.easeOut(duration: 0.2)) { _ = closedAlerts.insert(a.popupKey) }
    }

    /// One line on the Live screen while alerts are active; tap it to see them again.
    private var activeAlertsRow: some View {
        let urgent = alertGroups.filter(\.isUrgent).count
        let warnings = alertGroups.count - urgent
        var parts: [String] = []
        if urgent > 0 { parts.append("\(urgent) urgent") }
        if warnings > 0 { parts.append("\(warnings) warning\(warnings == 1 ? "" : "s")") }
        let tint: Color = urgent > 0 ? .red : .orange
        return Button {
            withAnimation { closedAlerts = [] }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: urgent > 0 ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .pulsing(urgent > 0)
                Text(parts.joined(separator: ", ") + " active").font(.subheadline.bold())
                Spacer()
                Text("Show").font(.subheadline)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func activeHealth(_ match: (String) -> Bool) -> Bool {
        engine.active.keys.contains { $0.hasPrefix("health:") && match(String($0.dropFirst(7))) }
    }

    private var coolantProblem: Bool {
        activeHealth { !["not_charging", "battery_low", "volts_high"].contains($0) }
    }

    private var batteryProblem: Bool {
        activeHealth { ["not_charging", "battery_low", "volts_high"].contains($0) }
    }

    private var otherKeys: [String] {
        engine.values.keys.filter { !shownInCards.contains($0) }.sorted()
    }

    // MARK: - Status

    private var statusRow: some View {
        HStack(spacing: 10) {
            if let r = remote {
                if r.fresh && engine.connected {
                    Circle().fill(Color.green).frame(width: 10, height: 10).pulsing(true)
                } else {
                    Image(systemName: "clock").foregroundStyle(.secondary)
                }
                Text(remoteStatus(r))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                if engine.enginePaused {
                    Image(systemName: "moon.zzz.fill").foregroundStyle(.indigo)
                } else if engine.connected {
                    Circle().fill(Color.green).frame(width: 10, height: 10).pulsing(true)
                } else {
                    Radar()
                }
                Text(engine.enginePaused ? engine.status + (engine.demoMode ? " (demo)" : "")
                     : engine.connected ? (engine.demoMode ? "Live (demo)" : "Live")
                     : (engine.demoMode ? engine.status : (engine.usesWiFi ? wifi.state : ble.state)))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    /// For the manager: how fresh the driver's data is.
    private func remoteStatus(_ r: RemoteInfo) -> String {
        guard let t = r.updated else { return "No data from the driver's phone yet" }
        let ago = t.formatted(.relative(presentation: .named))
        if r.fresh && engine.enginePaused { return "Engine off · updated \(ago)" }
        if r.fresh && engine.connected { return "Live from the driver's phone · updated \(ago)" }
        return "Not live now · last update \(ago)"
    }

    private var pausedRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(remote == nil ? "Engine off, so the app has stopped asking the car for data" : "Engine off",
                  systemImage: "moon.zzz.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.indigo)
            Text(remote == nil
                 ? "This lets the car's computers sleep and saves its battery. The reader's battery voltage is checked every 30 seconds, and reading starts again by itself when the engine starts. Values below are from just before the engine stopped."
                 : "Values below are from just before the engine stopped. They update again when the driver starts the engine.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if remote == nil { HStack {
                Button("Check now") { engine.checkEngineNow() }
                Button("Read anyway (5 min)") { engine.readWhileEngineOff() }
                    .disabled(!engine.connected)
            }
            .buttonStyle(.bordered)
            .font(.caption) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.indigo.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var checkEngineRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "engine.combustion.fill")
                .font(.title2)
                .foregroundStyle(.orange)
                .pulsing(true)
            VStack(alignment: .leading) {
                Text("Check engine light is on").font(.headline)
                Text("See the Codes tab.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.orange.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var waiting: some View {
        VStack(spacing: 14) {
            Radar().scaleEffect(2.2).frame(height: 90)
            Text(waitingText)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

    private var waitingText: String {
        if remote != nil {
            return "No live data from this vehicle yet. It shows here once the driver's phone is connected to the car with Carlume open."
        }
        if engine.carNotAnswering {
            return "The reader is connected, but the car isn't answering.\n\nStart the engine (or switch the ignition fully on) and wait a minute: Carlume tries every OBD protocol, and it keeps checking by itself.\n\nIf it still doesn't answer, the reader may not support this car's protocol, or the car may not share data on its OBD port. Most cars from 2001 on (petrol), 2004 on (diesel) and US cars from 1996 do."
        }
        if engine.demoMode { return "Starting the demo…" }
        if engine.usesWiFi { return "Plug in the Wi-Fi reader, switch the car on and join the reader's Wi-Fi in iPhone Settings." }
        if ble.hasSavedReader { return "Plug in the reader, switch the car on and press the reader's button if it has one." }
        return "Tap the gear button above and choose your reader first."
    }

    // MARK: - Landscape: three columns of cards

    private var landscape: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3),
                  alignment: .leading, spacing: 14) {
            ForEach(visibleCards) { movable($0) }
        }
    }

    // MARK: - Cards

    private var gauges: some View {
        HStack(spacing: 6) {
            DialGauge(title: "Engine speed", value: value("rpm"), unit: "rpm", maxValue: 7000, redFrom: 5500, tint: .purple)
            DialGauge(title: "Speed", value: value("speed").map { Units.shown($0, unit: "km/h").value },
                      unit: Units.speedUnit, maxValue: Units.miles ? 140 : 220, tint: .blue)
        }
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var coolantCard: some View {
        let v = value("coolant")
        let state = TempState(v ?? 0, warn: coolantWarn, danger: coolantDanger)
        return Card(title: "Coolant", icon: "thermometer.medium", tint: state.color, alert: coolantProblem) {
            HStack(alignment: .center, spacing: 12) {
                Thermometer(value: v, warn: coolantWarn, danger: coolantDanger, width: 20, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        RollingNumber(value: v.map(Units.temp), font: .system(size: 34, weight: .bold))
                        Text(Units.tempUnit).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(v == nil ? "–" : state.label)
                        .font(.subheadline.bold())
                        .foregroundStyle(state.color)
                    Text("Warn \(Int(Units.temp(coolantWarn).rounded()))° · stop \(Int(Units.temp(coolantDanger).rounded()))°")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
        }
    }

    private var batteryCard: some View {
        let volts = value("battery_v") ?? value("module_voltage")
        let state = BatteryState(volts: volts, engineRunning: (value("rpm") ?? 0) > 400, chargeMin: batteryRunningMin)
        return Card(title: "Battery", icon: "minus.plus.batteryblock.fill", tint: state.color, alert: batteryProblem) {
            BatteryVisual(volts: volts, state: state)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                RollingNumber(value: volts, decimals: 1)
                Text("V").font(.caption).foregroundStyle(.secondary)
            }
            Text(state.label).font(.caption.bold()).foregroundStyle(state.color)
        }
    }

    private var tripCard: some View {
        let t: Trip? = remote != nil ? remote?.trip : (engine.trips.current ?? engine.trips.trips.last)
        let live: Bool = remote != nil ? (remote?.tripLive ?? false) : (engine.trips.current != nil)
        return NavigationLink {
            if remote == nil { TripsView() } else { Text("The full trip list for this vehicle is in Fleet details.").foregroundStyle(.secondary) }
        } label: {
            Card(title: live ? "This trip" : "Last trip", icon: "road.lanes", tint: .indigo) {
                if let t {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(t.score)").font(.title2.bold().monospacedDigit())
                        Text("/ 100").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("\(Units.distText(t.km)) · \(Int(t.minutes.rounded())) min").font(.caption)
                    if let c = t.cost ?? (live ? t.litres.flatMap { l in TripTracker.fuelPrice.map { l * $0 } } : nil) {
                        Text(Money.amount(c, RegionStore.shared.country.currency)).font(.caption.bold())
                    } else if let f = t.fuelText {
                        Text(f).font(.caption)
                    }
                } else {
                    Text(remote == nil ? "Your drives and their scores show here." : "No trips sent yet.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var healthCard: some View {
        let grade = remote?.batteryGrade ?? engine.battery.grade
        let resting: Double? = remote != nil ? remote?.batteryResting : engine.battery.latestResting
        let usual: Double? = remote != nil ? remote?.usualRunning : engine.learner.usualRunning
        let tint: Color = grade == .weak ? .red : (grade == .fair ? .orange : (grade == .good ? .green : .secondary))
        return Card(title: "Battery health", icon: "minus.plus.batteryblock", tint: tint, alert: grade == .weak) {
            Text(grade.rawValue).font(.title3.bold()).foregroundStyle(grade == .unknown ? Color.secondary : tint)
            if let v = resting {
                Text(String(format: "Rests at %.2f V", v)).font(.caption)
            }
            Text(usual.map { "Usually runs at \(Units.tempText($0))" } ?? "Learning this car's normal")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var serviceCard: some View {
        let p = profile
        let s = p.service
        return Card(title: "Next service", icon: "wrench.and.screwdriver", tint: s.state == .unknown ? .blue : s.color,
                    alert: s.state == .due) {
            if s.state == .unknown {
                Text(remote != nil ? "The driver hasn't added the last service on their phone yet."
                     : p.odometerKm == nil
                     ? "Add the odometer and your last service in Settings > Your vehicle."
                     : "Add your last service in Settings > Your vehicle.")
                    .font(.caption).foregroundStyle(.secondary)
                if remote == nil {
                    Button("Add it") { showSettings = true }
                        .font(.caption.bold())
                }
            } else {
                if let k = s.kmLeft {
                    Text(k <= 0 ? "\(ServiceStatus.km(-k)) over" : ServiceStatus.km(k))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(s.state == .ok ? Color.primary : s.color)
                } else if let d = s.daysLeft {
                    Text(d <= 0 ? "Due now" : "\(d) days")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(s.state == .ok ? Color.primary : s.color)
                }
                if let prog = s.progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.25))
                            Capsule().fill(s.color).frame(width: geo.size.width * prog)
                        }
                    }
                    .frame(height: 6)
                }
                Text(s.state == .due ? "Due now" : (s.state == .soon ? "Due soon" : "To go"))
                    .font(.caption.bold()).foregroundStyle(s.color)
                if let next = s.nextKm {
                    Text("At \(ServiceStatus.km(next))").font(.caption2).foregroundStyle(.secondary)
                }
                if let date = s.nextDate {
                    Text("Or by \(date.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var fuelCard: some View {
        let pct = value("fuel_level")
        return Card(title: "Fuel", icon: "fuelpump.fill", tint: (pct ?? 100) < 12 ? .red : .orange) {
            FuelTank(percent: pct)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                RollingNumber(value: pct)
                Text("%").font(.caption).foregroundStyle(.secondary)
            }
            Text(pct == nil ? "Not reported" : ((pct ?? 0) < 12 ? "Low" : "OK"))
                .font(.caption.bold()).foregroundStyle(.secondary)
        }
    }

    private var engineCard: some View {
        Card(title: "Engine", icon: "engine.combustion", tint: .teal) {
            HStack(alignment: .bottom, spacing: 8) {
                LevelBar(title: "Load", percent: value("load"), tint: .purple, height: 80)
                LevelBar(title: "Throttle", percent: value("throttle"), tint: .blue, height: 80)
                VStack(spacing: 4) {
                    AirflowFan(maf: value("maf"), size: 28)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        RollingNumber(value: value("maf"), decimals: 1, font: .caption.bold())
                        Text("g/s").font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("Air flow").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var trimsCard: some View {
        Card(title: "Fuel mixture", icon: "drop.triangle", tint: .green,
             alert: engine.active.keys.contains { $0.hasPrefix("limit:ltft") }) {
            TrimBar(title: "Short term, bank 1", value: value("stft1"))
            TrimBar(title: "Long term, bank 1", value: value("ltft1"))
            if has("stft2") || has("ltft2") {
                TrimBar(title: "Short term, bank 2", value: value("stft2"))
                TrimBar(title: "Long term, bank 2", value: value("ltft2"))
            }
            Text("Right = engine adding fuel (too much air), left = taking fuel away.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var tempsCard: some View {
        Card(title: "Other temperatures", icon: "thermometer.sun", tint: .orange,
             alert: engine.active["limit:trans_temp"] != nil || engine.active["limit:intake_temp"] != nil) {
            if let r = engine.values["trans_temp"] {
                MiniTemp(title: "Transmission fluid", value: r.value, warn: 105, danger: 115, note: r.note)
            }
            if has("intake_temp") { MiniTemp(title: "Intake air", value: value("intake_temp"), warn: 65, danger: 75) }
            if has("ambient") { MiniTemp(title: "Outside", value: value("ambient"), warn: 50, danger: 60) }
            if has("oil_temp") { MiniTemp(title: "Engine oil", value: value("oil_temp"), warn: 120, danger: 135) }
        }
    }

    private var othersGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 10) {
        }
    }
}

/// The pop-up for one alert. Urgent ones get a red "Urgent!" header.
struct AlertPopupCard: View {
    let alert: AlertGroup
    let more: Int
    var action: AlertActions.Action? = nil
    let close: () -> Void
    let closeAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: alert.isUrgent ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .pulsing(alert.isUrgent)
                Text(alert.isUrgent ? "URGENT!" : "Warning").font(.headline.weight(.heavy))
                Spacer()
                if more > 0 { Text("+\(more) more").font(.caption.bold()).opacity(0.85) }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(alert.level.color.gradient)

            VStack(alignment: .leading, spacing: 8) {
                Text(alert.title).font(.title3.bold())
                if let d = alert.detail { Text(d).font(.subheadline.monospacedDigit()) }
                if !alert.advice.isEmpty {
                    Text(alert.advice).font(.subheadline).foregroundStyle(.secondary)
                }
                if let action {
                    Link(destination: action.url) { Label(action.title, systemImage: action.icon) }
                        .font(.subheadline.bold())
                }
                Text("It stays in the Alerts tab after you close it.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    if more > 0 { Button("Close all", action: closeAll).buttonStyle(.bordered) }
                    Spacer()
                    Button(more > 0 ? "Next" : "OK", action: close)
                        .buttonStyle(.borderedProminent)
                        .tint(alert.level.color)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(alert.level.color, lineWidth: alert.isUrgent ? 3 : 1.5))
        .shadow(radius: 20)
        .frame(maxWidth: 420)
    }
}

/// Something to do about an alert, like finding petrol stations when fuel is low.
enum AlertActions {
    struct Action {
        let title: String
        let icon: String
        let url: URL
    }

    static func action(for alert: AlertGroup) -> Action? {
        guard alert.id == "watch:low_fuel" else { return nil }
        let word = RegionStore.shared.countryCode == "US" ? "gas station" : "petrol station"
        let link = "https://maps.apple.com/?q=" + (word.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "petrol")
        // Maps searches near you itself; Carlume doesn't send it a location.
        return URL(string: link).map { Action(title: "Find \(word)s nearby", icon: "fuelpump.fill", url: $0) }
    }
}

/// Full screen for 30 seconds after a possible crash: the driver can say they're OK before
/// family contacts are told.
/// Shows the crash check over whichever tab is open.
struct CrashOverlayHost: View {
    @EnvironmentObject var engine: MonitorEngine
    var body: some View {
        if let c = engine.crashCheck { CrashCheckView(check: c) }
    }
}

struct CrashCheckView: View {
    let check: MonitorEngine.CrashCheck
    @EnvironmentObject var engine: MonitorEngine

    var body: some View {
        ZStack {
            Color.red.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "car.side.rear.and.collision.and.car.side.front")
                    .font(.system(size: 56)).foregroundStyle(.white)
                    .pulsing(true)
                Text("URGENT! Possible crash").font(.title.bold()).foregroundStyle(.white)
                Text("Are you OK? If you don't answer, your family contacts get an alert with your location in")
                    .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.9))
                Text(timerInterval: Date()...max(check.deadline, Date()), countsDown: true)
                    .font(.system(size: 56, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                Button { engine.cancelCrashAlert() } label: {
                    Text("I'm OK, don't send").font(.title3.bold()).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.red)
                Button { engine.sendCrashAlert() } label: {
                    Text("Send the alert now").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(.white)
            }
            .padding(28)
        }
    }
}

struct Banner: View {
    let finding: Finding

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: finding.level == .danger ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(finding.level.color)
                .pulsing(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(finding.message).font(.headline)
                if !finding.advice.isEmpty {
                    Text(finding.advice).font(.subheadline)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(finding.level.color.opacity(0.18))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(finding.level.color, lineWidth: 1.5))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

struct Tile: View {
    let reading: Reading
    let alert: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(reading.name).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let note = reading.note {
                    Text(note).font(.title3.bold())
                } else {
                    RollingNumber(value: reading.value.map { Units.shown($0, unit: reading.unit).value },
                                  decimals: decimals, font: .title3.bold())
                    Text(Units.shown(0, unit: reading.unit).unit).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.secondarySystemBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(alert ? Color.red : Color.clear, lineWidth: 2))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var decimals: Int {
        guard let v = reading.value else { return 0 }
        return ["rpm", "km/h", "s", "kPa"].contains(reading.unit) || abs(v) >= 100 ? 0 : 1
    }
}
