import CoreBluetooth
import Foundation

struct FoundReader: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
}

/// Bluetooth Low Energy link to the KW906 (or any ELM327-type BLE reader).
///
/// - First time: scan, and you pick the reader in AppSettings. Its ID is saved.
/// - After that: the app asks iOS to connect whenever the reader is in range. iOS keeps
///   that request open forever, so when you start the car and the reader powers up,
///   it connects by itself, even with the app in the background.
final class BLELink: NSObject, ObservableObject, OBDTransport {
    @Published var found: [FoundReader] = []
    @Published var scanning = false
    @Published var state = "Starting Bluetooth"
    @Published var readerName = UserDefaults.standard.string(forKey: AppSettings.readerName) ?? ""

    var onData: ((Data) -> Void)?
    var onReady: (() -> Void)?
    var onDisconnected: ((String) -> Void)?

    // Channel IDs that cheap BLE OBD readers commonly use: (service, notify, write).
    // Konnwei doesn't publish the KW906's, so if none match we pick any service that
    // has a "notify" and a "write" channel.
    private let knownSets: [(String, String, String)] = [
        ("FFF0", "FFF1", "FFF2"),
        ("18F0", "2AF0", "2AF1"),
        ("FFE0", "FFE1", "FFE1"),
        ("E7810A71-73AE-499D-8C15-FAA9AEF0C3F2", "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F", "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"),
    ]
    private let skipServices: Set<String> = ["1800", "1801", "180A", "180F"]

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var seen: [UUID: CBPeripheral] = [:]
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    /// Every channel the reader may answer on (some send replies on a second one).
    private var listenChars: Set<CBUUID> = []
    private var writeType: CBCharacteristicWriteType = .withoutResponse
    private var servicesLeft = 0
    private(set) var ready = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "AcadiaMonitorCentral",
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
    }

    var hasSavedReader: Bool { UserDefaults.standard.string(forKey: AppSettings.readerID) != nil }

    // MARK: - Choosing a reader

    func startScan() {
        guard central.state == .poweredOn else { state = "Bluetooth is off"; return }
        found = []
        scanning = true
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.stopScan() }
    }

    func stopScan() {
        if central.isScanning { central.stopScan() }
        scanning = false
    }

    func choose(_ reader: FoundReader) {
        stopScan()
        UserDefaults.standard.set(reader.id.uuidString, forKey: AppSettings.readerID)
        UserDefaults.standard.set(reader.name, forKey: AppSettings.readerName)
        readerName = reader.name
        if let old = peripheral, old.identifier != reader.id { central.cancelPeripheralConnection(old) }
        if let p = seen[reader.id] { connect(p) }
    }

    func forgetReader() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        ready = false
        UserDefaults.standard.removeObject(forKey: AppSettings.readerID)
        UserDefaults.standard.removeObject(forKey: AppSettings.readerName)
        readerName = ""
        state = "Choose your reader in Settings (gear button on the Live tab)"
    }

    /// Ask iOS to connect to the saved reader whenever it appears.
    func connectSaved() {
        guard central.state == .poweredOn else { return }
        guard let idString = UserDefaults.standard.string(forKey: AppSettings.readerID),
              let id = UUID(uuidString: idString) else {
            state = "Choose your reader in Settings (gear button on the Live tab)"
            return
        }
        if let p = peripheral, p.identifier == id {
            if p.state == .connected { discover(p) } else { connect(p) }
            return
        }
        if let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(p)
        } else {
            state = "Reader not found. Choose it again in AppSettings."
        }
    }

    private func connect(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        ready = false
        state = "Waiting for the reader (switch the car on)"
        central.connect(p, options: nil)     // no timeout: connects when the reader appears
    }

    private func discover(_ p: CBPeripheral) {
        ready = false
        state = "Connected, setting up"
        writeChar = nil
        notifyChar = nil
        p.discoverServices(nil)
    }

    // MARK: - Sending

    func send(_ data: Data) {
        guard let p = peripheral, let w = writeChar else { return }
        var i = 0
        while i < data.count {
            let chunk = data.subdata(in: i..<min(i + 20, data.count))
            p.writeValue(chunk, for: w, type: writeType)
            i += 20
        }
    }

    private func pickChannels(_ p: CBPeripheral) {
        let chars = (p.services ?? []).flatMap { svc in (svc.characteristics ?? []).map { (svc, $0) } }
        func char(_ uuid: String) -> CBCharacteristic? {
            chars.first(where: { $0.1.uuid == CBUUID(string: uuid) })?.1
        }
        for (svc, c) in chars {
            ReaderTrace.shared.add("BLE", "service \(svc.uuid.uuidString) channel \(c.uuid.uuidString): \(Self.describe(c.properties))")
        }
        for (_, n, w) in knownSets {
            if let nc = char(n), let wc = char(w), nc.properties.contains(.notify) || nc.properties.contains(.indicate) {
                use(p, notify: nc, write: wc)
                return
            }
        }
        // Unknown reader: a service with both a notify and a write channel. The short
        // vendor-style IDs (FFxx and similar) come first, as OBD readers use those.
        let candidates = (p.services ?? [])
            .filter { !skipServices.contains($0.uuid.uuidString.uppercased()) }
            .sorted { ($0.uuid.uuidString.count == 4 ? 0 : 1) < ($1.uuid.uuidString.count == 4 ? 0 : 1) }
        for svc in candidates {
            let cs = svc.characteristics ?? []
            let nc = cs.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
            let wc = cs.first { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
            if let nc, let wc {
                use(p, notify: nc, write: wc)
                return
            }
        }
        state = "Connected, but this doesn't look like an OBD reader"
        ReaderTrace.shared.add("BLE", "no service with both a notify and a write channel")
    }

    private static func describe(_ p: CBCharacteristicProperties) -> String {
        var out: [String] = []
        if p.contains(.read) { out.append("read") }
        if p.contains(.write) { out.append("write") }
        if p.contains(.writeWithoutResponse) { out.append("write-no-response") }
        if p.contains(.notify) { out.append("notify") }
        if p.contains(.indicate) { out.append("indicate") }
        return out.joined(separator: ", ")
    }

    /// Some readers only take commands one way. If the reader doesn't answer the first
    /// command, Carlume tries the other way of writing, when the channel allows both.
    func switchWriteType() -> Bool {
        guard let w = writeChar, w.properties.contains(.write), w.properties.contains(.writeWithoutResponse) else { return false }
        writeType = writeType == .withResponse ? .withoutResponse : .withResponse
        ReaderTrace.shared.add("BLE", "no answer, now writing \(writeType == .withResponse ? "with" : "without") response")
        return true
    }

    private func use(_ p: CBPeripheral, notify: CBCharacteristic, write: CBCharacteristic) {
        notifyChar = notify
        writeChar = write
        writeType = write.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        listenChars = [notify.uuid]
        p.setNotifyValue(true, for: notify)
        // Also listen on the service's other notify channels, in case replies come there.
        if let svc = notify.service {
            for c in svc.characteristics ?? [] where c != notify && (c.properties.contains(.notify) || c.properties.contains(.indicate)) {
                listenChars.insert(c.uuid)
                p.setNotifyValue(true, for: c)
            }
        }
        ReaderTrace.shared.add("BLE", "using \(p.name ?? "reader"): listen \(notify.uuid.uuidString), write \(write.uuid.uuidString) \(writeType == .withResponse ? "with" : "without") response")
    }
}

extension BLELink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: connectSaved()
        case .poweredOff: state = "Bluetooth is off"
        case .unauthorized: state = "Allow Bluetooth for Carlume in iPhone Settings"
        default: state = "Bluetooth not available"
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        // iOS relaunched the app in the background to deliver a Bluetooth event.
        if let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral], let p = restored.first {
            peripheral = p
            p.delegate = self
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        guard !name.isEmpty else { return }
        seen[peripheral.identifier] = peripheral
        let reader = FoundReader(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
        if let i = found.firstIndex(where: { $0.id == reader.id }) {
            found[i] = reader
        } else {
            found.append(reader)
        }
        found.sort { $0.rssi > $1.rssi }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        ReaderTrace.shared.add("BLE", "connected to \(peripheral.name ?? "reader")")
        discover(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        state = "Couldn't connect, retrying"
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.connectSaved() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let wasReady = ready
        ReaderTrace.shared.add("BLE", "disconnected" + (error.map { ": \($0.localizedDescription)" } ?? ""))
        ready = false
        writeChar = nil
        notifyChar = nil
        if wasReady { onDisconnected?(error?.localizedDescription ?? "Reader disconnected") }
        // Ask to reconnect as soon as the reader is back (car started again).
        if peripheral.identifier.uuidString == UserDefaults.standard.string(forKey: AppSettings.readerID) {
            connect(peripheral)
        }
    }
}

extension BLELink: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        servicesLeft = services.count
        if services.isEmpty { state = "Reader has no services"; return }
        for svc in services { peripheral.discoverCharacteristics(nil, for: svc) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        servicesLeft -= 1
        if servicesLeft <= 0 { pickChannels(peripheral) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic == notifyChar else { return }
        if characteristic.isNotifying && !ready {
            ready = true
            readerName = peripheral.name ?? readerName
            state = "Connected to \(readerName)"
            onReady?()
        } else if let error {
            state = "Reader refused updates: \(error.localizedDescription)"
            ReaderTrace.shared.add("BLE", "notify refused: \(error.localizedDescription)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard listenChars.contains(characteristic.uuid), let data = characteristic.value else { return }
        onData?(data)
    }
}
