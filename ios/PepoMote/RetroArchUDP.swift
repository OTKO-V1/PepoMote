import Foundation
import UIKit
import Network

extension RetroArchServerManager {
    func handleNewUDP(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveUDP(on: conn)
    }

    private func receiveUDP(on conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.processUDPDatagram(data, replyTo: conn)
            }
            if error == nil {
                self.receiveUDP(on: conn)
            }
        }
    }

    private func processUDPDatagram(_ data: Data, replyTo conn: NWConnection) {
        let bytes = [UInt8](data)
        if bytes.count >= 12, let str = String(bytes: bytes[0..<12], encoding: .utf8), str == "PMPDISCOVER1" {
            let hostName = UIDevice.current.name.replacingOccurrences(of: "\"", with: "")
            let reply = "PMPHERE1 {\"pv\":1,\"name\":\"\(hostName)\",\"tcp\":26761}"
            if let replyData = reply.data(using: .utf8) {
                conn.send(content: replyData, completion: .idempotent)
            }
            return
        }

        guard bytes.count >= 20 else { return }
        let magic = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self).littleEndian }
        guard magic == 0x31504D50 else { return }

        let pktType = bytes[4]
        let sessionId = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian }

        if pktType == 0x02 {
            var pongBytes = Array(bytes[0..<20])
            pongBytes[4] = 0x03
            conn.send(content: Data(pongBytes), completion: .idempotent)
            return
        }

        guard pktType == 0x01, bytes.count >= 72, let session = sessions[sessionId] else { return }
        let flags = bytes[5]
        let stickX = Int8(bitPattern: bytes[6])
        let stickY = Int8(bitPattern: bytes[7])
        let buttons = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 64, as: UInt32.self).littleEndian }

        var stickRX: Int8 = 0
        var stickRY: Int8 = 0
        if (flags & 0x04) != 0 && bytes.count >= 74 {
            stickRX = Int8(bitPattern: bytes[72])
            stickRY = Int8(bitPattern: bytes[73])
        }

        let menuDown = (buttons & (1 << 8)) != 0
        if menuDown && !session.menuWasDown {
            sendRetroArchCommand("MENU_TOGGLE")
        }
        session.menuWasDown = menuDown

        let ffDown = (buttons & (1 << 28)) != 0
        if ffDown && !session.ffWasDown {
            session.activeHoldCommands.insert("FAST_FORWARD_HOLD")
        } else if !ffDown && session.ffWasDown {
            session.activeHoldCommands.remove("FAST_FORWARD_HOLD")
        }
        session.ffWasDown = ffDown

        let mapped = RetroArchPacket.mapPadState(
            padKind: session.padKind,
            flags: flags,
            stickX: stickX,
            stickY: stickY,
            stickRX: stickRX,
            stickRY: stickRY,
            buttons: buttons
        )
        session.lastButtons = mapped.buttons
        session.lastAxes = mapped.axes
        Task { @MainActor in self.packetCount &+= 1 }
    }
}
