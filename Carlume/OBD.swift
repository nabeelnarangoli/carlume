import Foundation

enum OBD {
    static var pids: [PIDDef] { PIDCatalog.all }

    /// Turns the reader's headers-on text ("7E8 06 41 0C 1A F8 ...") into
    /// [sender: payload]. Reassembles long answers sent in several frames.
    static func parseCANLines(_ lines: [String]) -> [String: [UInt8]] {
        var data: [String: [UInt8]] = [:]
        var expected: [String: Int] = [:]
        for line in lines {
            let toks = line.split(separator: " ").map(String.init)
            guard toks.count >= 2, toks.allSatisfy({ tok in tok.allSatisfy { $0.isHexDigit } }) else { continue }
            let header: String
            let rest: [String]
            if toks[0].count == 3 {
                header = toks[0].uppercased()
                rest = Array(toks.dropFirst())
            } else if toks[0].count == 2 && toks.count > 5 {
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

    /// The payload that answers `mode`, preferring the engine computer (7E8).
    static func pickResponse(_ frames: [String: [UInt8]], mode: UInt8, prefer: [String] = ["7E8", "7E9", "7EA"]) -> [UInt8]? {
        let want = mode &+ 0x40
        let order = prefer.filter { frames[$0] != nil } + frames.keys.sorted().filter { !prefer.contains($0) }
        for h in order {
            if let d = frames[h], d.first == want { return d }
        }
        return nil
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
