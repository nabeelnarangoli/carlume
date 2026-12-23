import SwiftUI

// MARK: - Service history

struct ServiceLogView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @ObservedObject private var vehicles = VehicleStore.shared
    @State private var adding = false
    @State private var share: SharePayload?

    private var records: [ServiceRecord] { vehicles.profile.serviceLog.sorted { $0.date > $1.date } }

    var body: some View {
        List {
            if records.isEmpty {
                Section {
                    Text("No services saved yet. Tap \"I just had a service\" after a service, or add past ones with +.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(records) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.date.formatted(date: .abbreviated, time: .omitted)).font(.headline)
                            Text(r.note)
                            HStack(spacing: 12) {
                                if let km = r.km { Text(Units.distText(km)) }
                                if let h = r.engineHours { Text("\(Int(h)) engine hours") }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { idx in
                        let ids = idx.map { records[$0].id }
                        vehicles.profile.serviceLog.removeAll { ids.contains($0.id) }
                    }
                } footer: {
                    Text("A full service history helps when you sell the car. Share it as a spreadsheet file with the button at the top.")
                }
            }
        }
        .navigationTitle("Service history")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    if let url = ServiceRecord.csv(vehicles.profile.serviceLog, car: vehicles.profile) {
                        share = SharePayload(items: [url])
                    }
                } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(records.isEmpty)
                Button { adding = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .sheet(isPresented: $adding) { AddServiceView() }
    }
}

struct AddServiceView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vehicles = VehicleStore.shared
    @State private var date = Date()
    @State private var kmText = ""
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                HStack {
                    Text("Odometer (\(Units.distUnit))")
                    TextField("Optional", text: $kmText).multilineTextAlignment(.trailing).keyboardType(.numberPad)
                }
                TextField("What was done", text: $note)
            }
            .navigationTitle("Add a past service")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let km = Double(kmText.replacingOccurrences(of: ",", with: "")).map(Units.toKm)
                        vehicles.profile.serviceLog.append(ServiceRecord(date: date, km: km, engineHours: nil,
                                                                         note: note.isEmpty ? "Service" : note))
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Trips

struct TripsView: View {
    @EnvironmentObject var engine: MonitorEngine
    @ObservedObject private var vehicles = VehicleStore.shared
    @State private var share: SharePayload?

    var body: some View {
        TripsList(tracker: engine.trips, share: $share, car: vehicles.profile)
            .navigationTitle("Trips")
            .sheet(item: $share) { ShareSheet(items: $0.items) }
    }
}

private struct TripsList: View {
    @ObservedObject private var region = RegionStore.shared
    @ObservedObject var tracker: TripTracker
    @Binding var share: SharePayload?
    let car: VehicleProfile

    private var recent: [Trip] { tracker.trips.reversed() }
    private var week: [Trip] { tracker.trips.filter { Date().timeIntervalSince($0.start) < 7 * 86400 } }

    var body: some View {
        List {
            if !week.isEmpty {
                Section("Last 7 days") {
                    NavigationLink { WeeklyReportView(tracker: tracker) } label: {
                        Label("Weekly report card", systemImage: "chart.bar.doc.horizontal")
                    }
                    LabeledContent("Trips", value: "\(week.count)")
                    LabeledContent("Distance", value: Units.distText(week.reduce(0) { $0 + $1.km }))
                    LabeledContent("Average score", value: "\(week.reduce(0) { $0 + $1.score } / week.count)")
                    let costs = week.compactMap(\.cost)
                    if !costs.isEmpty, let cur = week.last?.currency {
                        LabeledContent("Fuel cost", value: Money.amount(costs.reduce(0, +), cur))
                    }
                }
            }
            if recent.isEmpty {
                Section {
                    Text("Trips appear here after each drive of 2 minutes or more with the reader connected.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(recent) { TripRow(trip: $0) }
                } footer: {
                    Text("The score starts at 100 and drops for hard acceleration, hard braking, long idling and high revs. Fuel is worked out from the car's own fuel rate or its air flow, so treat it as an estimate. Set the fuel price in Settings > Region to see costs.")
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    if let url = tracker.csv(car: car) { share = SharePayload(items: [url]) }
                } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(tracker.trips.isEmpty)
            }
        }
    }
}

struct TripRow: View {
    let trip: Trip

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(color.opacity(0.25), lineWidth: 5)
                Circle().trim(from: 0, to: Double(trip.score) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(trip.score)").font(.subheadline.bold().monospacedDigit())
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.start.formatted(date: .abbreviated, time: .shortened)).font(.subheadline.bold())
                Text("\(Units.distText(trip.km)) · \(Int(trip.minutes.rounded())) min · idle \(Int(trip.idlePercent))%")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if let f = trip.fuelText { Text(f) }
                    if let e = trip.economyText { Text(e) }
                    if let c = trip.cost, let cur = trip.currency { Text(Money.amount(c, cur)).bold() }
                }
                .font(.caption)
                if trip.harshAccel + trip.harshBrake > 0 {
                    Text("\(trip.harshAccel) hard starts · \(trip.harshBrake) hard stops")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var color: Color { trip.score >= 85 ? .green : (trip.score >= 65 ? .orange : .red) }
}
