import Foundation
import SwiftUI

/// Everything the driver's Live, 3D car, All data, Codes and Alerts screens show, sent with the
/// vehicle's status so its fleet manager sees the same screens. Read-only: it only describes the car.
struct LiveSnapshot: Codable {
    struct Value: Codable { let name: String; let unit: String; let value: Double?; let note: String? }
    struct Code: Codable { let code: String; let kind: String; let text: String; let severity: String; let advice: String }
    struct Warning: Codable { let level: String; let message: String; let advice: String }
    struct Alert: Codable { let time: Date; let level: String; let message: String; let advice: String }
    struct Freeze: Codable { let name: String; let value: String }

    var values: [String: Value] = [:]
    var codes: [Code] = []
    var codesChecked: Date?
    var milOn: Bool?
    var monitorBytes: [Int]?
    var active: [String: Warning] = [:]
    var alerts: [Alert] = []
    var vehicleInfo: [String: String] = [:]
    var freezeCode: String?
    var freezeFrame: [Freeze] = []
    var supported: [Int] = []
    var supportChecked = false
    var connected = false
    var paused = false
    var status = ""
    var batteryGrade: String?
    var batteryResting: Double?
    var usualRunning: Double?
    var trip: Trip?
    var tripLive = false
    var profile: VehicleProfile?

    init() {}

    /// Taken from this phone's own engine, on the driver's phone.
    init(engine: MonitorEngine) {
        func clean(_ v: Double?) -> Double? { v.flatMap { $0.isFinite ? $0 : nil } }
        values = engine.values.mapValues { Value(name: $0.name, unit: $0.unit, value: clean($0.value), note: $0.note) }
        codes = engine.codes.map { Code(code: $0.code, kind: $0.kind, text: $0.text, severity: $0.severity.rawValue, advice: $0.advice) }
        codesChecked = engine.codesChecked
        milOn = engine.milOn
        monitorBytes = engine.monitorBytes.map { $0.map { Int($0) } }
        active = engine.active.mapValues { Warning(level: $0.level.rawValue, message: $0.message, advice: $0.advice) }
        alerts = engine.alerts.filter { !$0.demo }.prefix(30)
            .map { Alert(time: $0.time, level: $0.level.rawValue, message: $0.message, advice: $0.advice) }
        vehicleInfo = engine.vehicleInfo
        freezeCode = engine.freezeCode
        freezeFrame = engine.freezeFrame.map { Freeze(name: $0.name, value: $0.value) }
        supported = engine.supported.map { Int($0) }.sorted()
        supportChecked = engine.supportChecked
        connected = engine.connected
        paused = engine.enginePaused
        status = engine.status
        batteryGrade = engine.battery.grade == .unknown ? nil : engine.battery.grade.rawValue
        batteryResting = clean(engine.battery.latestResting)
        usualRunning = clean(engine.learner.usualRunning)
        trip = engine.trips.current ?? engine.trips.trips.last
        tripLive = engine.trips.current != nil
        let p = VehicleStore.shared.profile
        profile = p.created ? p : nil
    }
}

/// What the manager's copy of the screens shows in place of this phone's own vehicle.
struct RemoteInfo {
    var name: String
    var profile: VehicleProfile
    var updated: Date?
    var trip: Trip?
    var tripLive = false
    var batteryGrade: BatteryHealth.Grade = .unknown
    var batteryResting: Double?
    var usualRunning: Double?

    /// True when the driver's phone sent something in the last few minutes.
    var fresh: Bool { updated.map { Date().timeIntervalSince($0) < 3 * 60 } ?? false }
}

// MARK: - Close button on the manager's copy of the screens

private struct ViewerCloseKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private struct ViewerDetailsKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

extension EnvironmentValues {
    /// The manager's fleet details for this vehicle (checks, trips, driver code), opened from the Live screen.
    var viewerDetails: AnyView? {
        get { self[ViewerDetailsKey.self] }
        set { self[ViewerDetailsKey.self] = newValue }
    }

    /// Set on the manager's live view so each screen shows a Close button.
    var viewerClose: (() -> Void)? {
        get { self[ViewerCloseKey.self] }
        set { self[ViewerCloseKey.self] = newValue }
    }
}

/// Adds a Close button to a screen when it's shown on the manager's live view.
struct ViewerCloseButton: ToolbarContent {
    let close: (() -> Void)?
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if let close { Button("Close", action: close) }
        }
    }
}
