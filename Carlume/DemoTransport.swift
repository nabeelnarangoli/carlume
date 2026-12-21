import Foundation

/// A pretend reader and car for Demo mode (Settings), so you can try the app at home
/// or in the Xcode simulator, which has no Bluetooth.
///
/// It answers like a real reader with headers on ("7E8 04 41 0C 1A F8"). After ~20 s it
/// sets a pending thermostat code (P0128); from ~45 s the coolant overheats and then
/// drops suddenly, so you can see the early warnings and notifications.
final class DemoTransport: OBDTransport {
    var onData: ((Data) -> Void)?
    private var header = "7DF"
    private let t0 = Date()
    private let stored: [(UInt8, UInt8)] = [(0x04, 0x20), (0x03, 0x00), (0x01, 0x71)]   // P0420, P0300, P0171
    // A typical petrol GM set: many values, but not all (so "not available" has entries too).
    private let supported: Set<UInt8> = [0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F,
                                         0x10, 0x11, 0x13, 0x14, 0x15, 0x18, 0x19, 0x1C, 0x1F, 0x20,
                                         0x21, 0x2E, 0x2F, 0x30, 0x31, 0x32, 0x33, 0x3C, 0x3D, 0x40,
                                         0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x49, 0x4A, 0x4C, 0x4D, 0x4E, 0x51, 0x56, 0x58]

    func send(_ data: Data) {
        let cmd = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = answer(cmd).joined(separator: "\r") + "\r\r>"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.onData?(Data(reply.utf8))
        }
    }

    private func frames(_ h: String, _ payload: [UInt8]) -> [String] {
        func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }
        if payload.count <= 7 {
            return ["\(h) " + hex([UInt8(payload.count)] + payload + Array(repeating: 0, count: 7 - payload.count))]
        }
        var out = ["\(h) " + hex([0x10 | UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)] + Array(payload.prefix(6)))]
        var rest = Array(payload.dropFirst(6))
        var seq: UInt8 = 1
        while !rest.isEmpty {
            let chunk = Array(rest.prefix(7))
            rest = Array(rest.dropFirst(7))
            out.append("\(h) " + hex([0x20 | (seq & 0xF)] + chunk + Array(repeating: 0, count: 7 - chunk.count)))
            seq += 1
        }
        return out
    }

    private func bitmask(_ base: UInt8) -> [UInt8] {
        var bits: UInt32 = 0
        for i in 0..<32 where supported.contains(base &+ UInt8(i + 1)) {
            bits |= UInt32(1) << UInt32(31 - i)
        }
        return [UInt8(bits >> 24), UInt8((bits >> 16) & 0xFF), UInt8((bits >> 8) & 0xFF), UInt8(bits & 0xFF)]
    }

    /// Pretend bytes (A, B, ...) for one value.
    private func data(_ pid: UInt8, rpm: Double, speed: Int, coolant: Double, t: Double) -> [UInt8]? {
        let r = Int(rpm * 4)
        switch pid {
        case 0x01: return [0x80 | UInt8(stored.count), 0, 0, 0]
        case 0x03: return [rpm > 900 ? 2 : 1, 0]
        case 0x04: return [UInt8(min(255, 20 + rpm / 40))]
        case 0x05: return [UInt8(coolant + 40)]
        case 0x06, 0x08: return [UInt8(128 + Int.random(in: -4...4))]
        case 0x07: return [140]
        case 0x09: return [131]
        case 0x0B: return [UInt8(min(255, 30 + rpm / 50))]
        case 0x0C: return [UInt8((r >> 8) & 0xFF), UInt8(r & 0xFF)]
        case 0x0D: return [UInt8(speed)]
        case 0x0E: return [152]
        case 0x0F: return [75]
        case 0x10:
            let m = Int(rpm * 2.5)          // air flow rises with rpm (value is g/s × 100)
            return [UInt8((m >> 8) & 0xFF), UInt8(m & 0xFF)]
        case 0x11: return [UInt8(min(255, 15 + rpm / 60))]
        case 0x13: return [0x33]
        case 0x14, 0x15, 0x18, 0x19: return [UInt8(20 + Int.random(in: 0...150)), 0x80]
        case 0x1C: return [1]
        case 0x1F: return [UInt8((Int(t) >> 8) & 0xFF), UInt8(Int(t) & 0xFF)]
        case 0x21: return [0, 0]
        case 0x2E: return [40]
        case 0x2F: return [UInt8(max(20, 150 - Int(t / 10)))]   // fuel slowly going down
        case 0x30: return [120]
        case 0x31: return [0x05, 0xDC]
        case 0x32: return [0xFF, 0xF0]
        case 0x33: return [101]
        case 0x3C, 0x3D: return [0x1F, 0x40]
        case 0x42: return [0x37, 0x14]
        case 0x43: return [0, UInt8(min(255, 40 + rpm / 60))]
        case 0x44: return [0x80, 0x00]
        case 0x45: return [UInt8(min(255, 10 + rpm / 70))]
        case 0x46: return [78]
        case 0x47: return [UInt8(min(255, 30 + rpm / 60))]
        case 0x49, 0x4C: return [UInt8(min(255, 18 + rpm / 60))]
        case 0x4A: return [UInt8(min(255, 9 + rpm / 120))]
        case 0x4D: return [0, 0]
        case 0x4E: return [0x02, 0x58]
        case 0x51: return [1]
        case 0x56, 0x58: return [130, 128]
        default: return nil
        }
    }

    private func answer(_ raw: String) -> [String] {
        let cmd = raw.uppercased().replacingOccurrences(of: " ", with: "")
        let t = Date().timeIntervalSince(t0)
        // From about 2 to 3.5 minutes the pretend engine is switched off (RPM 0, battery
        // not charging), so you can watch the app pause and then resume on its own.
        let engineOff = t >= 110 && t < 215
        if cmd.hasPrefix("AT") {
            switch cmd {
            case "ATZ", "ATI": return ["ELM327 v1.5"]
            case "ATRV": return [String(format: "%.1fV", (engineOff ? 12.5 : 14.1) + Double.random(in: -0.1...0.1))]
            case "ATDPN": return ["A6"]
            default:
                if cmd.hasPrefix("ATSH") { header = String(cmd.dropFirst(4)) }
                return ["OK"]
            }
        }
        var req: [UInt8] = []
        var idx = cmd.startIndex
        while idx < cmd.endIndex, let next = cmd.index(idx, offsetBy: 2, limitedBy: cmd.endIndex) {
            guard let b = UInt8(cmd[idx..<next], radix: 16) else { return ["?"] }
            req.append(b)
            idx = next
        }
        guard let mode = req.first else { return ["?"] }

        let rpm = engineOff ? 0 : 750 + 1800 * max(0, sin(t / 6)) + Double.random(in: -20...20)
        let speed = engineOff ? 0 : max(0, Int(70 * max(0, sin(t / 6 - 0.4))))
        var coolant = min(92, 40 + t * 2)
        if t > 45 && t < 60 { coolant = 92 + (t - 45) * 1.6 } else if t >= 60 && t < 75 { coolant = 70 }

        if header == "7E2" {        // transmission computer
            if mode == 0x22 && req.count >= 3 && req[1] == 0x19 && req[2] == 0x40 {
                return frames("7EA", [0x62, 0x19, 0x40, UInt8(min(255, 80 + min(t, 60)))])
            }
            return ["NO DATA"]
        }
        switch mode {
        case 0x01:
            guard req.count >= 2 else { return ["?"] }
            let pid = req[1]
            if [0x00, 0x20, 0x40].contains(pid) { return frames("7E8", [0x41, pid] + bitmask(pid)) }
            guard supported.contains(pid) else { return ["NO DATA"] }
            guard let a = data(pid, rpm: rpm, speed: speed, coolant: coolant, t: t) else { return ["NO DATA"] }
            return frames("7E8", [0x41, pid] + a)
        case 0x02:      // freeze frame: [0x42, pid, frame, data]
            guard req.count >= 2 else { return ["?"] }
            if req[1] == 0x02 { return frames("7E8", [0x42, 0x02, 0x00, 0x04, 0x20]) }   // caused by P0420
            guard supported.contains(req[1]),
                  let a = data(req[1], rpm: 1450, speed: 64, coolant: 91, t: 600) else { return ["NO DATA"] }
            return frames("7E8", [0x42, req[1], 0x00] + a)
        case 0x09:      // vehicle info
            guard req.count >= 2 else { return ["?"] }
            switch req[1] {
            case 0x02: return frames("7E8", [0x49, 0x02, 0x01] + Array("1GKDEMX05KZ000000".utf8))
            case 0x0A: return frames("7E8", [0x49, 0x0A, 0x01] + Array("ECM-EngineControl".utf8) + [0, 0, 0])
            case 0x04: return frames("7E8", [0x49, 0x04, 0x01] + Array("DEMO1234".utf8) + Array(repeating: 0, count: 8))
            default: return ["NO DATA"]
            }
        case 0x03:
            return frames("7E8", [0x43, UInt8(stored.count)] + stored.flatMap { [$0.0, $0.1] })
        case 0x07:
            let pending: [(UInt8, UInt8)] = t > 20 ? [(0x01, 0x28)] : []      // P0128 after 20 s
            return frames("7E8", [0x47, UInt8(pending.count)] + pending.flatMap { [$0.0, $0.1] })
        case 0x0A:
            return frames("7E8", [0x4A, 0])
        default:
            return ["NO DATA"]
        }
    }
}
