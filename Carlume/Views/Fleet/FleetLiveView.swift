import SwiftUI
import Combine

/// What a manager sees on tapping a vehicle: the same Live, 3D car, All data, Codes and Alerts
/// screens the driver has, filled from what the driver's phone sends. It never talks to the car.
struct FleetLiveView: View {
    @ObservedObject var store: FleetStore
    let vehicle: FleetVehicle
    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine: MonitorEngine
    @State private var loadError: String?

    private let tick = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    init(store: FleetStore, vehicle: FleetVehicle) {
        self.store = store
        self.vehicle = vehicle
        _engine = StateObject(wrappedValue: MonitorEngine.viewer(vehicle: vehicle))
    }

    private struct LiveRow: Decodable {
        let updated_at: Date
        let live: LiveSnapshot?
    }

    var body: some View {
        TabView {
            DashboardView().tabItem { Label("Live", systemImage: "speedometer") }
            VehicleView().tabItem { Label("3D car", systemImage: "car.side") }
            DataView().tabItem { Label("All data", systemImage: "list.bullet.rectangle") }
            CodesView().tabItem { Label("Codes", systemImage: "exclamationmark.triangle") }
            AlertsView().tabItem { Label("Alerts", systemImage: "bell") }
        }
        .environmentObject(engine)
        // The Live screen asks for these, but on this copy it never uses them.
        .environmentObject(MonitorEngine.shared.ble)
        .environmentObject(MonitorEngine.shared.wifi)
        .environment(\.viewerClose, { dismiss() })
        .environment(\.viewerDetails, AnyView(FleetVehicleDetailView(store: store, vehicle: vehicle)))
        .task { await load() }
        .onReceive(tick) { _ in Task { await load() } }
    }

    @MainActor
    private func load() async {
        do {
            let rows = try await Backend.select("vehicle_status?select=updated_at,live&vehicle_id=eq.\(vehicle.id)", as: LiveRow.self)
            if let r = rows.first, let live = r.live { engine.apply(live, updated: r.updated_at) }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}
