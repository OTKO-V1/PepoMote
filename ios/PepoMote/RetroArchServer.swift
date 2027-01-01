import Foundation
import SwiftUI
import Network

final class RetroArchServerManager: ObservableObject, @unchecked Sendable {
    static let shared = RetroArchServerManager()

    @Published var isRunning = false
    @Published var localIP: String = "0.0.0.0"
    @Published var pairCode: String = "0000"
    @Published var pairURL: String = ""
    @Published var connectedClients: [String] = []
    @Published var packetCount: UInt64 = 0
    @Published var statusText: String = "Detenido"
    @Published var keepAliveAudio: Bool = true

    let queue = DispatchQueue(label: "dev.pepotech.pepomote.retroserver", qos: .userInteractive)
    private var tcpListener: NWListener?
    private var udpListener: NWListener?
    private var raPadConnections: [Int: NWConnection] = [:]
    private var raCmdConnection: NWConnection?
    private let audioKeepAlive = SilentAudioKeepAlive()

    var tokenHex: String = ""
    var sessions: [UInt32: ClientSession] = [:]
    var nextSessionId: UInt32 = 100
    private var frameTimer: DispatchSourceTimer?

    final class ClientSession: @unchecked Sendable {
        let sessionId: UInt32
        let slot: Int
        var name: String
        var padKind: String = "retropad"
        let connection: NWConnection
        var lastButtons: UInt16 = 0
        var lastAxes: [Int16] = [0, 0, 0, 0]
        var lastSentButtons: UInt16 = 0
        var lastSentAxes: [Int16] = [0, 0, 0, 0]
        var rrControlIndex: Int = 0
        var menuWasDown = false
        var ffWasDown = false
        var activeHoldCommands: Set<String> = []

        init(sessionId: UInt32, slot: Int, name: String, connection: NWConnection) {
            self.sessionId = sessionId
            self.slot = slot
            self.name = name
            self.connection = connection
        }
    }

    init() {
        regenerateCredentials()
        refreshIP()
    }

    func refreshIP() {
        let ip = SilentAudioKeepAlive.getWiFiIPAddress() ?? "Sin Wi-Fi"
        let hostName = UIDevice.current.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "iPad"
        let url = "pepomote://pair?v=1&host=\(ip)&port=26761&t=\(tokenHex)&name=\(hostName)"
        DispatchQueue.main.async {
            self.localIP = ip
            self.pairURL = url
        }
    }

    func regenerateCredentials() {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        tokenHex = bytes.map { String(format: "%02x", $0) }.joined()
        let code = String(format: "%04d", Int.random(in: 1000...9999))
        DispatchQueue.main.async { self.pairCode = code }
        refreshIP()
    }

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    func start() {
        guard !isRunning else { return }
        if tokenHex.isEmpty { regenerateCredentials() } else { refreshIP() }
        if keepAliveAudio { audioKeepAlive.start() }
        queue.async { [weak self] in self?.startNetworking() }
    }

    func stop() {
        audioKeepAlive.stop()
        queue.async { [weak self] in
            guard let self else { return }
            self.frameTimer?.cancel()
            self.frameTimer = nil
            self.tcpListener?.cancel()
            self.tcpListener = nil
            self.udpListener?.cancel()
            self.udpListener = nil
            for (_, s) in self.sessions { s.connection.cancel() }
            self.sessions.removeAll()
            for (_, c) in self.raPadConnections { c.cancel() }
            self.raPadConnections.removeAll()
            self.raCmdConnection?.cancel()
            self.raCmdConnection = nil

            DispatchQueue.main.async {
                self.isRunning = false
                self.connectedClients = []
                self.statusText = "Detenido"
            }
        }
    }

    private func startNetworking() {
        do {
            for slot in 0..<4 {
                let port = NWEndpoint.Port(rawValue: RetroArchPacket.defaultBasePort + UInt16(slot))!
                let conn = NWConnection(host: "127.0.0.1", port: port, using: .udp)
                conn.start(queue: queue)
                raPadConnections[slot] = conn
            }
            let cmdConn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: RetroArchPacket.defaultCmdPort)!, using: .udp)
            cmdConn.start(queue: queue)
            raCmdConnection = cmdConn

            let tcpParams = NWParameters.tcp
            tcpParams.allowLocalEndpointReuse = true
            let tcp = try NWListener(using: tcpParams, on: NWEndpoint.Port(rawValue: RetroArchPacket.pmpPort)!)
            let hostName = UIDevice.current.name
            let txtData = NetService.data(fromTXTRecord: [
                "pv": "1".data(using: .utf8)!,
                "name": hostName.data(using: .utf8)!
            ])
            tcp.service = NWListener.Service(name: hostName, type: "_pepomote._tcp", domain: nil, txtRecord: txtData)
            tcp.newConnectionHandler = { [weak self] conn in self?.handleNewTCP(conn) }
            tcp.start(queue: queue)
            tcpListener = tcp

            let udpParams = NWParameters.udp
            udpParams.allowLocalEndpointReuse = true
            let udp = try NWListener(using: udpParams, on: NWEndpoint.Port(rawValue: RetroArchPacket.pmpPort)!)
            udp.newConnectionHandler = { [weak self] conn in self?.handleNewUDP(conn) }
            udp.start(queue: queue)
            udpListener = udp

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(16))
            timer.setEventHandler { [weak self] in self?.tick60Hz() }
            timer.resume()
            frameTimer = timer

            DispatchQueue.main.async {
                self.isRunning = true
                self.statusText = "Escuchando en puerto 26761"
            }
        } catch {
            DispatchQueue.main.async {
                self.isRunning = false
                self.statusText = "Error de red: \(error.localizedDescription)"
            }
        }
    }

    private func tick60Hz() {
        for (_, session) in sessions {
            for cmd in session.activeHoldCommands { sendRetroArchCommand(cmd) }
            guard let raConn = raPadConnections[session.slot] else { continue }
            var sent = false
            for offset in 0..<20 {
                let idx = (session.rrControlIndex + offset) % 20
                let curVal: Int16 = idx < 16 ? (((session.lastButtons & (1 << idx)) != 0) ? 1 : 0) : session.lastAxes[idx - 16]
                let prevVal: Int16 = idx < 16 ? (((session.lastSentButtons & (1 << idx)) != 0) ? 1 : 0) : session.lastSentAxes[idx - 16]
                if curVal != prevVal {
                    let pkt = RetroArchPacket.encodeRemoteMessage(port: Int32(session.slot), controlIndex: idx, state: curVal)
                    raConn.send(content: pkt, completion: .idempotent)
                    if idx < 16 {
                        if curVal != 0 { session.lastSentButtons |= (1 << idx) } else { session.lastSentButtons &= ~(1 << idx) }
                    } else {
                        session.lastSentAxes[idx - 16] = curVal
                    }
                    session.rrControlIndex = (idx + 1) % 20
                    sent = true
                    break
                }
            }
            if !sent {
                let idx = session.rrControlIndex
                let curVal: Int16 = idx < 16 ? (((session.lastButtons & (1 << idx)) != 0) ? 1 : 0) : session.lastAxes[idx - 16]
                let pkt = RetroArchPacket.encodeRemoteMessage(port: Int32(session.slot), controlIndex: idx, state: curVal)
                raConn.send(content: pkt, completion: .idempotent)
                session.rrControlIndex = (idx + 1) % 20
            }
        }
    }

    func sendRetroArchCommand(_ cmd: String) {
        guard let data = (cmd + "\n").data(using: .utf8) else { return }
        raCmdConnection?.send(content: data, completion: .idempotent)
    }
}
