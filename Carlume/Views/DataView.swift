import SwiftUI

/// "All data": every standard value the car reports, grouped with icons.
/// Values the car doesn't support are listed separately as unavailable.
struct DataView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @EnvironmentObject var engine: MonitorEngine
    @Environment(\.viewerClose) private var viewerClose

    var body: some View {
        NavigationStack {
            List {
                if !engine.vehicleInfo.isEmpty {
                    Section(header: Label("Vehicle", systemImage: "car.side")) {
                        ForEach(engine.vehicleInfo.keys.sorted(), id: \.self) { key in
                            LabeledContent(key, value: engine.vehicleInfo[key] ?? "")
                                .textSelection(.enabled)
                        }
                    }
                }

                if !engine.supportChecked {
                    Section {
                        Text(engine.connected ? "Checking which data the car supports…"
                                              : "Connect the reader (or turn on Demo mode in Settings, the gear on the Live tab). The app then asks the car which data it supports and shows them here.")
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(PIDCategory.allCases) { cat in
                    let defs = OBD.pids.filter { $0.category == cat && engine.supported.contains($0.pid) }
                    if !defs.isEmpty {
                        Section(header: Label(cat.rawValue, systemImage: cat.icon)) {
                            ForEach(defs, id: \.key) { def in
                                DataRow(def: def, reading: engine.values[def.key])
                            }
                        }
                    }
                }

                extrasSection

                if engine.supportChecked {
                    let missing = OBD.pids.filter { !engine.supported.contains($0.pid) }
                    Section(footer: Text("Your car's computer doesn't report these, so the app doesn't ask for them.")) {
                        DisclosureGroup("Not available on this car (\(missing.count))") {
                            ForEach(missing, id: \.key) { def in
                                Label(def.name, systemImage: def.icon)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section(header: Text("What a reader can't show")) {
                    Text("These are the standard OBD-II values (SAE J1979) that every petrol car since 2008 can report. Door, steering, seat-belt, tyre-pressure and similar body data travel on the car's other networks in GM's own format; ELM327-type readers can't read those reliably, so the app doesn't show made-up numbers for them.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("All data")
            .toolbar { ViewerCloseButton(close: viewerClose) }
        }
    }

    @ViewBuilder private var extrasSection: some View {
        if let r = engine.values["trans_temp"] {
            Section(header: Label("GM extras (may not be supported)", systemImage: "wrench.and.screwdriver"),
                    footer: Text("Read with GM's own request (22 1940 to the transmission computer). Not confirmed for the 2019 GCC Acadia; it stops asking if the car doesn't answer.")) {
                HStack {
                    Image(systemName: "gearshape.2.fill").foregroundStyle(.orange).frame(width: 28)
                    Text("Transmission fluid temperature")
                    Spacer()
                    if let note = r.note {
                        Text(note).foregroundStyle(.secondary)
                    } else {
                        RollingNumber(value: r.value.map(Units.temp), font: .body.bold())
                        Text(Units.tempUnit).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        // Tyre pressure isn't part of standard OBD-II. A car that sends it under one of these
        // names shows it; most cars, the 2019 Acadia included, keep it to their own dashboard.
        let tyres = engine.values.filter { $0.key.hasPrefix("tyre_") }.sorted { $0.key < $1.key }
        Section(header: Label("Tyres", systemImage: "circle.circle")) {
            if tyres.isEmpty {
                LabeledContent("Tyre pressure", value: "Not shared by this car")
                Text("Most cars don't send tyre pressures over the OBD reader, so watch the car's own tyre warning light and check them at the petrol station.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(tyres, id: \.key) { item in
                    LabeledContent(item.value.name, value: item.value.value.map { String(format: "%.0f %@", $0, item.value.unit) } ?? "–")
                }
            }
        }
        if let n = engine.values["dtc_count"]?.value {
            Section(header: Label("Fault codes", systemImage: "engine.combustion")) {
                LabeledContent("Check engine light", value: engine.milOn == true ? "ON" : "off")
                LabeledContent("Codes stored (car's count)", value: String(format: "%.0f", n))
            }
        }
    }
}

struct DataRow: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    let def: PIDDef
    let reading: Reading?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: def.icon)
                .font(.body)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(def.name).font(.subheadline)
                Text(String(format: "PID %02X", def.pid)).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if let note = reading?.note {
                Text(note).font(.subheadline.bold()).multilineTextAlignment(.trailing)
            } else if let v = reading?.value {
                RollingNumber(value: Units.shown(v, unit: def.unit).value, decimals: decimals(v), font: .body.bold())
                if !def.unit.isEmpty {
                    Text(Units.shown(v, unit: def.unit).unit).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("…").foregroundStyle(.secondary)
            }
        }
    }

    private func decimals(_ v: Double) -> Int {
        if def.unit == "λ" { return 3 }
        if def.unit == "V" { return 2 }
        if ["rpm", "km/h", "s", "km", "min", "kPa", "Pa", "Nm", ""].contains(def.unit) || abs(v) >= 100 { return 0 }
        return 1
    }

    private var color: Color {
        switch def.category {
        case .engine: return .purple
        case .fuelAir: return .orange
        case .temperatures: return .red
        case .electrical: return .yellow
        case .driving: return .blue
        case .emissions: return .green
        case .diagnostics: return .gray
        }
    }
}
