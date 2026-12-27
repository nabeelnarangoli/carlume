import Foundation

/// Keys for the settings stored on the phone, and their defaults.
enum AppSettings {
    static let coolantWarn = "coolantWarn"
    static let coolantDanger = "coolantDanger"
    static let warmupMaxMin = "warmupMaxMin"
    static let swingMax = "swingMax"
    static let batteryRunningMin = "batteryRunningMin"
    static let transTempEnabled = "transTempEnabled"
    static let demoMode = "demoMode"
    static let keepScreenOn = "keepScreenOn"
    static let readerID = "readerID"
    static let readerName = "readerName"
    static let knownCodes = "knownCodes"
    static let readerType = "readerType"      // "ble" or "wifi"
    static let wifiHost = "wifiHost"
    static let wifiPort = "wifiPort"
    static let pauseWhenEngineOff = "pauseWhenEngineOff"
    static let harshAlerts = "harshAlerts"
    static let harshAccel = "harshAccelKmhPerSecond"     // speed rise in km/h within one second
    static let harshBrake = "harshBrakeKmhPerSecond"     // speed drop in km/h within one second
    static let speedAlerts = "speedAlerts"
    static let speedLimit = "speedLimitKmh"
    static let idleAlerts = "idleAlerts"
    static let idleMinutes = "idleMinutes"
    static let fatigueAlerts = "fatigueAlerts"
    static let fatigueMinutes = "fatigueMinutes"
    static let dailyLimitOn = "dailyLimitOn"
    static let dailyLimitHours = "dailyLimitHours"
    static let lowFuelAlerts = "lowFuelAlerts"
    static let lowFuelPercent = "lowFuelPercent"
    static let revLimit = "revLimit"
    static let corneringAlerts = "corneringAlerts"
    static let corneringG = "corneringG"
    static let crashDetection = "crashDetection"
    static let weeklyReport = "weeklyReport"
    static let alertSound = "alertSound"
    static let alertNotifications = "alertNotifications"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            coolantWarn: 108.0,
            coolantDanger: 115.0,
            warmupMaxMin: 15.0,
            swingMax: 15.0,
            batteryRunningMin: 13.0,
            transTempEnabled: true,
            demoMode: false,
            keepScreenOn: false,
            readerType: "ble",
            wifiHost: "192.168.0.10",
            wifiPort: 35000,
            pauseWhenEngineOff: true,
            harshAlerts: true,
            harshAccel: 11.0,
            harshBrake: 13.0,
            speedAlerts: true,
            speedLimit: 120.0,
            idleAlerts: true,
            idleMinutes: 5.0,
            fatigueAlerts: true,
            fatigueMinutes: 120.0,
            dailyLimitOn: true,
            dailyLimitHours: 9.0,
            lowFuelAlerts: true,
            lowFuelPercent: 12.0,
            revLimit: 4500.0,
            corneringAlerts: true,
            corneringG: 0.4,
            crashDetection: true,
            weeklyReport: true,
            alertSound: true,
            alertNotifications: true,
        ])
    }
}

/// Simple min/max limits (dashboard banner + notification).
struct Limit {
    let key: String
    let min: Double?
    let max: Double?
    let margin: Double
    let level: AlertLevel
    let advice: String

    static let all: [Limit] = [
        Limit(key: "rpm", min: nil, max: 5500, margin: 200, level: .warning, advice: ""),
        Limit(key: "intake_temp", min: nil, max: 75, margin: 1, level: .warning, advice: ""),
        Limit(key: "ltft1", min: -15, max: 15, margin: 1, level: .warning,
              advice: "Fuel mixture is being corrected a lot: often a vacuum leak or dirty MAF sensor. Book a check."),
        Limit(key: "ltft2", min: -15, max: 15, margin: 1, level: .warning,
              advice: "Fuel mixture is being corrected a lot: often a vacuum leak or dirty MAF sensor. Book a check."),
        Limit(key: "trans_temp", min: nil, max: 115, margin: 2, level: .danger,
              advice: "Drive gently or stop and let the transmission cool. Get the fluid and cooler checked."),
    ]
}
