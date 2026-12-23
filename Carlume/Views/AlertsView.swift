import SwiftUI

struct AlertsView: View {
    @EnvironmentObject var engine: MonitorEngine
    @Environment(\.viewerClose) private var viewerClose

    var body: some View {
        NavigationStack {
            List {
                let now = AlertGroup.from(engine.active)
                if !now.isEmpty {
                    Section("Right now") {
                        ForEach(now) { g in
                            VStack(alignment: .leading, spacing: 4) {
                                UrgencyTag(level: g.level)
                                Text(g.title).font(.headline)
                                if let d = g.detail { Text(d).font(.subheadline.monospacedDigit()) }
                                if !g.advice.isEmpty {
                                    Text(g.advice).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(g.level.color.opacity(g.isUrgent ? 0.16 : 0.08))
                        }
                    }
                }
                Section(now.isEmpty ? "" : "Earlier") {
                if engine.alerts.isEmpty {
                    Text("No alerts yet.").foregroundStyle(.secondary)
                }
                ForEach(engine.alerts) { a in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            if a.level == .info {
                                Circle().fill(a.level.color).frame(width: 8, height: 8)
                            } else {
                                UrgencyTag(level: a.level)
                            }
                            Text(a.time.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(a.message)
                        if !a.advice.isEmpty {
                            Text(a.advice).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                }
            }
            .navigationTitle("Alerts")
            .toolbar {
                ViewerCloseButton(close: viewerClose)
                ToolbarItem(placement: .navigationBarTrailing) {
                    // The logs are this phone's own files, so the manager's copy leaves them out.
                    if engine.remote == nil {
                        NavigationLink {
                            LogsView()
                        } label: {
                            Label("Logs", systemImage: "doc.text.magnifyingglass")
                        }
                    }
                }
            }
        }
    }
}

/// "URGENT!" in red for high alerts, "Warning" in orange for the rest.
struct UrgencyTag: View {
    let level: AlertLevel

    var body: some View {
        Label(level == .danger ? "URGENT!" : "Warning",
              systemImage: level == .danger ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
            .font(.caption.weight(.heavy))
            .foregroundStyle(level == .danger ? Color.white : level.color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(level == .danger ? AnyShapeStyle(Color.red) : AnyShapeStyle(level.color.opacity(0.15)), in: Capsule())
    }
}
