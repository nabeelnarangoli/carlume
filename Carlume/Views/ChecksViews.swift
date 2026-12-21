import SwiftUI

// MARK: - Inspection readiness

struct InspectionView: View {
    @EnvironmentObject var engine: MonitorEngine
    @ObservedObject private var region = RegionStore.shared
    @ObservedObject private var vehicles = VehicleStore.shared

    private var rule: InspectionRule {
        InspectionRule.forCountry(region.countryCode, modelYear: Int((engine.remote?.profile ?? vehicles.profile).year))
    }
    private var readiness: Readiness? { Readiness(engine.monitorBytes) }
    private var stored: Int { engine.codes.filter { $0.kind == "stored" }.count }

    var body: some View {
        List {
            Section {
                switch InspectionResult.check(readiness, storedCodes: stored, rule: rule) {
                case .ready:
                    Label("Looks ready for the \(rule.testName)", systemImage: "checkmark.seal.fill")
                        .font(.headline).foregroundStyle(.green)
                case .notReady(let problems):
                    Label("Not ready yet", systemImage: "xmark.seal.fill")
                        .font(.headline).foregroundStyle(.orange)
                    ForEach(problems, id: \.self) { Text($0).font(.subheadline) }
                case .unknown:
                    Label("Connect to the car to check", systemImage: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(rule.note + " This is a guide from your car's own self-tests; the testing centre decides. Change the country in Settings > Region.")
            }
            MonitorsSection(readiness: readiness)
        }
        .navigationTitle("Inspection check")
    }
}

struct MonitorsSection: View {
    let readiness: Readiness?

    var body: some View {
        if let r = readiness {
            Section {
                ForEach(r.monitors) { m in
                    HStack {
                        Text(m.name)
                        Spacer()
                        Text(m.complete ? "Complete" : "Not complete")
                            .foregroundStyle(m.complete ? Color.green : Color.orange)
                    }
                }
            } header: {
                Text("Self-tests (readiness monitors)")
            } footer: {
                Text("The engine computer runs these while you drive. After a battery change or codes being cleared, they start again and take a few days of normal driving to complete.")
            }
        }
    }
}

// MARK: - Used-car check

struct UsedCarCheckView: View {
    @EnvironmentObject var engine: MonitorEngine

    private var readiness: Readiness? { Readiness(engine.monitorBytes) }
    private func v(_ key: String) -> Double? { engine.values[key]?.value }

    var body: some View {
        let result = UsedCarCheck.check(readiness, distanceSinceClearKm: v("dist_cleared"),
                                        warmupsSinceClear: v("warmups"), minutesSinceClear: v("time_cleared"))
        List {
            Section {
                if let result {
                    if result.suspicious {
                        Label("Codes may have been cleared recently", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline).foregroundStyle(.orange)
                        ForEach(result.reasons, id: \.self) { Text($0).font(.subheadline) }
                        Text("Ask the seller whether the battery was changed or codes were cleared, and why. A hidden fault can come back within a few days of driving.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Label("No sign of codes being cleared recently", systemImage: "checkmark.circle.fill")
                            .font(.headline).foregroundStyle(.green)
                    }
                } else {
                    Label("Connect to the car to check", systemImage: "questionmark.circle").foregroundStyle(.secondary)
                }
            } footer: {
                Text("For buying a used car: plug the reader in, start the engine and open this screen. The values below arrive within about half a minute. Nothing is changed in the car.")
            }
            Section("Since the codes were last cleared") {
                row("Distance driven", v("dist_cleared").map { Units.distText($0) })
                row("Engine warm-ups", v("warmups").map { "\(Int($0))" })
                row("Engine running time", v("time_cleared").map { "\(Int(($0 / 60).rounded())) h" })
                row("Driven with the check engine light on", v("dist_mil").map { Units.distText($0) })
            }
            MonitorsSection(readiness: readiness)
        }
        .navigationTitle("Used-car check")
    }

    private func row(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value ?? "Not reported").foregroundStyle(value == nil ? .secondary : .primary)
        }
    }
}

// MARK: - Recalls

/// Looks up safety recalls in the US government's public database (NHTSA). Only the
/// make, model and year go out, never the VIN or anything else.
struct RecallsView: View {
    @EnvironmentObject var engine: MonitorEngine
    @ObservedObject private var vehicles = VehicleStore.shared
    @ObservedObject private var region = RegionStore.shared
    @State private var loading = false
    @State private var recalls: [Recall]?
    @State private var error: String?

    struct Recall: Identifiable, Decodable {
        let NHTSACampaignNumber: String?
        let Component: String?
        let Summary: String?
        let Consequence: String?
        let Remedy: String?
        let ReportReceivedDate: String?
        var id: String { (NHTSACampaignNumber ?? "") + (Component ?? "") }
    }
    private struct Answer: Decodable { let results: [Recall]? }

    private var p: VehicleProfile { engine.remote?.profile ?? vehicles.profile }

    var body: some View {
        List {
            Section {
                LabeledContent("Vehicle", value: p.title.isEmpty ? "Not set" : p.title)
                Button {
                    Task { await load() }
                } label: {
                    HStack {
                        Text("Check for recalls")
                        if loading { Spacer(); ProgressView() }
                    }
                }
                .disabled(loading || p.make.isEmpty || p.model.isEmpty || Int(p.year) == nil)
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            } footer: {
                Text(footer)
            }
            if let recalls {
                if recalls.isEmpty {
                    Section { Text("No recalls found for this make, model and year.") }
                } else {
                    Section("\(recalls.count) recall\(recalls.count == 1 ? "" : "s")") {
                        ForEach(recalls) { r in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(r.Component?.capitalized ?? "Recall").font(.headline)
                                if let n = r.NHTSACampaignNumber { Text("Campaign \(n)").font(.caption).foregroundStyle(.secondary) }
                                if let s = r.Summary { Text(s).font(.subheadline) }
                                if let rem = r.Remedy { Text("Fix: " + rem).font(.footnote).foregroundStyle(.secondary) }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
        .navigationTitle("Safety recalls")
    }

    private var footer: String {
        var t = "Uses the US government's free recall database (NHTSA). It lists recalls for cars sold in the US, by make, model and year; only those three go out. Recalls are fixed free at a dealer."
        if region.countryCode != "US" {
            t += " Cars sold in \(region.country.name) can have different recalls, so also ask a dealer of the brand to check your VIN."
        }
        switch region.countryCode {
        case "GB": t += " In the UK, the DVSA vehicle recall checker covers UK cars."
        case "CA": t += " In Canada, Transport Canada keeps the recall list for Canadian cars."
        case "AU": t += " In Australia, the ACCC product safety site lists vehicle recalls."
        default: break
        }
        return t
    }

    @MainActor private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        var c = URLComponents(string: "https://api.nhtsa.gov/recalls/recallsByVehicle")!
        c.queryItems = [URLQueryItem(name: "make", value: p.make), URLQueryItem(name: "model", value: p.model),
                        URLQueryItem(name: "modelYear", value: p.year)]
        do {
            let (data, _) = try await URLSession.shared.data(from: c.url!)
            recalls = try JSONDecoder().decode(Answer.self, from: data).results ?? []
        } catch {
            self.error = "Couldn't reach the recall database. Check the internet connection and try again."
        }
    }
}
