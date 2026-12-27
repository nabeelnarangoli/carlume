import Foundation
import UIKit
import CoreLocation

struct Reading: Equatable {
    let name: String
    let unit: String
    var value: Double?
    var note: String?
    var time: Date
}

struct FreezeItem: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let value: String
}

struct AlertItem: Identifiable, Equatable {
    let id = UUID()
    let time: Date
    let level: AlertLevel
    let message: String
    let advice: String
    var demo = false        // raised by the pretend car; removed when Demo mode is turned off
}

/// Ties everything together: reads the car through the ELM327, decodes values and
/// fault codes, runs the early-warning checks, raises alerts and notifications,
/// and logs to CSV. All work happens on the main thread, driven by Bluetooth replies,
/// which is what lets it keep running in the background.
final class MonitorEngine: ObservableObject {
    static let shared = MonitorEngine()

    @Published var connected = false
    @Published var status = "Starting"
    @Published var values: [String: Reading] = [:]
    @Published var codes: [DTCInfo] = []
    @Published var codesChecked: Date?
    @Published var milOn: Bool?
    @Published var monitorBytes: [UInt8]?       // 01 01 answer A–D: check engine light and self-test status
    @Published var alerts: [AlertItem] = []
    @Published var active: [String: Finding] = [:]
    @Published private(set) var supported: Set<UInt8> = []
    @Published private(set) var supportChecked = false
    @Published var vehicleInfo: [String: String] = [:]
    @Published var freezeCode: String?
    @Published var freezeFrame: [FreezeItem] = []
    /// Engine off: the app stops asking the car for data and only reads the reader's own
    /// voltage now and then (ATRV, which never goes out on the car's network).
    @Published private(set) var enginePaused = false
    /// The reader is connected but the car gave no answer on any OBD protocol.
    @Published private(set) var carNotAnswering = false
    /// Set only on a manager's copy of a fleet vehicle's screens (see `viewer`). Nil on the phone in the car.
    @Published private(set) var remote: RemoteInfo?

    // Made only when first used, so a manager's copy never opens Bluetooth or Wi-Fi.
    lazy var ble = BLELink()
    lazy var wifi = WiFiLink()
    private var elm: ELM327?
    private var demo: DemoTransport?
    private var session = 0
    private var started = false
    private var cycle = 0
    private var rotation = 0
    private var freezeRead = false
    private var lastCodes = Date.distantPast
    private var lastTrans = Date.distantPast
    private var transFails = 0
    private var timeouts = 0
    private var inBackground = false
    private var engineOffSince: Date?
    private var pausedBaseline: Double?
    private var probeToken = 0
    private var probeFails = 0
    private var holdPauseUntil = Date.distantPast
    private let health = Health()
    private let notifier = Notifier.shared
    private lazy var log = CSVLog(columns: OBD.pids.map { $0.key } + ["battery_v", "trans_temp", "dtc_count"])
    private var known: Set<String>

    private init() {
        AppSettings.registerDefaults()
        // Earlier versions also saved the demo's pretend codes here, which could hide a real
        // P0420/P0300/P0171/P0128 alert. Start this list fresh once.
        if !UserDefaults.standard.bool(forKey: "knownCodesClearedOfDemo") {
            UserDefaults.standard.removeObject(forKey: AppSettings.knownCodes)
            UserDefaults.standard.set(true, forKey: "knownCodesClearedOfDemo")
        }
        known = Set(UserDefaults.standard.stringArray(forKey: AppSettings.knownCodes) ?? [])
    }

    var demoMode: Bool { UserDefaults.standard.bool(forKey: AppSettings.demoMode) }
    var usesWiFi: Bool { UserDefaults.standard.string(forKey: AppSettings.readerType) == "wifi" }

    /// Text for the status line: the chosen reader's own state.
    var linkState: String { usesWiFi ? wifi.state : ble.state }

    // MARK: - Start / stop

    func start() {
        guard !started, remote == nil else { return }
        started = true
        notifier.requestPermission()
        NotificationCenter.default.addObserver(forName: .carlumeVehicleChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            // A drive in progress is dropped rather than saved to the wrong vehicle.
            self.learner.reload()
            self.battery.reload()
        }
        // The app is being closed: keep the drive's learned temperature.
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.learner.endDrive(learn: !self.demoMode)
        }
        trips.onEvent = { [weak self] kind, value in self?.drivingEvent(kind, value: value) }
        CorneringWatch.shared.onSharpTurn = { [weak self] g in
            guard let self else { return }
            self.trips.countSharpTurn()
            self.momentAlert(key: "drive:sharp_turn",
                             message: String(format: "Sharp corner: %.1f g sideways", g),
                             advice: "Slow down before the corner, not in it. Each sharp corner lowers the trip score.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.checkServiceNow() }
        ble.onReady = { [weak self] in
            guard let self, !self.demoMode, !self.usesWiFi else { return }
            self.startSession(transport: self.ble)
        }
        ble.onDisconnected = { [weak self] reason in
            guard let self, !self.demoMode, !self.usesWiFi else { return }
            self.endSession(reason)
        }
        wifi.onReady = { [weak self] in
            guard let self, !self.demoMode, self.usesWiFi else { return }
            self.startSession(transport: self.wifi)
        }
        wifi.onDisconnected = { [weak self] reason in
            guard let self, !self.demoMode, self.usesWiFi else { return }
            self.endSession(reason)
        }
        if demoMode { known = []; startDemo() } else if usesWiFi { wifi.connect() }
    }

    func setDemo(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: AppSettings.demoMode)
        endSession(on ? "Switching to demo" : "Demo stopped", quiet: true)
        clearLiveData()
        if on {
            // The demo gets its own empty list of known codes, so its pretend codes
            // never mix with your car's.
            known = []
            startDemo()
        } else {
            // Back to your car: forget everything the pretend car produced.
            known = Set(UserDefaults.standard.stringArray(forKey: AppSettings.knownCodes) ?? [])
            alerts.removeAll { $0.demo }
            notifier.resetCooldowns()
            connectChosenReader()
        }
    }

    /// Empties every live value, code, warning and vehicle detail on screen.
    private func clearLiveData() {
        values = [:]
        codes = []
        codesChecked = nil
        milOn = nil
        monitorBytes = nil
        active = [:]
        supported = []
        supportChecked = false
        vehicleInfo = [:]
        freezeCode = nil
        freezeFrame = []
        health.resetDrive()
    }

    /// Switch between a Bluetooth LE reader and a Wi-Fi reader.
    func setReaderType(wifi useWiFi: Bool) {
        UserDefaults.standard.set(useWiFi ? "wifi" : "ble", forKey: AppSettings.readerType)
        endSession("Switching reader", quiet: true)
        wifi.disconnect()           // (re)connects below with the current address if Wi-Fi is chosen
        if !demoMode { connectChosenReader() }
    }

    func connectChosenReader() {
        status = linkState
        if usesWiFi {
            if wifi.ready { startSession(transport: wifi) } else { wifi.connect() }
        } else {
            if ble.ready { startSession(transport: ble) } else { ble.connectSaved() }
        }
    }

    private func startDemo() {
        let d = DemoTransport()
        demo = d
        startSession(transport: d)
    }

    /// Wait on screen; in the background run at once, because iOS only gives the app time
    /// when Bluetooth data arrives and a timer would never fire.
    private func after(_ seconds: Double, _ block: @escaping () -> Void) {
        if inBackground { block() } else { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: block) }
    }

    /// In the background the polling loop runs back to back; on screen it waits ~1 s between rounds.
    func setBackground(_ background: Bool) {
        inBackground = background
        updateScreenLock()
        // Back on screen while paused: check the engine at once instead of waiting.
        if !background && enginePaused { checkEngineNow() }
    }

    func updateScreenLock() {
        UIApplication.shared.isIdleTimerDisabled = connected && UserDefaults.standard.bool(forKey: AppSettings.keepScreenOn)
    }

    private func endSession(_ reason: String, quiet: Bool = false) {
        session += 1
        elm?.cancelAll()
        elm = nil
        demo = nil
        let wasConnected = connected
        connected = false
        status = reason
        if wasConnected && !quiet {
            log.event("disconnected", reason)
            raise(kind: "connection", message: "Reader disconnected: \(reason)", level: .info, advice: "")
        }
        health.resetDrive()
        // The reader went away (often the first thing at key-off): end the drive here too,
        // so it's still learned from.
        learner.endDrive(learn: !demoMode)
        LocationWatch.shared.setDriving(false)
        CorneringWatch.shared.setDriving(false)
        enginePaused = false
        engineOffSince = nil
        probeToken += 1
        updateScreenLock()
    }

    // MARK: - Session set-up

    private func startSession(transport: OBDTransport, retried: Bool = false) {
        session += 1
        let sid = session
        let elm = ELM327(transport: transport)
        self.elm = elm
        supported = []
        supportChecked = false
        freezeRead = false
        rotation = 0
        timeouts = 0
        transFails = 0
        cycle = 0
        lastCodes = .distantPast
        engineOffSince = nil
        probeFails = 0
        probeToken += 1
        enginePaused = false
        status = "Connecting to the car"

        carNotAnswering = false
        OBD.activeProtocol = 0

        // Reset the reader, then: no echo, no extra line feeds, spaces on, headers on,
        // adaptive timing, and up to 400 ms for a slow computer to answer (some makes,
        // like Nissan, answer later than GM).
        if !retried { ReaderTrace.shared.add("—", "new session" + (demoMode ? " (demo)" : "")) }
        elm.command("ATZ", timeout: 5) { [weak self] result in
            // No answer at all: try the reader's other way of taking commands, once.
            if case .failure = result, let self, !retried, !self.demoMode, !self.usesWiFi, self.ble.switchWriteType() {
                self.startSession(transport: transport, retried: true)
                return
            }
            self?.after(1) {
                self?.sendAll(["ATE0", "ATL0", "ATS1", "ATH1", "ATAT1", "ATST64"], sid: sid) {
                    guard let self else { return }
                    // The protocol that last worked first, then CAN 11-bit 500k (most cars since
                    // 2008), then let the reader try every protocol in turn.
                    var options: [String] = []
                    if let last = UserDefaults.standard.string(forKey: self.lastProtocolKey), last != "0" { options.append(last) }
                    if !options.contains("6") { options.append("6") }
                    options.append("0")
                    self.chooseProtocol(options, sid: sid)
                }
            }
        }
    }

    private func sendAll(_ cmds: [String], sid: Int, then: @escaping () -> Void) {
        guard sid == session, let elm else { return }
        guard let first = cmds.first else { then(); return }
        elm.command(first) { [weak self] _ in self?.sendAll(Array(cmds.dropFirst()), sid: sid, then: then) }
    }

    /// The protocol that last worked, kept for each saved vehicle.
    private var lastProtocolKey: String { "obdLastProtocol." + VehicleStore.shared.profile.id.uuidString }

    /// Tries each protocol until the car answers 01 00 ("which values do you have?").
    /// "0" lets the reader try all of them (CAN 11/29-bit at 500k and 250k, KWP2000,
    /// ISO 9141-2, J1850), which can take up to 30 seconds on older cars.
    private func chooseProtocol(_ options: [String], sid: Int) {
        guard sid == session, let elm else { return }
        guard let proto = options.first else {
            // Nothing answered. Either the ignition is off, or this car doesn't share data
            // on the standard OBD port. Watch the reader's voltage and try again later.
            status = "The reader is connected, but the car isn't answering"
            carNotAnswering = true
            enginePaused = true
            pausedBaseline = nil
            scheduleProbe(sid, after: 20)
            return
        }
        status = proto == "0" ? "Looking for the car's protocol (up to 30 seconds)" : "Connecting to the car"
        elm.command("ATSP" + proto) { [weak self] _ in
            elm.command("0100", timeout: proto == "0" ? 30 : 10) { result in
                guard let self, sid == self.session else { return }
                guard case .success(let lines) = result,
                      lines.contains(where: { $0.split(separator: " ").count >= 3 && $0.allSatisfy { $0.isHexDigit || $0 == " " } }) else {
                    self.chooseProtocol(Array(options.dropFirst()), sid: sid)
                    return
                }
                // Learn which protocol answered, so its replies are read the right way.
                self.learnProtocol(proto, sid: sid) {
                    let found = OBD.supportedFromAll(OBD.parseCANLines(lines), base: 0x00)
                    guard !found.isEmpty else {
                        self.chooseProtocol(Array(options.dropFirst()), sid: sid)
                        return
                    }
                    self.carNotAnswering = false
                    self.supported = found
                    self.readMoreSupported(0x20, sid: sid)
                }
            }
        }
    }

    private func learnProtocol(_ tried: String, sid: Int, then: @escaping () -> Void) {
        if let n = Int(tried, radix: 16), n != 0 {
            OBD.activeProtocol = n
            UserDefaults.standard.set(tried, forKey: self.lastProtocolKey)
            then()
            return
        }
        elm?.command("ATDPN") { [weak self] result in
            guard let self, sid == self.session else { return }
            if case .success(let lines) = result, let line = lines.first {
                let code = line.uppercased().replacingOccurrences(of: "A", with: "").trimmingCharacters(in: .whitespaces)
                if let n = Int(code, radix: 16), (1...9).contains(n) {
                    OBD.activeProtocol = n
                    UserDefaults.standard.set(String(n, radix: 16).uppercased(), forKey: self.lastProtocolKey)
                }
            }
            then()
        }
    }

    private var currentTransport: OBDTransport? {
        if demoMode { return demo ?? DemoTransport() }
        if usesWiFi { return wifi.ready ? wifi : nil }
        return ble.ready ? ble : nil
    }

    /// Asks the car which values it supports: 0100 answers for 01-20, and if PID 20 is
    /// supported, 0120 answers for 21-40, and so on up to C0.
    private func readMoreSupported(_ base: UInt8, sid: Int) {
        guard base <= 0xC0, supported.contains(base) else { return becameLive(sid) }
        queryAll(0x01, base, sid: sid) { [weak self] frames in
            self?.supported.formUnion(OBD.supportedFromAll(frames, base: base))
            self?.readMoreSupported(base + 0x20, sid: sid)
        }
    }

    private func becameLive(_ sid: Int) {
        guard sid == session else { return }
        supportChecked = true
        connected = true
        status = "Live"
        active["connection"] = nil
        log.event("connected", demoMode ? "Demo" : (usesWiFi ? "Wi-Fi reader" : ble.readerName))
        updateScreenLock()
        readVehicleInfo(sid: sid) { [weak self] in self?.pollCycle(sid) }
    }

    /// Asks the car for its VIN now (mode 09 PID 02, a read-only request). Nil if the
    /// car doesn't answer within 10 seconds or doesn't share its VIN.
    /// Reads the VIN (chassis number) when asked, connecting to the car first if needed.
    /// Read-only: mode 09 PID 02, then the standard "read data" request for the VIN (22 F190)
    /// that many newer cars answer instead. `done` gives the VIN, or why there isn't one.
    func readVIN(progress: @escaping (String) -> Void = { _ in },
                 done: @escaping (_ vin: String?, _ problem: String?) -> Void) {
        if demoMode { done(vehicleInfo["VIN"], nil); return }
        guard remote == nil else { done(nil, "Only the phone connected to the car can read its VIN."); return }
        if connected, elm != nil { askVIN(progress: progress, done: done); return }
        progress("Connecting to the car…")
        connectChosenReader()
        waitForCar(seconds: 60) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.askVIN(progress: progress, done: done)
            } else if self.carNotAnswering {
                done(nil, "The reader is connected, but the car isn't answering. Switch the ignition on (engine running is best) and try again.")
            } else {
                done(nil, "Couldn't connect to the reader (\(self.linkState)). Check it's plugged in, and chosen under Reader in Settings.")
            }
        }
    }

    private func waitForCar(seconds: Int, done: @escaping (Bool) -> Void) {
        if connected && elm != nil { done(true); return }
        if seconds <= 0 { done(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.waitForCar(seconds: seconds - 1, done: done)
        }
    }

    private func askVIN(progress: @escaping (String) -> Void, done: @escaping (String?, String?) -> Void) {
        progress("Reading the VIN…")
        let sid = session
        var finished = false
        let finish: (String?) -> Void = { [weak self] vin in
            guard !finished else { return }
            finished = true
            if let vin { self?.vehicleInfo["VIN"] = vin }
            done(vin, vin == nil ? "The car didn't share its VIN over OBD. Some cars don't, mostly older ones. You can type it from the label instead." : nil)
        }
        query(0x09, 0x02, sid: sid) { [weak self] p in
            if let vin = Self.vin(from: p) { finish(vin); return }
            guard let self, sid == self.session, let elm = self.elm, OBD.isCAN(OBD.activeProtocol) else { finish(nil); return }
            elm.command("22F190", timeout: 6) { result in
                var vin: String?
                if case .success(let lines) = result {
                    for (_, p) in OBD.parseCANLines(lines) where p.count > 3 && p[0] == 0x62 && p[1] == 0xF1 && p[2] == 0x90 {
                        if let v = Self.vin(from: p) { vin = v; break }
                    }
                }
                finish(vin)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { finish(nil) }
    }

    private static func vin(from p: [UInt8]?) -> String? {
        let text = (OBD.ascii(p) ?? "").uppercased().filter { $0.isLetter || $0.isNumber }
        return text.count >= 17 ? String(text.suffix(17)) : nil
    }

    /// VIN and engine computer name (mode 09), read once per connection.
    private func readVehicleInfo(sid: Int, then: @escaping () -> Void) {
        query(0x09, 0x02, sid: sid) { [weak self] p in
            if let vin = OBD.ascii(p) {
                self?.vehicleInfo["VIN"] = vin
                // Plugged into another saved vehicle? Switch to it.
                VehicleStore.shared.carReported(vin: String(vin.uppercased().filter { $0.isLetter || $0.isNumber }.suffix(17)))
            }
            self?.query(0x09, 0x0A, sid: sid) { p in
                if let name = OBD.ascii(p) { self?.vehicleInfo["Engine computer"] = name }
                self?.query(0x09, 0x04, sid: sid) { p in
                    if let cal = OBD.ascii(p) { self?.vehicleInfo["Calibration ID"] = cal }
                    then()
                }
            }
        }
    }

    // MARK: - Polling

    private enum Job { case pid(PIDDef), battery, codes, trans }

    /// The transmission temperature request is GM's own, so it's only sent to GM cars
    /// (by the VIN the car reports, or the make in Settings when there's no VIN).
    private var isGM: Bool {
        let gm = ["GMC", "Chevrolet", "Cadillac", "Buick", "Holden", "GM", "Pontiac", "Hummer", "Opel", "Vauxhall"]
        if let vin = vehicleInfo["VIN"], vin.count == 17, let make = VINDecoder.offline(vin).make {
            return gm.contains { make.localizedCaseInsensitiveContains($0) }
        }
        let make = VehicleStore.shared.profile.make
        return gm.contains { make.localizedCaseInsensitiveContains($0) }
    }

    private func pollCycle(_ sid: Int) {
        guard sid == session, connected else { return }
        let begin = Date()
        var jobs: [Job] = OBD.pids.filter { $0.fast && supported.contains($0.pid) }.map { Job.pid($0) }
        // Everything else the car supports takes turns, 6 per round, so every value
        // refreshes every few seconds without slowing the important ones down.
        let others = OBD.pids.filter { !$0.fast && supported.contains($0.pid) }
        if !others.isEmpty {
            for i in 0..<min(6, others.count) {
                jobs.append(.pid(others[(rotation + i) % others.count]))
            }
            rotation = (rotation + 6) % others.count
        }
        if cycle % 5 == 0 { jobs.append(.battery) }
        if Date().timeIntervalSince(lastCodes) >= 30 { jobs.append(.codes) }
        if UserDefaults.standard.bool(forKey: AppSettings.transTempEnabled), transFails < 3, isGM,
           Date().timeIntervalSince(lastTrans) >= 10 {
            jobs.append(.trans)
        }
        if jobs.isEmpty { jobs.append(.battery) }     // always at least one request per round
        cycle += 1
        run(jobs, sid: sid) { [weak self] in
            guard let self, sid == self.session else { return }
            self.evaluate()
            self.trackDistance()
            if !self.demoMode {
                let numbers = self.values.compactMapValues { $0.value }
                self.log.row(numbers)
                self.blackBox.record(numbers)
                FleetSync.shared.tick(engine: self)
            }
            if self.checkEngineOff(sid) { return }
            self.scheduleNextCycle(sid, started: begin)
        }
    }

    private func scheduleNextCycle(_ sid: Int, started: Date) {
        if inBackground {
            // In the background iOS only runs the app when Bluetooth data arrives,
            // so keep the requests going back to back instead of waiting on a timer.
            pollCycle(sid)
        } else {
            let wait = max(0, 1.0 - Date().timeIntervalSince(started))
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.pollCycle(sid) }
        }
    }

    private func run(_ jobs: [Job], sid: Int, done: @escaping () -> Void) {
        guard sid == session else { return }
        guard let job = jobs.first else { done(); return }
        let next = { [weak self] in self?.run(Array(jobs.dropFirst()), sid: sid, done: done) ?? () }
        switch job {
        case .pid(let def):
            query(0x01, def.pid, sid: sid) { [weak self] p in
                if let v = OBD.decode(def, p) { self?.set(def.key, def.name, def.unit, v, note: OBD.display(def, v)) }
                next()
            }
        case .battery:
            elm?.command("ATRV") { [weak self] result in
                if case .success(let lines) = result, let v = ELM327.parseVoltage(lines) {
                    self?.set("battery_v", "Battery", "V", v)
                }
                next()
            }
        case .codes:
            readCodes(sid: sid, then: next)
        case .trans:
            readTransTemp(sid: sid, then: next)
        }
    }

    private func query(_ mode: UInt8, _ pid: UInt8?, sid: Int, done: @escaping ([UInt8]?) -> Void) {
        queryAll(mode, pid, sid: sid) { frames in
            let match: UInt8? = [0x01, 0x02, 0x09].contains(mode) ? pid : nil
            done(OBD.pickResponse(frames, mode: mode, pid: match))
        }
    }

    /// Every computer's answer to one request, by sender.
    private func queryAll(_ mode: UInt8, _ pid: UInt8?, sid: Int, done: @escaping ([String: [UInt8]]) -> Void) {
        guard sid == session, let elm else { return }
        let cmd = String(format: "%02X", mode) + (pid.map { String(format: "%02X", $0) } ?? "")
        elm.command(cmd) { [weak self] result in
            guard let self, sid == self.session else { return }
            switch result {
            case .success(let lines):
                self.timeouts = 0
                done(OBD.parseCANLines(lines))
            case .failure:
                self.timeouts += 1
                if self.timeouts >= 6 {
                    if self.demoMode { self.endSession("Demo stopped") } else {
                        self.endSession("The car stopped answering")
                        self.connectChosenReader()
                    }
                    return
                }
                done([:])
            }
        }
    }

    private func set(_ key: String, _ name: String, _ unit: String, _ value: Double, note: String? = nil) {
        values[key] = Reading(name: name, unit: unit, value: value, note: note, time: Date())
    }

    // MARK: - Engine off: pause

    private var pauseEnabled: Bool { UserDefaults.standard.bool(forKey: AppSettings.pauseWhenEngineOff) }

    /// True when the engine looks off: RPM under 250 (or the engine computer no longer
    /// answering) and the battery not being charged (under 13.2 V).
    private func engineLooksOff() -> Bool {
        let now = Date()
        // A fresh RPM decides it, whatever the battery shows: some cars charge at only
        // 12.5 to 13 V while running.
        if let r = values["rpm"], let rpm = r.value, now.timeIntervalSince(r.time) < 8 { return rpm < 250 }
        if let v = values["battery_v"]?.value, v >= 13.2 { return false }
        // No fresh RPM: off only if the car has stopped answering altogether, not just this
        // one value (some cars answer RPM slowly or not at all).
        let carAnswered = values.contains { $0.key != "battery_v" && $0.value.value != nil && now.timeIntervalSince($0.value.time) < 8 }
        return !carAnswered
    }

    /// Called after every round. After a full minute of "engine off" it pauses and returns true.
    private func checkEngineOff(_ sid: Int) -> Bool {
        guard pauseEnabled, Date() >= holdPauseUntil else { engineOffSince = nil; return false }
        guard engineLooksOff() else { engineOffSince = nil; return false }
        if engineOffSince == nil { engineOffSince = Date() }
        guard let since = engineOffSince, Date().timeIntervalSince(since) >= 60 else { return false }
        enterPause(sid)
        return true
    }

    private func enterPause(_ sid: Int) {
        enginePaused = true
        pausedAt = Date()
        learner.endDrive(learn: !demoMode)
        trips.finish(at: engineOffSince ?? Date())
        LocationWatch.shared.setDriving(false)
        CorneringWatch.shared.setDriving(false)
        sync(prefix: "learn:", found: [:])
        sync(prefix: "watch:", found: [:])
        engineOffSince = nil
        pausedBaseline = values["battery_v"]?.value
        probeFails = 0
        status = "Engine off, paused"
        log.event("paused", "Engine off: stopped asking the car for data")
        // Driving warnings don't apply to a parked car.
        sync(prefix: "health:", found: [:])
        sync(prefix: "limit:", found: [:])
        health.resetDrive()
        scheduleProbe(sid, after: 30)
    }

    /// "Check now" on the Live tab, and coming back to the app while paused.
    func checkEngineNow() {
        guard enginePaused else { return }
        probe(session, token: probeToken + 1)
    }

    /// "Read anyway": read live data for 5 minutes even though the engine is off
    /// (for example with the ignition on to look at values).
    func readWhileEngineOff() {
        guard enginePaused else { return }
        holdPauseUntil = Date().addingTimeInterval(5 * 60)
        resumeFromPause(session, reason: "Reading with the engine off for 5 minutes")
    }

    private func scheduleProbe(_ sid: Int, after seconds: Double) {
        probeToken += 1
        let token = probeToken
        // A plain timer even in the background: iOS runs it the next time it wakes the app.
        // Sending nothing in between lets the car (and many readers) go to sleep.
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.probe(sid, token: token)
        }
    }

    /// One light check: the reader measures the voltage at the OBD socket itself (ATRV).
    /// Running engine = alternator charging, so 13.2 V or more, or a jump of 0.5 V.
    private func probe(_ sid: Int, token: Int) {
        guard sid == session, enginePaused, token >= probeToken, let elm else { return }
        probeToken = token
        elm.command("ATRV") { [weak self] result in
            guard let self, sid == self.session, self.enginePaused, token == self.probeToken else { return }
            var volts: Double?
            if case .success(let lines) = result { volts = ELM327.parseVoltage(lines) }
            guard let v = volts, v > 5 else {
                // This reader can't measure voltage. Fall back to asking the car, once a minute.
                self.probeFails += 1
                if self.probeFails >= 3 { self.probeCar(sid, token: token) } else { self.scheduleProbe(sid, after: 30) }
                return
            }
            self.probeFails = 0
            self.set("battery_v", "Battery", "V", v)
            self.checkParkedBattery(v)
            if self.pausedBaseline == nil { self.pausedBaseline = v }
            let jumped = self.pausedBaseline.map { v - $0 >= 0.5 } ?? false
            if v >= 13.2 || jumped {
                self.battery.engineStarted(learn: !self.demoMode)
                self.resumeFromPause(sid, reason: String(format: "Engine started (%.1f V)", v))
            } else {
                self.battery.noteResting(v, parkedSince: self.pausedAt ?? Date())
                // Some cars' voltage barely rises when started (smart charging), so every
                // 2 minutes also ask the car itself once.
                self.voltageProbes += 1
                if self.voltageProbes % 4 == 0 {
                    self.probeCar(sid, token: token)
                } else {
                    self.scheduleProbe(sid, after: 30)
                }
            }
        }
    }

    private var voltageProbes = 0

    /// One RPM request: for readers without a voltage reading (once a minute), and now and
    /// then for cars whose voltage doesn't show the engine starting.
    private func probeCar(_ sid: Int, token: Int) {
        if !connected, let t = currentTransport {
            // The car never answered on any protocol: look for it again from the start.
            startSession(transport: t)
            return
        }
        query(0x01, 0x0C, sid: sid) { [weak self] p in
            guard let self, sid == self.session, self.enginePaused, token == self.probeToken else { return }
            if let def = PIDCatalog.all.first(where: { $0.pid == 0x0C }), let rpm = OBD.decode(def, p), rpm >= 400 {
                self.resumeFromPause(sid, reason: "Engine started")
            } else {
                self.scheduleProbe(sid, after: 60)
            }
        }
    }

    private func checkParkedBattery(_ v: Double) {
        var found: [String: Finding] = [:]
        if v < 12.0 {
            found["battery_low"] = Finding(level: .warning,
                message: String(format: "Battery low while parked (%.1f V)", v),
                advice: "Drive the car for 30 minutes or charge the battery soon. Below 11.8 V it may not start.")
        }
        sync(prefix: "parked:", found: found)
    }

    private func resumeFromPause(_ sid: Int, reason: String) {
        guard sid == session else { return }
        enginePaused = false
        engineOffSince = nil
        probeToken += 1
        sync(prefix: "parked:", found: [:])
        log.event("resumed", reason)
        if connected {
            status = "Live"
            pollCycle(sid)
        } else if let t = currentTransport {
            startSession(transport: t)      // it was waiting for the car to answer at all
        }
    }

    // MARK: - Fault codes

    private func readCodes(sid: Int, then: @escaping () -> Void) {
        query(0x01, 0x01, sid: sid) { [weak self] p in
            guard let self else { return }
            if let mil = OBD.milOn(p) { self.milOn = mil }
            if let p, p.count >= 6, p[1] == 0x01 { self.monitorBytes = Array(p[2..<6]) }
            if let p, p.count >= 3, p[1] == 0x01 {
                self.set("dtc_count", "Codes stored (car's count)", "", Double(p[2] & 0x7F))
            }
            var found: [(String, [String])] = []
            let kinds: [(String, UInt8)] = [("stored", 0x03), ("pending", 0x07), ("permanent", 0x0A)]
            func step(_ i: Int) {
                guard i < kinds.count else {
                    self.processCodes(found)
                    let hasStored = found.contains { $0.0 == "stored" && !$0.1.isEmpty }
                    if hasStored && !self.freezeRead {
                        self.readFreezeFrame(sid: sid, then: then)
                    } else {
                        if !hasStored { self.freezeCode = nil; self.freezeFrame = [] }
                        then()
                    }
                    return
                }
                // Engine, gearbox and any other computer that answers: each one's codes.
                self.queryAll(kinds[i].1, nil, sid: sid) { frames in
                    var list: [String] = []
                    for d in frames.values where d.first == kinds[i].1 &+ 0x40 {
                        for c in OBD.decodeDTCs(d) where !list.contains(c) { list.append(c) }
                    }
                    found.append((kinds[i].0, list))
                    step(i + 1)
                }
            }
            step(0)
        }
    }

    private func processCodes(_ found: [(String, [String])]) {
        lastCodes = Date()
        codesChecked = Date()
        codes = found.flatMap { kind, list in list.map { DTCCodes.describe($0, kind: kind) } }
        var now = Set(codes.map { "\($0.kind):\($0.code)" })
        if milOn == true || (milOn == nil && known.contains("mil:on")) { now.insert("mil:on") }
        // Codes are remembered across app restarts, so you're told once when a code
        // appears, not on every drive. If it goes away and comes back, you're told again.
        for key in now.subtracting(known).sorted() {
            if key == "mil:on" {
                raise(kind: key, message: "Check engine light is ON", level: .danger,
                      advice: "See the Codes tab. If the light is flashing, slow down and stop driving.")
                continue
            }
            guard let info = codes.first(where: { "\($0.kind):\($0.code)" == key }) else { continue }
            let label = ["stored": "Fault code", "pending": "Early (pending) fault code",
                         "permanent": "Permanent fault code"][info.kind] ?? "Fault code"
            let verdict = Diagnosis.verdict(for: info)
            var advice = "\(verdict.title): \(verdict.explanation) \(info.advice)"
            if let cost = Diagnosis.cost(for: info.code) { advice += " Rough repair cost: \(cost.text) (\(cost.what))." }
            raise(kind: key, message: "\(label) \(info.code): \(info.text)",
                  level: verdict >= .bookToday ? .danger : .warning, advice: advice)
        }
        if now != known {
            known = now
            if !demoMode { UserDefaults.standard.set(Array(now), forKey: AppSettings.knownCodes) }
        }
    }

    // MARK: - Freeze frame (mode 02)

    /// The values the engine computer saved when the first stored code was set.
    private func readFreezeFrame(sid: Int, then: @escaping () -> Void) {
        freezeRead = true
        let keys = ["rpm", "speed", "coolant", "load", "throttle", "intake_temp", "stft1", "ltft1", "stft2", "ltft2",
                    "map", "maf", "fuel_system", "module_voltage", "run_time", "ambient"]
        let defs = keys.compactMap { k in OBD.pids.first { $0.key == k } }
        var items: [FreezeItem] = []
        // 02 02 00 = which code caused the freeze frame
        elm?.command("020200") { [weak self] result in
            guard let self, sid == self.session else { return }
            if case .success(let lines) = result,
               let p = OBD.pickResponse(OBD.parseCANLines(lines), mode: 0x02), p.count >= 5, p[1] == 0x02 {
                let code = OBD.dtcString(p[3], p[4])
                self.freezeCode = code == "P0000" ? nil : code
            }
            func step(_ i: Int) {
                guard i < defs.count else { self.freezeFrame = items; then(); return }
                let def = defs[i]
                self.elm?.command(String(format: "02%02X00", def.pid)) { result in
                    guard sid == self.session else { return }
                    if case .success(let lines) = result,
                       let v = OBD.decodeFreeze(def, OBD.pickResponse(OBD.parseCANLines(lines), mode: 0x02)) {
                        let text = OBD.display(def, v) ?? (String(format: abs(v) >= 100 ? "%.0f" : "%.1f", v) + (def.unit.isEmpty ? "" : " \(def.unit)"))
                        items.append(FreezeItem(name: def.name, value: text))
                    }
                    step(i + 1)
                }
            }
            step(0)
        }
    }

    // MARK: - GM transmission temperature (optional, unconfirmed for this model)

    private func readTransTemp(sid: Int, then: @escaping () -> Void) {
        guard let elm else { return }
        lastTrans = Date()
        elm.command("ATSH7E2") { [weak self] _ in
            elm.command("221940") { result in
                elm.command("ATSH7DF") { _ in
                    guard let self, sid == self.session else { return }
                    var value: Double?
                    if case .success(let lines) = result,
                       let p = OBD.pickResponse(OBD.parseCANLines(lines), mode: 0x22, prefer: ["7EA"]),
                       p.count >= 4, p[1] == 0x19, p[2] == 0x40 {
                        value = Double(p[3]) - 40
                    }
                    if let value {
                        self.transFails = 0
                        self.set("trans_temp", "Transmission temp", "°C", value)
                    } else {
                        self.transFails += 1
                        if self.transFails >= 3 {
                            self.values["trans_temp"] = Reading(name: "Transmission temp", unit: "°C", value: nil,
                                                                note: "not supported", time: Date())
                        }
                    }
                    then()
                }
            }
        }
    }

    // MARK: - Alerts

    private func evaluate() {
        let numbers = values.compactMapValues { $0.value }
        health.c = Health.Config.fromSettings()
        sync(prefix: "health:", found: health.update(numbers))
        sync(prefix: "learn:", found: learner.update(numbers, warnAt: health.c.coolantWarn, learn: !demoMode))
        if !demoMode { battery.observe(volts: numbers["battery_v"]) }
        checkBatteryGrade()

        var limits: [String: Finding] = [:]
        for l in Limit.all {
            guard let r = values[l.key], let v = r.value else { continue }
            let was = active["limit:\(l.key)"]
            let hi = l.max.map { v > (was != nil ? $0 - l.margin : $0) } ?? false
            let lo = l.min.map { v < (was != nil ? $0 + l.margin : $0) } ?? false
            if hi || lo {
                let limit = (hi ? l.max : l.min) ?? 0
                limits[l.key] = was ?? Finding(level: l.level,
                    message: "\(r.name) \(hi ? "high" : "low"): \(String(format: "%.0f", Units.shown(v, unit: r.unit).value)) \(Units.shown(v, unit: r.unit).unit) (limit \(String(format: "%.0f", Units.shown(limit, unit: r.unit).value)))",
                    advice: l.advice)
            }
        }
        sync(prefix: "limit:", found: limits)

        // Speeding, idling, long drives, daily limit, low fuel, fleet hours and area.
        // Only fresh readings count, so old values from before a pause don't look like driving.
        let now = Date()
        let fresh = values.filter { now.timeIntervalSince($0.value.time) < 10 }.compactMapValues { $0.value }
        sync(prefix: "watch:", found: drivingWatch.update(fresh, now: now, demo: demoMode))
    }

    /// New problems raise an alert + notification; finished ones are logged.
    private func sync(prefix: String, found: [String: Finding]) {
        for (key, f) in found {
            let full = prefix + key
            if active[full] == nil {
                raise(kind: full, message: f.message, level: f.level, advice: f.advice)
            }
            active[full] = f
        }
        for full in active.keys where full.hasPrefix(prefix) && found[String(full.dropFirst(prefix.count))] == nil {
            log.event("cleared", "Back to normal: " + (active[full]?.message ?? full))
            active[full] = nil
        }
    }

    private func raise(kind: String, message: String, level: AlertLevel, advice: String) {
        alerts.insert(AlertItem(time: Date(), level: level, message: message, advice: advice, demo: demoMode), at: 0)
        if alerts.count > 100 { alerts.removeLast(alerts.count - 100) }
        log.event(kind, advice.isEmpty ? message : "\(message) | \(advice)")
        if !demoMode, level != .info, !["service", "battery:", "connection", "parked:", "watch:"].contains(where: { kind.hasPrefix($0) }) {
            blackBox.trigger(kind)
        }
        if !demoMode { FleetSync.shared.sendAlert(level: level, message: message, advice: advice) }
        // Driving habits and the crash check don't go to family contacts this way.
        let toFamily = !["watch:", "drive:", "crash"].contains(where: { kind.hasPrefix($0) })
        if !demoMode && toFamily { FamilyAlerts.shared.send(title: "\(notificationName): \(level == .danger ? "urgent" : "warning")",
                                                body: advice.isEmpty ? message : "\(message)\n\nWhat to do: \(advice)", level: level) }
        let car = notificationName
        let title = level == .danger ? "\(car): urgent" : (level == .warning ? "\(car): warning" : car)
        notifier.notify(key: kind, title: title, body: advice.isEmpty ? message : "\(message)\n\nWhat to do: \(advice)", level: level)
    }

    // MARK: - Learning and battery health

    let learner = WarmupLearner()
    let blackBox = BlackBox()
    let battery = BatteryHealth()
    private var pausedAt: Date?

    /// Tells you once a week at most while the battery grades as weak.
    private func checkBatteryGrade() {
        guard !demoMode, let f = battery.finding() else { return }
        let d = UserDefaults.standard
        let last = d.object(forKey: "batteryWeakNotified") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 7 * 24 * 3600 else { return }
        d.set(Date(), forKey: "batteryWeakNotified")
        raise(kind: "battery:weak", message: f.message, level: f.level, advice: f.advice)
    }

    // MARK: - Odometer and service

    private var lastDistanceTime: Date?
    private var pendingKm = 0.0
    private var lastHoursTime: Date?
    private var pendingHours = 0.0
    let trips = TripTracker()
    private var momentTokens: [String: Int] = [:]
    private let drivingWatch = DrivingWatch()

    /// Hard acceleration, hard braking, over-revving and a possible crash, from the trip tracker.
    /// Each is already counted in the trip score there.
    private func drivingEvent(_ kind: TripTracker.Event, value: Double) {
        switch kind {
        case .crash:
            crashDetected(speed: value)
        case .overRev:
            momentAlert(key: "drive:over_rev",
                        message: "Over-revving: \(Int(value.rounded())) rpm",
                        advice: "Change up earlier or ease off. High revs wear the engine, and each time lowers the trip score.")
        case .accel, .brake:
            guard UserDefaults.standard.bool(forKey: AppSettings.harshAlerts) else { return }
            let change = Units.shown(value, unit: "km/h")
            let amount = "\(Int(change.value.rounded())) \(change.unit) in one second"
            if kind == .accel {
                momentAlert(key: "drive:harsh_accel", message: "Harsh acceleration: speed rose \(amount)",
                            advice: "Speed up more gently. It saves fuel, and each harsh start lowers the trip score.")
            } else {
                momentAlert(key: "drive:harsh_brake", message: "Harsh braking: speed fell \(amount)",
                            advice: "Leave more distance and brake earlier. Hard braking wears brakes and tyres, and each one lowers the trip score.")
            }
        }
    }

    /// A warning for something that just happened: it pops up, goes into Alerts (and to the
    /// fleet manager), and stays active for a minute.
    private func momentAlert(key: String, message: String, advice: String) {
        raise(kind: key, message: message, level: .warning, advice: advice)
        active[key] = Finding(level: .warning, message: message, advice: advice)
        let token = (momentTokens[key] ?? 0) + 1
        momentTokens[key] = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, self.momentTokens[key] == token else { return }
            self.active[key] = nil
        }
    }

    // MARK: - Possible crash

    struct CrashCheck: Identifiable, Equatable {
        let id = UUID()
        let deadline: Date
        let speed: Double
    }

    private var crashLocation: CLLocation?

    /// Set for 30 seconds after a possible crash, while the driver can say they're OK.
    @Published private(set) var crashCheck: CrashCheck?

    private func crashDetected(speed: Double) {
        guard UserDefaults.standard.bool(forKey: AppSettings.crashDetection), crashCheck == nil, !demoMode else { return }
        let check = CrashCheck(deadline: Date().addingTimeInterval(30), speed: speed)
        crashCheck = check
        // The one time Carlume reads the location: now, for the alert.
        crashLocation = nil
        LocationWatch.shared.fetchOnce { [weak self] l in self?.crashLocation = l }
        blackBox.trigger("crash")
        notifier.notify(key: "crash", title: "\(notificationName): possible crash",
                        body: "Are you OK? Open Carlume to cancel. Your family contacts get an alert in 30 seconds.",
                        level: .danger, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.crashCheck?.id == check.id else { return }
            self.sendCrashAlert()
        }
    }

    /// The driver tapped "I'm OK".
    func cancelCrashAlert() {
        guard crashCheck != nil else { return }
        crashCheck = nil
        alerts.insert(AlertItem(time: Date(), level: .info,
                                message: "Possible crash: you said you're OK, so no one was told.", advice: ""), at: 0)
    }

    /// Time's up, or the driver tapped "Send now".
    func sendCrashAlert() {
        guard let check = crashCheck else { return }
        crashCheck = nil
        if crashLocation == nil {
            // "Send now" can come before the reading taken at the crash is ready: wait a little.
            LocationWatch.shared.fetchOnce(timeout: 8) { [weak self] l in
                guard let self else { return }
                if let l { self.crashLocation = l }
                self.deliverCrashAlert(check)
            }
        } else {
            deliverCrashAlert(check)
        }
    }

    private func deliverCrashAlert(_ check: CrashCheck) {
        let speed = Units.shown(check.speed, unit: "km/h")
        let speedText = "\(Int(speed.value.rounded())) \(speed.unit)"
        let when = Date().formatted(date: .omitted, time: .shortened)
        var body = "Carlume saw a sudden stop from \(speedText) at \(when). Please call to check."
        if let l = crashLocation {
            body += "\nLocation: \(LocationWatch.shared.mapsLink(l))"
        } else {
            body += "\nLocation: not available."
        }
        let family = FamilyAlerts.shared
        let told = family.enabled
        family.send(title: "\(notificationName): possible crash", body: body, level: .danger)
        raise(kind: "crash", message: "Possible crash: sudden stop from \(speedText)", level: .danger,
              advice: told ? "Your family contacts were sent an alert with the location."
                           : "Family alerts are off, so no one was told. Set them up in Settings > Family alerts.")
    }

    /// Keeps the saved odometer current. If the car reports its odometer (PID A6, on
    /// some 2019+ cars) that reading is used. Otherwise the odometer typed in Settings
    /// is moved forward by the distance driven, worked out from the speed each second.
    private func trackDistance() {
        guard !demoMode else { return }
        let store = VehicleStore.shared
        let now = Date()
        trips.update(values, now: now)
        let driving = trips.current != nil
        LocationWatch.shared.setDriving(driving)
        CorneringWatch.shared.setDriving(driving)
        CorneringWatch.shared.speedKmh = values["speed"].flatMap { now.timeIntervalSince($0.time) < 5 ? $0.value : nil } ?? 0
        // Engine hours, counted while the engine runs and the app is connected.
        if let r = values["rpm"], let rpm = r.value, rpm > 400, now.timeIntervalSince(r.time) < 5 {
            if let last = lastHoursTime { pendingHours += min(now.timeIntervalSince(last), 5) / 3600 }
            lastHoursTime = now
            if pendingHours >= 0.02 {
                store.profile.engineHours = (store.profile.engineHours ?? 0) + pendingHours
                pendingHours = 0
            }
        } else {
            lastHoursTime = nil
        }
        if let r = values["odometer"], let km = r.value, km > 0, now.timeIntervalSince(r.time) < 120 {
            let p = store.profile
            if p.odometerKm.map({ abs($0 - km) >= 0.5 }) ?? true || !p.odometerFromCar {
                store.profile.odometerKm = km
                store.profile.odometerFromCar = true
                store.profile.odometerUpdated = now
            }
            lastDistanceTime = nil
            pendingKm = 0
        } else if let base = store.profile.odometerKm, let sp = values["speed"], let v = sp.value,
                  now.timeIntervalSince(sp.time) < 5 {
            if let last = lastDistanceTime { pendingKm += max(0, v) * min(now.timeIntervalSince(last), 5) / 3600 }
            lastDistanceTime = now
            if pendingKm >= 0.1 {
                store.profile.odometerKm = base + pendingKm
                store.profile.odometerFromCar = false
                store.profile.odometerUpdated = now
                pendingKm = 0
            }
        } else {
            lastDistanceTime = nil
        }
        checkServiceNow()
    }

    /// Tells you once when the service is due soon and once when it's due, for each service.
    func checkServiceNow() {
        let p = VehicleStore.shared.profile
        guard p.created, !demoMode else { return }
        let s = p.service
        let d = UserDefaults.standard
        let cycle = p.serviceCycleID
        if s.state == .due, d.string(forKey: "serviceDueNotified") != cycle {
            d.set(cycle, forKey: "serviceDueNotified")
            d.set(cycle, forKey: "serviceSoonNotified")
            raise(kind: "service:due", message: "Service due: \(s.reason)", level: .warning,
                  advice: "Book a service. When it's done, tap \"I just had a service\" in Settings > Your vehicle.")
        } else if s.state == .soon, d.string(forKey: "serviceSoonNotified") != cycle {
            d.set(cycle, forKey: "serviceSoonNotified")
            raise(kind: "service:soon", message: "Service due soon: \(s.reason)", level: .warning,
                  advice: "A good time to book it.")
        }
    }

    /// Alerts start with the user's vehicle name, or the app name until a vehicle is created.
    private var notificationName: String {
        let p = VehicleStore.shared.profile
        return p.created ? p.displayName : "Carlume"
    }

    func sendTestNotification() {
        notifier.notify(key: "test", title: "\(notificationName): test",
                        body: "If you can read this, alerts will reach you.", level: .danger, force: true)
    }
}


// MARK: - A manager's copy of a fleet vehicle's screens

extension MonitorEngine {
    /// A separate engine for the manager's live view. It never starts, never opens Bluetooth or
    /// Wi-Fi and never talks to any car: it only shows what the driver's phone last sent.
    static func viewer(vehicle: FleetVehicle) -> MonitorEngine {
        let e = MonitorEngine()
        var p = VehicleProfile()
        p.name = vehicle.name
        if !vehicle.make.isEmpty { p.make = vehicle.make }
        if !vehicle.model.isEmpty { p.model = vehicle.model }
        if !vehicle.year.isEmpty { p.year = vehicle.year }
        if !vehicle.vin.isEmpty { p.vin = vehicle.vin }
        p.created = true
        e.remote = RemoteInfo(name: vehicle.name, profile: p)
        e.status = "Waiting for the driver's phone"
        return e
    }

    /// Shows what the driver's phone sent. Raises no notifications and sends nothing anywhere.
    func apply(_ s: LiveSnapshot, updated: Date) {
        guard var r = remote else { return }
        values = s.values.mapValues { Reading(name: $0.name, unit: $0.unit, value: $0.value, note: $0.note, time: updated) }
        codes = s.codes.map { DTCInfo(code: $0.code, kind: $0.kind, text: $0.text,
                                      severity: Severity(rawValue: $0.severity) ?? .medium, advice: $0.advice) }
        codesChecked = s.codesChecked
        milOn = s.milOn
        monitorBytes = s.monitorBytes.map { $0.compactMap { UInt8(exactly: $0) } }
        active = s.active.mapValues { Finding(level: AlertLevel(rawValue: $0.level) ?? .warning, message: $0.message, advice: $0.advice) }
        alerts = s.alerts.map { AlertItem(time: $0.time, level: AlertLevel(rawValue: $0.level) ?? .warning,
                                          message: $0.message, advice: $0.advice) }
        vehicleInfo = s.vehicleInfo
        freezeCode = s.freezeCode
        freezeFrame = s.freezeFrame.map { FreezeItem(name: $0.name, value: $0.value) }
        supported = Set(s.supported.compactMap { UInt8(exactly: $0) })
        supportChecked = s.supportChecked
        r.updated = updated
        let fresh = Date().timeIntervalSince(updated) < 3 * 60
        connected = s.connected && fresh
        enginePaused = s.paused && fresh
        status = s.status
        if let p = s.profile { r.profile = p }
        r.trip = s.trip
        r.tripLive = s.tripLive && fresh
        r.batteryGrade = s.batteryGrade.flatMap { BatteryHealth.Grade(rawValue: $0) } ?? .unknown
        r.batteryResting = s.batteryResting
        r.usualRunning = s.usualRunning
        remote = r
    }
}
