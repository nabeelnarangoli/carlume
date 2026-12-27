import Foundation

enum OBD {
    static var pids: [PIDDef] { PIDCatalog.all }

    /// The protocol the reader is using (ELM327 numbers): 1-2 J1850, 3 ISO 9141-2,
    /// 4-5 ISO 14230 (KWP2000), 6-9 CAN (6 and 8 11-bit, 7 and 9 29-bit). 0 = not known yet.
    static var activeProtocol = 0

    static func isCAN(_ proto: Int) -> Bool { (6...9).contains(proto) || proto == 0 }

    /// Turns the reader's headers-on text into [sender: payload], for every OBD protocol:
    /// CAN 11-bit ("7E8 06 41 0C 1A F8"), CAN 29-bit ("18 DA F1 10 06 41 0C 1A F8") and the
    /// older ones ("48 6B 10 41 0C 1A F8 C4": three header bytes, data, a checksum).
    /// Long answers are put back together, and several computers answering one request
    /// (engine, gearbox) each keep their own answer.
    static func parseCANLines(_ lines: [String]) -> [String: [UInt8]] {
        let proto = activeProtocol
        if proto >= 1 && proto <= 5 { return parseLegacy(lines) }
        return parseCAN(lines, proto: proto)
    }

    private static func hexBytes(_ line: String) -> [String]? {
        let toks = line.split(separator: " ").map(String.init)
        guard toks.count >= 2, toks.allSatisfy({ tok in !tok.isEmpty && tok.allSatisfy { $0.isHexDigit } }) else { return nil }
        return toks
    }

    private static func parseCAN(_ lines: [String], proto: Int) -> [String: [UInt8]] {
        var data: [String: [UInt8]] = [:]
        var expected: [String: Int] = [:]
        for line in lines {
            guard let toks = hexBytes(line) else { continue }
            let header: String
            let rest: [String]
            if toks[0].count == 3 {
                header = toks[0].uppercased()
                rest = Array(toks.dropFirst())
            } else if toks[0].count == 2 && toks.count > 5 && (proto == 7 || proto == 9 || proto == 0) {
                header = toks[0..<4].joined().uppercased()
                rest = Array(toks.dropFirst(4))
            } else {
                continue
            }
            let b = rest.compactMap { UInt8($0, radix: 16) }
            guard let first = b.first else { continue }
            switch first >> 4 {
            case 0:     // single frame
                let n = Int(first & 0x0F)
                data[header] = Array(b.dropFirst().prefix(n))
                expected[header] = n
            case 1:     // first frame of a long answer
                guard b.count > 1 else { continue }
                expected[header] = (Int(first & 0x0F) << 8) | Int(b[1])
                data[header] = Array(b.dropFirst(2))
            case 2:     // following frames
                data[header, default: []].append(contentsOf: b.dropFirst())
            default:
                continue
            }
        }
        var out: [String: [UInt8]] = [:]
        for (h, d) in data {
            if let n = expected[h] { out[h] = Array(d.prefix(n)) } else { out[h] = d }
        }
        return out
    }

    /// J1850, ISO 9141-2 and KWP2000: each line is [priority, target, sender, data..., checksum].
    /// Answers are reshaped to look like CAN's, so the rest of the app reads them the same way:
    /// fault codes get a count byte, and vehicle info (09) its parts in order.
    private static func parseLegacy(_ lines: [String]) -> [String: [UInt8]] {
        var bySender: [String: [[UInt8]]] = [:]
        var order: [String] = []
        for line in lines {
            guard let toks = hexBytes(line) else { continue }
            let b = toks.compactMap { UInt8($0, radix: 16) }
            guard b.count >= 5 else { continue }
            let sender = String(format: "%02X", b[2])
            let body = Array(b[3..<(b.count - 1)])          // drop the header and the checksum
            if bySender[sender] == nil { order.append(sender) }
            bySender[sender, default: []].append(body)
        }
        var out: [String: [UInt8]] = [:]
        for sender in order {
            guard let msgs = bySender[sender], let first = msgs.first, let mode = first.first else { continue }
            switch mode {
            case 0x43, 0x47, 0x4A:
                // Each line holds up to three codes, with no count.
                let pairs = msgs.flatMap { $0.dropFirst() }
                out[sender] = [mode, UInt8(min(pairs.count / 2, 255))] + pairs
            case 0x49 where first.count >= 3:
                // [49, pid, part number, 4 bytes] per line.
                let parts = msgs.filter { $0.count >= 3 }.sorted { $0[2] < $1[2] }
                out[sender] = [mode, first[1], UInt8(parts.count)] + parts.flatMap { $0.dropFirst(3) }
            default:
                out[sender] = first
            }
        }
        return out
    }

    /// The payload that answers `mode` (and `pid`, when given), preferring the engine computer.
    static func pickResponse(_ frames: [String: [UInt8]], mode: UInt8, pid: UInt8? = nil,
                             prefer: [String] = ["7E8", "18DAF110", "10", "7E9", "7EA"]) -> [UInt8]? {
        let want = mode &+ 0x40
        let order = prefer.filter { frames[$0] != nil } + frames.keys.sorted().filter { !prefer.contains($0) }
        for h in order {
            if let d = frames[h], d.first == want, pid.map({ d.count > 1 && d[1] == $0 }) ?? true { return d }
        }
        return nil
    }

    /// Supported values from every computer that answered a 01 00 / 20 / 40 ... request.
    static func supportedFromAll(_ frames: [String: [UInt8]], base: UInt8) -> Set<UInt8> {
        var out = Set<UInt8>()
        for d in frames.values where d.count >= 6 && d[0] == 0x41 && d[1] == base {
            out.formUnion(decodeSupported(d))
        }
        return out
    }

    static func decodeSupported(_ p: [UInt8]?) -> Set<UInt8> {
        guard let p, p.count >= 6 else { return [] }
        let base = p[1]
        let bits = (UInt32(p[2]) << 24) | (UInt32(p[3]) << 16) | (UInt32(p[4]) << 8) | UInt32(p[5])
        var out = Set<UInt8>()
        for i in 0..<32 where bits & (UInt32(1) << UInt32(31 - i)) != 0 {
            out.insert(base &+ UInt8(i + 1))
        }
        return out
    }

    static func decode(_ def: PIDDef, _ p: [UInt8]?) -> Double? {
        guard let p, p.count >= 2 + def.bytes, p[1] == def.pid else { return nil }
        let args = p[2..<(2 + def.bytes)].map { Double($0) }
        let v = def.decode(args)
        return (v * 100).rounded() / 100
    }

    /// Freeze frame (mode 02) answer: [0x42, pid, frame, A, B...] — the values
    /// the engine computer saved at the moment a fault code was stored.
    static func decodeFreeze(_ def: PIDDef, _ p: [UInt8]?) -> Double? {
        guard let p, p.count >= 3 + def.bytes, p[1] == def.pid else { return nil }
        let args = p[3..<(3 + def.bytes)].map { Double($0) }
        return (def.decode(args) * 100).rounded() / 100
    }

    /// Text such as the VIN (09 02) or ECU name (09 0A): [0x49, pid, count, ASCII...].
    static func ascii(_ p: [UInt8]?) -> String? {
        guard let p, p.count > 3 else { return nil }
        let chars = p.dropFirst(3).filter { $0 >= 0x20 && $0 < 0x7F }
        let text = String(decoding: chars, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// Shows a value as the app displays it: text for state values, a number otherwise.
    static func display(_ def: PIDDef, _ value: Double) -> String? {
        def.text.map { $0(value) }
    }

    /// 0101: is the check-engine light on.
    static func milOn(_ p: [UInt8]?) -> Bool? {
        guard let p, p.count >= 3, p[1] == 0x01 else { return nil }
        return p[2] & 0x80 != 0
    }

    static func dtcString(_ b1: UInt8, _ b2: UInt8) -> String {
        let letters: [Character] = ["P", "C", "B", "U"]
        let hex = "0123456789ABCDEF".map { $0 }
        return String([letters[Int(b1 >> 6)],
                       hex[Int((b1 >> 4) & 0x3)], hex[Int(b1 & 0xF)],
                       hex[Int(b2 >> 4)], hex[Int(b2 & 0xF)]])
    }

    /// Mode 03 / 07 / 0A answer on CAN: [0x43, count, b1, b2, b1, b2, ...]
    static func decodeDTCs(_ p: [UInt8]?) -> [String] {
        guard let p, p.count >= 2 else { return [] }
        let body = Array(p.dropFirst(2))
        var codes: [String] = []
        var i = 0
        while i + 1 < body.count {
            let b1 = body[i], b2 = body[i + 1]
            i += 2
            if b1 == 0 && b2 == 0 { continue }
            let code = dtcString(b1, b2)
            if !codes.contains(code) { codes.append(code) }
        }
        return codes
    }
}
