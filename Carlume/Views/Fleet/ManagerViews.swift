import SwiftUI

/// The manager's data for one fleet, refreshed every 30 seconds while on screen.
final class FleetStore: ObservableObject {
    @Published var fleet: Fleet?
    @Published var vehicles: [FleetVehicle] = []
    @Published var status: [String: VehicleStatus] = [:]
    @Published var alerts: [FleetAlert] = []
    @Published var drivers: [String: String] = [:]        // user id -> name
    @Published var todayChecks: [String: [FleetCheck]] = [:]   // vehicle id -> today's check-ins and check-outs
    @Published var error: String?
    @Published var loading = false

    var urgentCount: Int { status.values.filter { $0.status == "urgent" }.count }
    var warningCount: Int { status.values.filter { $0.status == "warning" }.count }

    @MainActor
    func load(_ f: Fleet?) async {
        guard let f else { return }
        fleet = f
        loading = true
        defer { loading = false }
        do {
            vehicles = try await Backend.select("vehicles?select=*&fleet_id=eq.\(f.id)&order=name", as: FleetVehicle.self)
            let ids = vehicles.map(\.id).joined(separator: ",")
            if !ids.isEmpty {
                let st = try await Backend.select("vehicle_status?select=*&vehicle_id=in.(\(ids))", as: VehicleStatus.self)
                status = Dictionary(uniqueKeysWithValues: st.map { ($0.vehicle_id, $0) })
                alerts = try await Backend.select("alerts?select=id,vehicle_id,created_at,level,message,advice&vehicle_id=in.(\(ids))&order=created_at.desc&limit=100",
                                                  as: FleetAlert.self)
                let since = Calendar.current.startOfDay(for: Date()).formatted(.iso8601)
                let checks = try await Backend.select("vehicle_checks?select=*&vehicle_id=in.(\(ids))&created_at=gte.\(since)&order=created_at",
                                                      as: FleetCheck.self)
                todayChecks = Dictionary(grouping: checks, by: \.vehicle_id)
            } else {
                status = [:]
                alerts = []
                todayChecks = [:]
            }
            struct Member: Decodable { let user_id: String }
            let members = try await Backend.select("fleet_members?select=user_id&fleet_id=eq.\(f.id)", as: Member.self)
            let uids = members.map(\.user_id).joined(separator: ",")
            if !uids.isEmpty {
                let people = try await Backend.select("profiles?select=id,full_name,role&id=in.(\(uids))", as: Profile.self)
                drivers = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0.full_name.isEmpty ? "Driver" : $0.full_name) })
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func name(for v: FleetVehicle) -> String { v.name }
    func vehicle(_ id: String) -> FleetVehicle? { vehicles.first { $0.id == id } }
}

/// The manager's app: every vehicle, fleet alerts, and managing vehicles and drivers.
struct FleetHomeView: View {
    @ObservedObject private var account = Account.shared
    @StateObject private var store = FleetStore()
    @State private var fleetIndex = 0
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var fleet: Fleet? { account.fleets.indices.contains(fleetIndex) ? account.fleets[fleetIndex] : account.fleets.first }

    var body: some View {
        TabView {
            NavigationStack { FleetVehiclesView(store: store, fleetPicker: fleetPicker) }
                .tabItem { Label("Vehicles", systemImage: "car.2.fill") }
                .badge(store.urgentCount)
            NavigationStack { FleetAlertsView(store: store) }
                .tabItem { Label("Alerts", systemImage: "bell") }
            NavigationStack { ManageFleetView(store: store) }
                .tabItem { Label("Manage", systemImage: "person.2") }
        }
        .task { await store.load(fleet) }
        .onReceive(timer) { _ in Task { await store.load(fleet) } }
        .onChange(of: fleetIndex) { _, _ in Task { await store.load(fleet) } }
    }

    @ViewBuilder private var fleetPicker: some View {
        if account.fleets.count > 1 {
            Picker("Fleet", selection: $fleetIndex) {
                ForEach(account.fleets.indices, id: \.self) { Text(account.fleets[$0].name).tag($0) }
            }
        }
    }
}

struct FleetVehiclesView<Header: View>: View {
    @ObservedObject var store: FleetStore
    @ObservedObject private var region = RegionStore.shared
    let fleetPicker: Header

    var body: some View {
        List {
            fleetPicker
            if store.vehicles.isEmpty && !store.loading {
                Section {
                    Text("No vehicles yet. Add one in Manage, then give its code to the driver.")
                        .foregroundStyle(.secondary)
                }
            }
            if !store.vehicles.isEmpty {
                Section {
                    HStack {
                        summary("\(store.vehicles.count)", "Vehicles", .primary)
                        summary("\(store.urgentCount)", "Urgent", .red)
                        summary("\(store.warningCount)", "Warnings", .orange)
                    }
                }
            }
            ForEach(store.vehicles) { v in
                NavigationLink {
                    FleetVehicleDetailView(store: store, vehicle: v)
                } label: {
                    VehicleRow(vehicle: v, status: store.status[v.id],
                               driver: v.driver_id.flatMap { store.drivers[$0] },
                               checks: store.todayChecks[v.id] ?? [])
                }
            }
            if let e = store.error { Text(e).font(.footnote).foregroundStyle(.orange) }
        }
        .navigationTitle(store.fleet?.name ?? "Fleet")
        .refreshable { await store.load(store.fleet) }
    }

    private func summary(_ n: String, _ label: String, _ color: Color) -> some View {
        VStack {
            Text(n).font(.title2.bold()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct VehicleRow: View {
    let vehicle: FleetVehicle
    let status: VehicleStatus?
    let driver: String?
    var checks: [FleetCheck] = []

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(status?.color ?? .gray).frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(vehicle.name).font(.headline)
                    if !vehicle.plate.isEmpty { Text(vehicle.plate).font(.caption).foregroundStyle(.secondary) }
                }
                Text(line).font(.caption).foregroundStyle(.secondary)
                if let s = status, !s.codes.isEmpty {
                    Text(s.codes.map(\.code).joined(separator: ", ")).font(.caption.bold()).foregroundStyle(s.color)
                }
                if vehicle.driver_id != nil { shiftLine }
            }
            Spacer()
            if let s = status {
                VStack(alignment: .trailing, spacing: 2) {
                    if s.engine_running && !s.stale { Text("Driving").font(.caption2.bold()).foregroundStyle(.green) }
                    Text(s.updated_at.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// Today's check-in and check-out, at a glance.
    private var shiftLine: some View {
        let last = checks.last
        let problems = checks.reduce(0) { $0 + $1.issue_count }
        let text: String
        let icon: String
        let tint: Color
        if let last {
            let t = last.created_at.formatted(date: .omitted, time: .shortened)
            text = (last.vehicleKind == .checkIn ? "Checked in \(t)" : "Checked out \(t)")
                + (problems > 0 ? " · \(problems) problem\(problems == 1 ? "" : "s")" : "")
            icon = last.vehicleKind.icon
            tint = problems > 0 ? .orange : last.vehicleKind.color
        } else {
            text = "Not checked in today"
            icon = "clock.badge.exclamationmark"
            tint = .secondary
        }
        return Label(text, systemImage: icon).font(.caption2.bold()).foregroundStyle(tint)
    }

    private var line: String {
        var parts: [String] = [driver ?? (vehicle.driver_id == nil ? "No driver yet" : "Driver")]
        if let s = status {
            if let b = s.battery_v { parts.append(String(format: "%.1f V", b)) }
            if let f = s.fuel_pct { parts.append("\(Int(f))% fuel") }
            if let o = s.odometer_km { parts.append(Units.distText(o)) }
        } else {
            parts.append("No data yet")
        }
        return parts.joined(separator: " · ")
    }
}

struct FleetVehicleDetailView: View {
    @ObservedObject var store: FleetStore
    let vehicle: FleetVehicle
    @State private var trips: [TripRowData] = []
    @State private var checks: [FleetCheck] = []

    private var s: VehicleStatus? { store.status[vehicle.id] }

    var body: some View {
        List {
            Section {
                LabeledContent("Status", value: s?.status.capitalized ?? "No data yet")
                LabeledContent("Driver", value: vehicle.driver_id.flatMap { store.drivers[$0] } ?? "None yet")
                if let s {
                    LabeledContent("Last update", value: s.updated_at.formatted(date: .abbreviated, time: .shortened))
                    if let b = s.battery_v { LabeledContent("Battery", value: String(format: "%.1f V", b) + (s.battery_grade.map { " · " + $0 } ?? "")) }
                    if let f = s.fuel_pct { LabeledContent("Fuel", value: "\(Int(f))%") }
                    if let o = s.odometer_km { LabeledContent("Odometer", value: Units.distText(o)) }
                    if let c = s.coolant_c { LabeledContent("Coolant", value: Units.tempText(c)) }
                    if let n = s.next_service { LabeledContent("Service", value: n) }
                    if let m = s.mil_on { LabeledContent("Check engine light", value: m ? "ON" : "off") }
                }
            } header: {
                Text([vehicle.year, vehicle.make, vehicle.model].filter { !$0.isEmpty }.joined(separator: " "))
            }
            if let s, !s.codes.isEmpty {
                Section("Fault codes") {
                    ForEach(s.codes, id: \.self) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(c.code) · \(c.verdict)").font(.headline)
                            Text(c.text).font(.subheadline)
                            if let cost = Diagnosis.cost(for: c.code) {
                                Text("Rough repair cost: \(cost.text)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section("Daily checks") {
                if checks.isEmpty {
                    Text("No check-ins yet. The driver does them from the Live screen.").foregroundStyle(.secondary)
                }
                ForEach(checks) { c in
                    NavigationLink {
                        CheckDetailView(kind: c.vehicleKind, date: c.created_at, title: vehicle.name,
                                        odometer: c.odometer_km, fuel: c.fuel_pct, battery: c.battery_v, codes: c.codes,
                                        answers: c.items, notes: c.notes, shiftMinutes: c.shift_minutes,
                                        driver: c.driver_id.flatMap { store.drivers[$0] })
                    } label: {
                        CheckListRow(kind: c.vehicleKind, date: c.created_at, summary: c.summary,
                                     problems: c.issue_count > 0, who: c.driver_id.flatMap { store.drivers[$0] })
                    }
                }
            }
            let alerts = store.alerts.filter { $0.vehicle_id == vehicle.id }.prefix(20)
            if !alerts.isEmpty {
                Section("Recent warnings") {
                    ForEach(Array(alerts)) { a in AlertRow(alert: a, vehicleName: nil) }
                }
            }
            if !trips.isEmpty {
                Section("Trips") {
                    ForEach(trips) { t in
                        HStack {
                            Text("\(t.score)").font(.headline.monospacedDigit()).frame(width: 36)
                            VStack(alignment: .leading) {
                                Text(t.started_at.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
                                Text("\(Units.distText(t.km)) · \(Int(t.minutes)) min · \(t.harsh_accel + t.harsh_brake) hard events")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let c = t.cost, let cur = t.currency { Text(Money.amount(c, cur)).font(.caption.bold()) }
                        }
                    }
                }
            }
            if let code = vehicle.join_code {
                Section {
                    LabeledContent("Driver code", value: code).font(.body.monospaced())
                    ShareLink(item: "Join \(vehicle.name) in Carlume: sign in as a driver and enter the code \(code).") {
                        Label("Send the code to a driver", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .navigationTitle(vehicle.name)
        .task {
            trips = (try? await Backend.select("trips?select=*&vehicle_id=eq.\(vehicle.id)&order=started_at.desc&limit=30",
                                               as: TripRowData.self)) ?? []
            checks = (try? await Backend.select("vehicle_checks?select=*&vehicle_id=eq.\(vehicle.id)&order=created_at.desc&limit=30",
                                                as: FleetCheck.self)) ?? []
        }
    }
}

struct AlertRow: View {
    let alert: FleetAlert
    let vehicleName: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(alert.color).frame(width: 10, height: 10).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                if let n = vehicleName { Text(n).font(.caption.bold()) }
                Text(alert.message).font(.subheadline)
                Text(alert.created_at.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct FleetAlertsView: View {
    @ObservedObject var store: FleetStore

    var body: some View {
        List {
            if store.alerts.isEmpty { Text("No warnings from your vehicles.").foregroundStyle(.secondary) }
            ForEach(store.alerts) { a in AlertRow(alert: a, vehicleName: store.vehicle(a.vehicle_id)?.name) }
        }
        .navigationTitle("Fleet alerts")
        .refreshable { await store.load(store.fleet) }
    }
}

struct ManageFleetView: View {
    @ObservedObject var store: FleetStore
    @ObservedObject private var account = Account.shared
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                ForEach(store.vehicles) { v in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v.name)
                        Text("Code \(v.join_code ?? "–") · \(v.driver_id.flatMap { store.drivers[$0] } ?? "no driver")")
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) {
                            Task {
                                try? await Backend.delete("vehicles?id=eq.\(v.id)")
                                await store.load(store.fleet)
                            }
                        }
                        Button("New code") {
                            Task {
                                try? await Backend.rpc("new_vehicle_code", ["v": v.id])
                                await store.load(store.fleet)
                            }
                        }
                        .tint(.blue)
                    }
                }
                Button { adding = true } label: { Label("Add a vehicle", systemImage: "plus") }
            } header: {
                Text("Vehicles")
            } footer: {
                Text("Each vehicle has a code. The driver signs in to Carlume as a driver and enters it. Swipe a vehicle for a new code (the old one stops working) or to remove it.")
            }
            if let f = store.fleet {
                Section("Plan") {
                    LabeledContent("Plan", value: (f.plan ?? "free").capitalized)
                    LabeledContent("Vehicles allowed", value: "\(f.vehicle_limit ?? 0)")
                    Text("Change the plan in the Carlume web app.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("Signed in", value: account.email)
                Button("Use this phone in a vehicle (driver view)") { account.switchToDriver() }
                Button("Sign out", role: .destructive) { account.signOut() }
            }
        }
        .navigationTitle("Manage")
        .sheet(isPresented: $adding) { AddFleetVehicleView(store: store) }
    }
}

struct AddFleetVehicleView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: FleetStore
    @State private var name = ""
    @State private var plate = ""
    @State private var make = ""
    @State private var model = ""
    @State private var year = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name, e.g. Van 3", text: $name)
                TextField("Number plate", text: $plate).textInputAutocapitalization(.characters)
                TextField("Make", text: $make)
                TextField("Model", text: $model)
                TextField("Year", text: $year).keyboardType(.numberPad)
                if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
            }
            .navigationTitle("Add a vehicle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await add() } }.disabled(name.isEmpty || saving)
                }
            }
        }
    }

    @MainActor private func add() async {
        guard let f = store.fleet else { return }
        saving = true
        defer { saving = false }
        struct Row: Encodable { let fleet_id, name, plate, make, model, year: String }
        do {
            try await Backend.insert("vehicles", [Row(fleet_id: f.id, name: name, plate: plate, make: make, model: model, year: year)])
            await store.load(f)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
