import SwiftUI

@main
struct CarlumeApp: App {
    @StateObject private var engine = MonitorEngine.shared
    @Environment(\.scenePhase) private var phase

    init() {
        // Start right away, also when iOS relaunches the app in the background
        // because the reader came back in range.
        MonitorEngine.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(engine)
                .environmentObject(engine.ble)
                .environmentObject(engine.wifi)
        }
        .onChange(of: phase) { _, newPhase in
            engine.setBackground(newPhase != .active)
            if newPhase == .active { engine.checkServiceNow() }
        }
    }
}

/// Signed out: the sign-in screen. Manager: the fleet view. Driver or no account: the car app.
struct RootView: View {
    @ObservedObject private var account = Account.shared
    @State private var askedForCode = false

    var body: some View {
        switch account.mode {
        case .signedOut:
            LoginView()
        case .manager:
            FleetHomeView()
        case .driver:
            ContentView()
                .sheet(isPresented: Binding(
                    get: { !askedForCode && account.myVehicle == nil && Backend.session != nil && !account.busy
                           && account.profile != nil && !account.isManager },
                    set: { if !$0 { askedForCode = true } })) {
                    JoinVehicleView()
                }
        case .solo:
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            DashboardView().tabItem { Label("Live", systemImage: "speedometer") }
            VehicleView().tabItem { Label("3D car", systemImage: "car.side") }
            DataView().tabItem { Label("All data", systemImage: "list.bullet.rectangle") }
            CodesView().tabItem { Label("Codes", systemImage: "exclamationmark.triangle") }
            AlertsView().tabItem { Label("Alerts", systemImage: "bell") }
        }
        .overlay { CrashOverlayHost() }
    }
}

extension AlertLevel {
    var color: Color {
        switch self {
        case .danger: return .red
        case .warning: return .orange
        case .info: return .blue
        }
    }
}

extension Severity {
    var color: Color {
        switch self {
        case .high: return .red
        case .medium: return .orange
        case .low: return .blue
        }
    }
}
