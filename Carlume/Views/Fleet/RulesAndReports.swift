import SwiftUI
import CoreLocation

// MARK: - Rules a manager sets for the fleet's drivers

/// Speed limit, working hours, area and daily driving time. Drivers' phones pick these up when
/// Carlume opens, and warnings about them reach the manager's Alerts.
struct DriverRulesView: View {
    @ObservedObject var store: FleetStore
    @ObservedObject private var region = RegionStore.shared

    @State private var speedOn = false
    @State private var speed = 100.0
    @State private var hoursOn = false
    @State private var start = Self.time(6, 0)
    @State private var end = Self.time(22, 0)
    @State private var areaOn = false
    @State private var lat: Double?
    @State private var lon: Double?
    @State private var radius = 50.0
    @State private var dailyOn = false
    @State private var dailyHours = 9.0
    @State private var saving = false
    @State private var locating = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Toggle("Speed limit", isOn: $speedOn)
                if speedOn {
                    Stepper("\(kmh(speed))", value: $speed, in: 40...180, step: 5)
                }
            } header: {
                Text("Speed")
            } footer: {
                Text("Drivers get an alert after 3 seconds over it, marked Urgent at 20 over, and you see it in Alerts. A driver's own lower limit still applies.")
            }

            Section {
                Toggle("Working hours", isOn: $hoursOn)
                if hoursOn {
                    DatePicker("From", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: $end, displayedComponents: .hourAndMinute)
                }
            } header: {
                Text("After-hours use")
            } footer: {
                Text("You get an alert when a vehicle is driven outside these hours, by the time on the driver's phone.")
            }

            Section {
                Toggle("Stay inside an area", isOn: $areaOn)
                if areaOn {
                    Button {
                        Task { await useMyLocation() }
                    } label: {
                        Label(locating ? "Finding your location…" : "Use my location as the centre", systemImage: "location.fill")
                    }
                    .disabled(locating)
                    if let lat, let lon {
                        LabeledContent("Centre", value: String(format: "%.4f, %.4f", lat, lon))
                        if let url = URL(string: String(format: "https://maps.apple.com/?ll=%.6f,%.6f&q=Fleet%%20area", lat, lon)) {
                            Link(destination: url) { Label("See it on the map", systemImage: "map") }
                        }
                    }
                    Stepper("Within \(Units.distText(radius))", value: $radius, in: 1...500, step: radius < 20 ? 1 : 10)
                }
            } header: {
                Text("Area")
            } footer: {
                Text("You get an alert when a vehicle goes further than this from the centre. It uses the driver's phone location, so it needs location allowed for Carlume on that phone.")
            }

            Section {
                Toggle("Daily driving limit", isOn: $dailyOn)
                if dailyOn {
                    Stepper("\(DriveLimits.hoursText(dailyHours * 60)) a day", value: $dailyHours, in: 1...16, step: 0.5)
                }
            } header: {
                Text("Driving time")
            } footer: {
                Text("Counts the time each driver's engine runs per day. They get a heads-up 30 minutes before and an urgent alert when they pass it, and so do you. You can give a driver their own limit under Drivers. Check the rules that apply in your country.")
            }

            Section {
                Button(saving ? "Saving…" : "Save rules") { Task { await save() } }
                    .disabled(saving || (areaOn && lat == nil))
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("Drivers' phones pick up new rules the next time Carlume opens.")
            }
        }
        .navigationTitle("Rules for drivers")
        .onAppear(perform: fill)
    }

    private static func time(_ h: Int, _ m: Int) -> Date {
        Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
    }

    private static func minutes(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private func kmh(_ v: Double) -> String {
        let s = Units.shown(v, unit: "km/h")
        return "\(Int(s.value.rounded())) \(s.unit)"
    }

    private func fill() {
        guard let f = store.fleet else { return }
        if let s = f.speed_limit_kmh { speedOn = true; speed = Double(s) }
        if let a = f.work_start_min, let b = f.work_end_min {
            hoursOn = true
            start = Self.time(a / 60, a % 60)
            end = Self.time(b / 60, b % 60)
        }
        if let a = f.area_lat, let b = f.area_lon {
            areaOn = true; lat = a; lon = b
            radius = f.area_radius_km ?? 50
        }
        if let d = f.daily_limit_min { dailyOn = true; dailyHours = Double(d) / 60 }
    }

    @MainActor
    private func useMyLocation() async {
        locating = true
        defer { locating = false }
        let asked = Date()
        LocationWatch.shared.requestOnce()
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let l = LocationWatch.shared.last, l.timestamp >= asked.addingTimeInterval(-60) {
                lat = l.coordinate.latitude
                lon = l.coordinate.longitude
                return
            }
        }
        message = "Couldn't get your location. Check that Carlume is allowed to use it in iPhone Settings."
    }

    @MainActor
    private func save() async {
        guard let f = store.fleet else { return }
        saving = true
        defer { saving = false }
        let none = NSNull() as Any
        let fields: [String: Any] = [
            "speed_limit_kmh": speedOn ? Int(speed) as Any : none,
            "work_start_min": hoursOn ? Self.minutes(start) as Any : none,
            "work_end_min": hoursOn ? Self.minutes(end) as Any : none,
            "area_lat": areaOn ? (lat as Any? ?? none) : none,
            "area_lon": areaOn ? (lon as Any? ?? none) : none,
            "area_radius_km": areaOn ? radius as Any : none,
            "daily_limit_min": dailyOn ? Int((dailyHours * 60).rounded()) as Any : none,
        ]
        do {
            try await Backend.update("fleets?id=eq.\(f.id)", fields)
            await Account.shared.refresh()
            if let updated = Account.shared.fleets.first(where: { $0.id == f.id }) { await store.load(updated) }
            message = "Saved."
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Weekly report card

/// The rows of a report card, used for one driver and for a whole fleet.
struct ReportCardRows: View {
    let report: WeeklyReport
    @ObservedObject private var region = RegionStore.shared

    var body: some View {
        if let s = report.score {
            LabeledContent("Driving score") {
                Text("\(s) / 100").bold().foregroundStyle(s >= 85 ? .green : (s >= 70 ? .orange : .red))
            }
        }
        LabeledContent("Trips", value: "\(report.trips)")
        LabeledContent("Distance", value: Units.distText(report.km))
        LabeledContent("Driving time", value: DriveLimits.hoursText(report.minutes))
        LabeledContent("Harsh acceleration", value: "\(report.harshAccel)")
        LabeledContent("Harsh braking", value: "\(report.harshBrake)")
        LabeledContent("Speeding", value: report.speedingMinutes < 1 && report.speedingMinutes > 0 ? "Under 1 min" : "\(Int(report.speedingMinutes.rounded())) min")
        LabeledContent("Over-revving", value: "\(report.overRevs)")
        LabeledContent("Sharp corners", value: "\(report.sharpTurns)")
        LabeledContent("Idling", value: "\(Int(report.idlePercent.rounded()))% of the time")
        if let l = report.litres { LabeledContent("Fuel used", value: String(format: "%.1f L", l)) }
        if let c = report.cost, let cur = report.currency { LabeledContent("Fuel cost", value: Money.amount(c, cur)) }
    }
}

/// This phone's last 7 days.
struct WeeklyReportView: View {
    @ObservedObject var tracker: TripTracker

    var body: some View {
        let report = WeeklyReport.lastWeek(tracker.trips)
        List {
            if report.trips == 0 {
                Text("No trips in the last 7 days.").foregroundStyle(.secondary)
            } else {
                Section {
                    ReportCardRows(report: report)
                } footer: {
                    Text("Last 7 days. Fuel cost needs your fuel price in Settings > Region. Speeding counts time over your speed limit.")
                }
            }
        }
        .navigationTitle("Weekly report card")
    }
}

/// The fleet's last 7 days, for each driver, from the trips their phones sent.
struct FleetWeeklyReportView: View {
    @ObservedObject var store: FleetStore
    @State private var rows: [TripRowData] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
            if loaded && rows.isEmpty {
                Text("No trips in the last 7 days. Trips arrive from drivers' phones after each drive.")
                    .foregroundStyle(.secondary)
            }
            if !rows.isEmpty {
                Section("Whole fleet") { ReportCardRows(report: WeeklyReport(rows: rows)) }
                ForEach(drivers, id: \.self) { id in
                    Section(id.isEmpty ? "Driver not known" : (store.drivers[id] ?? "Driver")) {
                        ReportCardRows(report: WeeklyReport(rows: rows.filter { ($0.driver_id ?? "") == id }))
                    }
                }
            }
        }
        .navigationTitle("Weekly report card")
        .task { await load() }
        .refreshable { await load() }
    }

    /// Drivers with trips, best score first.
    private var drivers: [String] {
        let ids = Set(rows.map { $0.driver_id ?? "" })
        func score(_ id: String) -> Int { WeeklyReport(rows: rows.filter { ($0.driver_id ?? "") == id }).score ?? 0 }
        return ids.sorted { a, b in score(a) > score(b) }
    }

    @MainActor
    private func load() async {
        let ids = store.vehicles.map(\.id).joined(separator: ",")
        guard !ids.isEmpty else { loaded = true; return }
        let since = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7 * 86400))
        do {
            rows = try await Backend.select("trips?select=*&vehicle_id=in.(\(ids))&started_at=gte.\(since)&order=started_at.desc&limit=2000",
                                            as: TripRowData.self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }
}
