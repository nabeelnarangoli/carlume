import SwiftUI
import Combine

/// The manager's data for one fleet, refreshed every 30 seconds while on screen.
final class FleetStore: ObservableObject {
    @Published var fleet: Fleet?
    @Published var vehicles: [FleetVehicle] = []
    @Published var status: [String: VehicleStatus] = [:]
    @Published var alerts: [FleetAlert] = []
    @Published var drivers: [String: String] = [:]        // user id -> name
    @Published var todayChecks: [String: [FleetCheck]] = [:]   // vehicle id -> today's check-ins and check-outs
    @Published var people: [FleetPerson] = []                 // drivers and managers of this fleet
    @Published var incidents: [Incident] = []
    @Published var documents: [FleetDocument] = []

    var openIncidents: Int { incidents.filter { $0.status != "resolved" }.count }
    var docsDue: Int { documents.filter { $0.state == .soon || $0.state == .expired }.count }

    func ownerName(_ d: FleetDocument) -> String {
        if d.owner_type == "vehicle" { return vehicles.first { $0.id == d.vehicle_id }?.name ?? "Vehicle" }
        return d.driver_id.flatMap { drivers[$0] } ?? "Driver"
    }
    @Published var error: String?
    @Published var loading = false

    var urgentCount: Int { status.values.filter { $0.status == "urgent" }.count }
    var warningCount: Int { status.values.filter { $0.status == "warning" }.count }

    @MainActor
    func load(_ f: Fleet?) async {
        guard let f else { return }
        fleet = f
        WeeklyReport.scheduleFleetReminder(fleetName: f.name)
        loading = true
        defer { loading = false }
        do {
            vehicles = try await Backend.select("vehicles?select=*&fleet_id=eq.\(f.id)&order=name", as: FleetVehicle.self)
            let ids = vehicles.map(\.id).joined(separator: ",")
            if !ids.isEmpty {
                let st = try await Backend.select("vehicle_status?select=\(VehicleStatus.listColumns)&vehicle_id=in.(\(ids))", as: VehicleStatus.self)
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
            struct Member: Decodable { let user_id: String; let role: String }
            struct Person: Decodable { let id: String; let full_name: String; let email: String }
            let members = try await Backend.select("fleet_members?select=user_id,role&fleet_id=eq.\(f.id)", as: Member.self)
            let uids = members.map(\.user_id).joined(separator: ",")
            if !uids.isEmpty {
                let found = try await Backend.select("profiles?select=id,full_name,email&id=in.(\(uids))", as: Person.self)
                let byID = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
                drivers = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.full_name.isEmpty ? "Driver" : $0.full_name) })
                people = members.map { m in
                    FleetPerson(id: m.user_id, name: byID[m.user_id]?.full_name ?? "", role: m.role,
                                login: Backend.shownLogin(byID[m.user_id]?.email ?? ""),
                                vehicleID: vehicles.first { $0.driver_id == m.user_id }?.id)
                }
                .sorted { ($0.role, $0.name) < ($1.role, $1.name) }
            } else {
                people = []
            }
            incidents = try await Backend.select("incidents?select=*&fleet_id=eq.\(f.id)&order=happened_at.desc&limit=200", as: Incident.self)
            documents = try await Backend.select("documents?select=*&fleet_id=eq.\(f.id)&order=expires_on.asc.nullslast", as: FleetDocument.self)
            DocReminders.schedule(documents) { [weak self] d in self?.ownerName(d) ?? "" }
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
            NavigationStack { FleetIncidentsView(store: store) }
                .tabItem { Label("Incidents", systemImage: "exclamationmark.bubble") }
                .badge(store.openIncidents)
            NavigationStack { FleetDocumentsView(store: store) }
                .tabItem { Label("Documents", systemImage: "folder") }
                .badge(store.docsDue)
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
    @State private var watching: FleetVehicle?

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
                // Opens the same screens the driver sees, with Fleet details one tap away.
                Button { watching = v } label: {
                    HStack {
                        VehicleRow(vehicle: v, status: store.status[v.id],
                                   driver: v.driver_id.flatMap { store.drivers[$0] },
                                   checks: store.todayChecks[v.id] ?? [])
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let e = store.error { Text(e).font(.footnote).foregroundStyle(.orange) }
        }
        .navigationTitle(store.fleet?.name ?? "Fleet")
        .refreshable { await store.load(store.fleet) }
        .fullScreenCover(item: $watching) { v in FleetLiveView(store: store, vehicle: v) }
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
    @State private var addingDriver = false
    @State private var editing: FleetPerson?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                ForEach(store.people.filter { $0.role == "driver" }) { p in
                    Button { editing = p } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.fill").font(.title2).foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name.isEmpty ? "Driver" : p.name).foregroundStyle(.primary)
                                Text("ID \(p.login) · \(p.vehicleID.flatMap { id in store.vehicles.first { $0.id == id }?.name } ?? "no vehicle")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                Button { addingDriver = true } label: { Label("Add a driver", systemImage: "person.badge.plus") }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
            } header: {
                Text("Drivers")
            } footer: {
                Text("Make a login for each driver and give them the driver ID and password. They pick Driver on the Carlume start screen and sign in; the vehicle you choose is linked straight away.")
            }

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
                                _ = try? await Backend.rpc("new_vehicle_code", ["v": v.id])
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
                Text("Drivers you add above are linked to their vehicle for you. A driver with their own account can join with the vehicle's code instead. Swipe a vehicle for a new code (the old one stops working) or to remove it.")
            }
            Section("Rules for drivers") {
                NavigationLink { DriverRulesView(store: store) } label: {
                    Label("Speed, hours, area and driving time", systemImage: "list.bullet.rectangle.portrait")
                }
            }
            Section("Reports") {
                NavigationLink { FleetWeeklyReportView(store: store) } label: {
                    Label("Weekly report card", systemImage: "chart.bar.doc.horizontal")
                }
                NavigationLink { AttendanceView(store: store) } label: {
                    Label("Driver attendance", systemImage: "calendar.badge.clock")
                }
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
        .sheet(isPresented: $addingDriver) { AddDriverView(store: store) }
        .sheet(item: $editing) { p in DriverDetailView(store: store, person: p) }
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
    @State private var vin = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Van 3", text: $name)
                    TextField("Number plate", text: $plate).textInputAutocapitalization(.characters)
                    TextField("Make", text: $make)
                    TextField("Model", text: $model)
                    TextField("Year", text: $year).keyboardType(.numberPad)
                }
                Section {
                    TextField("17-character VIN (optional)", text: $vin)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    VINCaptureRows(vin: $vin)
                    let o = VINDecoder.offline(vin)
                    if vin.count == 17, o.valid, make.isEmpty || year.isEmpty {
                        Button("Fill in maker and year from the VIN") {
                            if make.isEmpty, let m = o.make { make = m }
                            if year.isEmpty, let y = o.year { year = String(y) }
                        }
                    }
                } header: {
                    Text("VIN")
                }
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
        struct Row: Encodable { let fleet_id, name, plate, make, model, year, vin: String }
        do {
            try await Backend.insert("vehicles", [Row(fleet_id: f.id, name: name, plate: plate, make: make, model: model, year: year,
                                                       vin: vin.uppercased().trimmingCharacters(in: .whitespaces))])
            await store.load(f)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}


// MARK: - Drivers made by the manager

struct FleetPerson: Identifiable, Hashable {
    let id: String
    let name: String
    let role: String
    let login: String
    let vehicleID: String?
}

/// A long, easy-to-read password the manager can hand to a driver.
enum PasswordMaker {
    static func make() -> String {
        let letters = Array("abcdefghjkmnpqrstuvwxyz")
        let digits = Array("23456789")
        var rng = SystemRandomNumberGenerator()
        let word = { (n: Int) in String((0..<n).map { _ in letters.randomElement(using: &rng)! }) }
        return word(4).capitalized + "-" + word(4) + "-" + String((0..<4).map { _ in digits.randomElement(using: &rng)! })
    }
}

struct AddDriverView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: FleetStore
    @State private var name = ""
    @State private var login = ""
    @State private var password = PasswordMaker.make()
    @State private var vehicleID: String?
    @State private var saving = false
    @State private var error: String?
    @State private var made: (login: String, password: String)?

    var body: some View {
        NavigationStack {
            Form {
                if let made {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("\(name) can sign in now", systemImage: "checkmark.seal.fill")
                                .font(.headline).foregroundStyle(.green)
                            LabeledContent("Driver ID", value: made.login).font(.body.monospaced())
                            LabeledContent("Password", value: made.password).font(.body.monospaced())
                        }
                        ShareLink(item: "Your Carlume login\nOpen Carlume, tap Driver, and sign in with:\nDriver ID: \(made.login)\nPassword: \(made.password)") {
                            Label("Send the login to the driver", systemImage: "square.and.arrow.up")
                        }
                    } footer: {
                        Text("Carlume doesn't show this password again. You can set a new one from the driver's page.")
                    }
                } else {
                    Section {
                        TextField("Driver's name", text: $name).textContentType(.name)
                        TextField("Driver ID, e.g. ahmed.van3, or an email", text: $login)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        HStack {
                            TextField("Password", text: $password).font(.body.monospaced())
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button { password = PasswordMaker.make() } label: { Image(systemName: "arrow.clockwise") }
                                .accessibilityLabel("Make a new password")
                        }
                    } footer: {
                        Text("At least 8 characters. Give the driver ID and password to the driver.")
                    }
                    Section("Vehicle") {
                        Picker("Drives", selection: $vehicleID) {
                            Text("None yet").tag(String?.none)
                            ForEach(store.vehicles) { v in Text(v.name).tag(Optional(v.id)) }
                        }
                    }
                    if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
                }
            }
            .navigationTitle(made == nil ? "Add a driver" : "Driver added")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if made == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { Task { await add() } }
                            .disabled(name.isEmpty || login.count < 3 || password.count < 8 || saving)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    @MainActor private func add() async {
        guard let f = store.fleet else { return }
        saving = true
        defer { saving = false }
        var body: [String: Any] = ["action": "create", "fleet_id": f.id, "full_name": name,
                                   "login": login.trimmingCharacters(in: .whitespaces).lowercased(), "password": password]
        if let vehicleID { body["vehicle_id"] = vehicleID }
        do {
            try await Backend.function("manage-driver", body)
            made = (login.trimmingCharacters(in: .whitespaces).lowercased(), password)
            await store.load(f)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct DriverDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: FleetStore
    let person: FleetPerson
    @State private var vehicleID: String?
    @State private var newPassword: String?
    @State private var working = false
    @State private var message: String?
    @State private var confirmRemove = false
    @State private var ownLimit = false
    @State private var limitHours = 9.0
    @State private var limitLoaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name", value: person.name.isEmpty ? "Driver" : person.name)
                    LabeledContent("Driver ID", value: person.login).font(.body.monospaced())
                }
                Section("Vehicle") {
                    Picker("Drives", selection: $vehicleID) {
                        Text("None").tag(String?.none)
                        ForEach(store.vehicles) { v in Text(v.name).tag(Optional(v.id)) }
                    }
                    .onChange(of: vehicleID) { _, new in
                        guard new != person.vehicleID else { return }
                        Task { await call(["action": "assign", "vehicle_id": new.map { $0 as Any } ?? NSNull()], done: "Vehicle changed.") }
                    }
                }
                Section {
                    if let newPassword {
                        LabeledContent("New password", value: newPassword).font(.body.monospaced())
                        ShareLink(item: "Your new Carlume password\nDriver ID: \(person.login)\nPassword: \(newPassword)") {
                            Label("Send it to the driver", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button { Task {
                            let p = PasswordMaker.make()
                            if await call(["action": "reset_password", "password": p], done: "Password changed.") { newPassword = p }
                        } } label: { Label("Set a new password", systemImage: "key.fill") }
                    }
                } footer: {
                    Text("The old password stops working straight away.")
                }
                Section {
                    Toggle("Own daily driving limit", isOn: $ownLimit)
                    if ownLimit {
                        Stepper("\(DriveLimits.hoursText(limitHours * 60)) a day", value: $limitHours, in: 1...16, step: 0.5)
                    }
                    Button("Save driving limit") { Task { await saveLimit() } }
                        .disabled(!limitLoaded)
                } header: {
                    Text("Daily driving limit")
                } footer: {
                    Text(limitFooter)
                }
                Section {
                    Button("Remove from the fleet", role: .destructive) { confirmRemove = true }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            .disabled(working)
            .navigationTitle(person.name.isEmpty ? "Driver" : person.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { vehicleID = person.vehicleID }
            .task { await loadLimit() }
            .confirmationDialog("Remove \(person.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove driver", role: .destructive) {
                    Task { if await call(["action": "remove"], done: "Removed.") { dismiss() } }
                }
            } message: {
                Text("Their phone stops reporting for your vehicles. A login you made for them stops working.")
            }
        }
    }

    private struct MemberLimit: Decodable { let daily_limit_min: Int? }

    private var limitFooter: String {
        let fleetPart: String
        if let m = store.fleet?.daily_limit_min {
            fleetPart = "Without their own limit, the fleet's \(DriveLimits.hoursText(Double(m))) applies (Manage > Rules for drivers)."
        } else {
            fleetPart = "The fleet has no daily limit set (Manage > Rules for drivers)."
        }
        return fleetPart + " They get a heads-up 30 minutes before the limit, and you get an urgent alert if they pass it."
    }

    @MainActor
    private func loadLimit() async {
        guard let f = store.fleet else { return }
        if let m = try? await Backend.select("fleet_members?select=daily_limit_min&fleet_id=eq.\(f.id)&user_id=eq.\(person.id)",
                                             as: MemberLimit.self).first {
            ownLimit = m.daily_limit_min != nil
            limitHours = Double(m.daily_limit_min ?? f.daily_limit_min ?? 540) / 60
        }
        limitLoaded = true
    }

    @MainActor
    private func saveLimit() async {
        guard let f = store.fleet else { return }
        working = true
        defer { working = false }
        do {
            try await Backend.update("fleet_members?fleet_id=eq.\(f.id)&user_id=eq.\(person.id)",
                                     ["daily_limit_min": ownLimit ? Int((limitHours * 60).rounded()) as Any : NSNull() as Any])
            message = "Driving limit saved. Their phone picks it up the next time Carlume opens."
        } catch {
            message = error.localizedDescription
        }
    }

    @MainActor @discardableResult
    private func call(_ extra: [String: Any], done: String) async -> Bool {
        guard let f = store.fleet else { return false }
        working = true
        defer { working = false }
        var body = extra
        body["fleet_id"] = f.id
        body["user_id"] = person.id
        do {
            try await Backend.function("manage-driver", body)
            message = done
            await store.load(f)
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
}
