import Foundation
import Network

/// Wi-Fi OBD readers (ELM327 Wi-Fi type). The reader makes its own Wi-Fi network;
/// you join it in iPhone Settings > Wi-Fi, and the app talks to it over TCP.
/// Most use address 192.168.0.10 and port 35000; some use 192.168.0.123 or port 23.
///
/// Note: iOS doesn't keep Wi-Fi connections running in the background, so with a
/// Wi-Fi reader the app watches the car only while it's open on screen.
final class WiFiLink: NSObject, ObservableObject, OBDTransport {
    @Published var state = "Not connected"
    private(set) var ready = false

    var onData: ((Data) -> Void)?
    var onReady: (() -> Void)?
    var onDisconnected: ((String) -> Void)?

    private var connection: NWConnection?
    private var wanted = false

    var host: String { UserDefaults.standard.string(forKey: AppSettings.wifiHost) ?? "192.168.0.10" }
    var port: UInt16 { UInt16(UserDefaults.standard.integer(forKey: AppSettings.wifiPort)) }

    func connect() {
        wanted = true
        connection?.cancel()
        guard let nwPort = NWEndpoint.Port(rawValue: port == 0 ? 35000 : port) else { state = "Port number isn't valid"; return }
        let c = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        connection = c
        ready = false
        state = "Connecting to \(host):\(nwPort.rawValue)…"
        c.stateUpdateHandler = { [weak self, weak c] newState in
            guard let self, let c, c === self.connection else { return }
            switch newState {
            case .ready:
                self.ready = true
                self.state = "Connected to Wi-Fi reader"
                self.receive(on: c)
                self.onReady?()
            case .waiting(let error):
                self.state = "Waiting: join the reader's Wi-Fi in iPhone Settings (\(error.localizedDescription))"
            case .failed(let error):
                self.lost("Connection failed: \(error.localizedDescription)")
            case .cancelled:
                if self.ready { self.lost("Disconnected") }
            default:
                break
            }
        }
        c.start(queue: .main)
    }

    func disconnect() {
        wanted = false
        connection?.cancel()
        connection = nil
        ready = false
        state = "Not connected"
    }

    private func lost(_ reason: String) {
        let wasReady = ready
        ready = false
        state = reason
        if wasReady { onDisconnected?(reason) }
        // Try again while Wi-Fi is the chosen reader type.
        if wanted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.wanted, !self.ready else { return }
                self.connect()
            }
        }
    }

    private func receive(on c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self, c === self.connection else { return }
            if let data, !data.isEmpty { self.onData?(data) }
            if isComplete || error != nil {
                self.lost(error?.localizedDescription ?? "Reader closed the connection")
                c.cancel()
            } else {
                self.receive(on: c)
            }
        }
    }

    func send(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }
}
