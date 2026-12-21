import SwiftUI

struct CodesView: View {
    @ObservedObject private var region = RegionStore.shared   // redraw when units or country change
    @EnvironmentObject var engine: MonitorEngine
    @Environment(\.viewerClose) private var viewerClose
    @State private var share: SharePayload?
    @State private var making = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "engine.combustion.fill")
                            .foregroundStyle(engine.milOn == true ? Color.orange : Color.secondary)
                            .pulsing(engine.milOn == true)
                        Text("Check engine light")
                        Spacer()
                        Text(engine.milOn == nil ? "–" : (engine.milOn! ? "ON" : "off"))
                            .bold()
                            .foregroundStyle(engine.milOn == true ? Color.red : Color.secondary)
                    }
                    if let checked = engine.codesChecked {
                        Text("Checked \(checked.formatted(date: .omitted, time: .shortened)), every 30 seconds while connected")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if engine.codesChecked != nil && engine.codes.isEmpty {
                    Section { Text("No fault codes 👍") }
                }
                if let v = Diagnosis.overall(engine.codes) {
                    Section(header: Text("Safe to drive?")) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: v.icon).font(.title2).foregroundStyle(v.color)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(v.title).font(.headline).foregroundStyle(v.color)
                                Text(v.explanation).font(.subheadline)
                                if v == .stopNow {
                                    Text("If you're in danger, call \(RegionStore.shared.country.emergency).")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                ForEach(["stored", "pending", "permanent"], id: \.self) { kind in
                    let list = engine.codes.filter { $0.kind == kind }
                    if !list.isEmpty {
                        Section(header: Text(title(kind)), footer: Text(footer(kind))) {
                            ForEach(list) { code in CodeRow(code: code) }
                        }
                    }
                }
                if !engine.freezeFrame.isEmpty {
                    Section(header: Label(freezeTitle, systemImage: "camera.metering.center.weighted"),
                            footer: Text("What the engine was doing at the moment the code was stored. Useful for your mechanic.")) {
                        ForEach(engine.freezeFrame) { item in
                            LabeledContent(item.name, value: item.value)
                        }
                    }
                }
                Section(header: Text("Checks")) {
                    NavigationLink { InspectionView() } label: {
                        Label("Ready for the \(InspectionRule.forCountry(region.countryCode, modelYear: nil).testName)?",
                              systemImage: "checkmark.seal")
                    }
                    NavigationLink { UsedCarCheckView() } label: {
                        Label("Used-car check: codes cleared recently?", systemImage: "car.2")
                    }
                    NavigationLink { RecallsView() } label: {
                        Label("Safety recalls", systemImage: "exclamationmark.shield")
                    }
                }
                Section {
                    Text("This app only reads codes. It can't clear them; that's done after the repair, by your mechanic. Repair costs are rough ranges for your country, not quotes.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Fault codes")
            .toolbar {
                ViewerCloseButton(close: viewerClose)
                ToolbarItem(placement: .navigationBarTrailing) {
                    if engine.remote == nil {
                    Button {
                        making = true
                        DispatchQueue.main.async {
                            if let url = MechanicReport.make(engine: engine) { share = SharePayload(items: [url]) }
                            making = false
                        }
                    } label: {
                        if making { ProgressView() } else { Label("Report for mechanic", systemImage: "doc.richtext") }
                    }
                    }
                }
            }
            .sheet(item: $share) { ShareSheet(items: $0.items) }
        }
    }

    private var freezeTitle: String {
        if let code = engine.freezeCode { return "Freeze frame for " + code }
        return "Freeze frame"
    }

    private func title(_ kind: String) -> String {
        ["stored": "Stored", "pending": "Pending (early warning)", "permanent": "Permanent"][kind] ?? kind
    }

    private func footer(_ kind: String) -> String {
        switch kind {
        case "stored": return "Confirmed faults. These usually turn on the check engine light."
        case "pending": return "Seen once but not confirmed yet. This is the early warning: act before it becomes a stored code."
        default: return "Stay until the car's computer confirms the repair over several drives."
        }
    }
}

struct CodeRow: View {
    let code: DTCInfo
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(code.code).font(.system(.headline, design: .monospaced))
                Text(code.severity.rawValue.uppercased())
                    .font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(code.severity.color.opacity(0.2))
                    .foregroundStyle(code.severity.color)
                    .clipShape(Capsule())
                    .pulsing(code.severity == .high)
            }
            Text(code.text)
            let verdict = Diagnosis.verdict(for: code)
            Label(verdict.title, systemImage: verdict.icon)
                .font(.subheadline.bold())
                .foregroundStyle(verdict.color)
            Text(code.advice).font(.subheadline).foregroundStyle(.secondary)
            if let cost = Diagnosis.cost(for: code.code) {
                Text("Rough repair cost: \(cost.text), usually \(cost.what)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
