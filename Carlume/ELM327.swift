import Foundation

/// Anything that can carry text to and from an ELM327-type reader
/// (the Bluetooth link, or the pretend car in demo mode).
protocol OBDTransport: AnyObject {
    var onData: ((Data) -> Void)? { get set }
    func send(_ data: Data)
}

enum ELMError: Error {
    case timeout(String)
    case blocked(String)
}

/// Sends one command at a time and collects the answer up to the '>' prompt.
/// Everything runs on the main thread (Core Bluetooth delivers there too).
final class ELM327 {
    typealias Completion = (Result<[String], Error>) -> Void

    private let transport: OBDTransport
    private var buffer = ""
    private var pending: (cmd: String, id: Int, done: Completion)?
    private var queue: [(cmd: String, timeout: TimeInterval, done: Completion)] = []
    private var nextID = 0
    var header = "7DF"

    init(transport: OBDTransport) {
        self.transport = transport
        transport.onData = { [weak self] data in self?.received(data) }
    }

    func command(_ cmd: String, timeout: TimeInterval = 4, done: @escaping Completion) {
        // The read-only guard: nothing that could change the car leaves the phone.
        guard ReadOnlyGuard.isAllowed(cmd) else {
            ReaderTrace.shared.add("blocked", cmd)
            done(.failure(ELMError.blocked(cmd)))
            return
        }
        queue.append((cmd, timeout, done))
        pump()
    }

    /// Fails everything still waiting (used when the reader disconnects).
    func cancelAll() {
        let waiting = queue
        queue = []
        if let p = pending { pending = nil; p.done(.failure(ELMError.timeout(p.cmd))) }
        for item in waiting { item.done(.failure(ELMError.timeout(item.cmd))) }
    }

    private func pump() {
        guard pending == nil, !queue.isEmpty else { return }
        let item = queue.removeFirst()
        nextID += 1
        let id = nextID
        pending = (item.cmd, id, item.done)
        buffer = ""
        ReaderTrace.shared.add("→", item.cmd)
        transport.send(Data((item.cmd + "\r").utf8))
        DispatchQueue.main.asyncAfter(deadline: .now() + item.timeout) { [weak self] in
            guard let self, let p = self.pending, p.id == id else { return }
            let partial = self.buffer.replacingOccurrences(of: "\r", with: " | ").replacingOccurrences(of: "\n", with: "")
            ReaderTrace.shared.add("✕", "\(p.cmd): no answer in \(Int(item.timeout)) s" + (partial.isEmpty ? "" : ", got only: \(partial)"))
            self.pending = nil
            p.done(.failure(ELMError.timeout(p.cmd)))
            self.pump()
        }
    }

    private func received(_ data: Data) {
        buffer += String(decoding: data, as: UTF8.self)
        guard let range = buffer.range(of: ">"), let p = pending else { return }
        let raw = String(buffer[..<range.lowerBound])
        ReaderTrace.shared.add("←", raw.replacingOccurrences(of: "\r", with: " | ").replacingOccurrences(of: "\n", with: "")
                                    .trimmingCharacters(in: CharacterSet(charactersIn: " |")))
        buffer = ""
        pending = nil
        var lines = raw.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.uppercased().hasPrefix("SEARCHING") }
        if let first = lines.first,
           first.replacingOccurrences(of: " ", with: "").uppercased() == p.cmd.replacingOccurrences(of: " ", with: "").uppercased() {
            lines.removeFirst()     // echo was still on
        }
        p.done(.success(lines))
        pump()
    }

    /// Battery voltage measured by the reader at the OBD port, from "12.6V".
    static func parseVoltage(_ lines: [String]) -> Double? {
        guard let line = lines.first else { return nil }
        let digits = line.filter { $0.isNumber || $0 == "." }
        return Double(digits)
    }
}
