import Foundation
import UIKit
import Network

extension RetroArchServerManager {
    func handleNewTCP(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveTCPLine(conn: conn, buffer: Data(), session: nil)
    }

    private func receiveTCPLine(conn: NWConnection, buffer: Data, session: ClientSession?) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data, !data.isEmpty {
                buf.append(data)
                while let nlIndex = buf.firstIndex(of: 0x0A) {
                    let lineData = buf.subdata(in: 0..<nlIndex)
                    buf.removeSubrange(0...nlIndex)
                    if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty {
                        let updatedSession = self.handleJSONCommand(line, conn: conn, session: session)
                        if updatedSession !== session {
                            self.receiveTCPLine(conn: conn, buffer: buf, session: updatedSession)
                            return
                        }
                    }
                }
            }
            if isComplete || error != nil {
                if let s = session { self.removeSession(s.sessionId) }
                conn.cancel()
                return
            }
            self.receiveTCPLine(conn: conn, buffer: buf, session: session)
        }
    }

    private func handleJSONCommand(_ line: String, conn: NWConnection, session: ClientSession?) -> ClientSession? {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let m = json["m"] as? String else { return session }

        switch m {
        case "hello":
            let pv = json["pv"] as? Int ?? 0
            guard pv == 1 else {
                sendJSON(["m": "err", "code": "bad_version", "msg": "Protocolo incompatible"], on: conn)
                conn.cancel()
                return nil
            }
            let inToken = json["token"] as? String ?? ""
            let inCode = json["code"] as? String ?? ""
            let isProbe = json["probe"] as? Bool ?? false
            if !((!inToken.isEmpty && inToken == tokenHex) || (!inCode.isEmpty && inCode == pairCode)) {
                sendJSON(["m": "err", "code": "bad_code", "msg": "Código o token incorrecto"], on: conn)
                conn.cancel()
                return nil
            }
            let hostName = UIDevice.current.name
            if isProbe {
                sendJSON(["m": "ok", "session_id": 0, "udp_port": 26761, "token": tokenHex, "mode": "retroarch", "slot": 0, "role": "wiimote", "player": 1, "name": hostName, "modes": ["retroarch"], "pad": "retropad", "half": NSNull(), "side": NSNull(), "nunchuk": "none", "screen_only": false], on: conn)
                conn.cancel()
                return nil
            }
            let usedSlots = Set(sessions.values.map { $0.slot })
            guard let freeSlot = (0..<4).first(where: { !usedSlots.contains($0) }) else {
                sendJSON(["m": "err", "code": "busy", "msg": "4 jugadores conectados"], on: conn)
                conn.cancel()
                return nil
            }
            let sid = nextSessionId
            nextSessionId &+= 1
            let clientName = json["name"] as? String ?? "iPhone"
            let requestedPad = json["pad"] as? String ?? "retropad"
            let effectivePad = (requestedPad == "nes") ? "nes" : "retropad"
            let newSession = ClientSession(sessionId: sid, slot: freeSlot, name: clientName, connection: conn)
            newSession.padKind = effectivePad
            sessions[sid] = newSession
            updateClientList()
            sendJSON(["m": "ok", "session_id": sid, "udp_port": 26761, "token": tokenHex, "mode": "retroarch", "slot": freeSlot, "role": "wiimote", "player": freeSlot + 1, "name": hostName, "modes": ["retroarch"], "pad": effectivePad, "half": NSNull(), "side": NSNull(), "nunchuk": "none", "screen_only": false], on: conn)
            sendJSON(["m": "game", "console": NSNull(), "system": "", "core": "", "title": "RetroArch iPad", "path": ""], on: conn)
            return newSession

        case "mode":
            sendJSON(["m": "mode", "mode": "retroarch", "by": "pc"], on: conn)
            return session

        case "pad":
            guard let s = session else { return nil }
            let req = json["pad"] as? String ?? "retropad"
            if req == "gun" { sendJSON(["m": "notice", "text": "Pistola no disponible en iPad; usando RetroPad."], on: conn) }
            else if req == "nes" || req == "retropad" { s.padKind = req }
            let layout: Any = json["layout"] as? String ?? NSNull()
            sendJSON(["m": "pad", "pad": s.padKind, "layout": layout, "half": NSNull(), "side": NSNull(), "player": s.slot + 1], on: conn)
            return s

        case "hotkey":
            let name = json["name"] as? String ?? ""
            let down = json["down"] as? Bool ?? true
            if let hk = RetroArchPacket.hotkey(name: name) {
                if hk.hold {
                    if down { session?.activeHoldCommands.insert(hk.cmd) } else { session?.activeHoldCommands.remove(hk.cmd) }
                } else if down { sendRetroArchCommand(hk.cmd) }
                sendJSON(["m": "hotkey", "name": name, "down": down, "ok": true], on: conn)
            } else {
                sendJSON(["m": "hotkey", "name": name, "down": down, "ok": false], on: conn)
            }
            return session

        case "ping":
            sendJSON(["m": "pong", "t": json["t"] ?? 0], on: conn)
            return session

        case "bye":
            if let s = session { removeSession(s.sessionId) }
            conn.cancel()
            return nil

        default:
            return session
        }
    }

    private func sendJSON(_ dict: [String: Any], on conn: NWConnection) {
        guard var data = try? JSONSerialization.data(withJSONObject: dict) else { return }
        data.append(0x0A)
        conn.send(content: data, completion: .idempotent)
    }

    func removeSession(_ sid: UInt32) {
        sessions.removeValue(forKey: sid)
        updateClientList()
    }

    func updateClientList() {
        let list = sessions.values.sorted { $0.slot < $1.slot }.map { "J\($0.slot + 1): \($0.name) (\($0.padKind))" }
        Task { @MainActor in self.connectedClients = list }
    }
}

