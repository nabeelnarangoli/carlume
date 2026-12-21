import SwiftUI

struct AlertsView: View {
    @EnvironmentObject var engine: MonitorEngine

    var body: some View {
        NavigationStack {
            List {
                if engine.alerts.isEmpty {
                    Text("No alerts yet.").foregroundStyle(.secondary)
                }
                ForEach(engine.alerts) { a in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Circle().fill(a.level.color).frame(width: 8, height: 8)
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
            .navigationTitle("Alerts")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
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
