import Foundation
import AVFoundation

enum RetroArchPacket {
    static let defaultBasePort: UInt16 = 55400
    static let defaultCmdPort: UInt16 = 55355
    static let pmpPort: UInt16 = 26761
    static let messageLen = 20
    static let deviceJoypad: Int32 = 1
    static let deviceAnalog: Int32 = 5

    static let idB = 0
    static let idY = 1
    static let idSelect = 2
    static let idStart = 3
    static let idUp = 4
    static let idDown = 5
    static let idLeft = 6
    static let idRight = 7
    static let idA = 8
    static let idX = 9
    static let idL = 10
    static let idR = 11
    static let idL2 = 12
    static let idR2 = 13
    static let idL3 = 14
    static let idR3 = 15

    static let hotkeys: [String: (cmd: String, hold: Bool)] = [
        "menu": ("MENU_TOGGLE", false),
        "save_state": ("SAVE_STATE", false),
        "load_state": ("LOAD_STATE", false),
        "slot_plus": ("STATE_SLOT_PLUS", false),
        "slot_minus": ("STATE_SLOT_MINUS", false),
        "fast_forward": ("FAST_FORWARD_HOLD", true),
        "fast_forward_toggle": ("FAST_FORWARD", false),
        "rewind": ("REWIND", true),
        "slow_motion": ("SLOWMOTION_HOLD", true),
        "pause": ("PAUSE_TOGGLE", false),
        "frame_advance": ("FRAMEADVANCE", false),
        "reset": ("RESET", false),
        "screenshot": ("SCREENSHOT", false),
        "fullscreen": ("FULLSCREEN_TOGGLE", false),
        "mute": ("MUTE", false),
        "volume_up": ("VOLUME_UP", false),
        "volume_down": ("VOLUME_DOWN", false),
        "close_content": ("CLOSE_CONTENT", false),
        "quit": ("QUIT", false),
        "shader_next": ("SHADER_NEXT", false),
        "shader_prev": ("SHADER_PREV", false),
        "shader_toggle": ("SHADER_TOGGLE", false),
        "disk_eject": ("DISK_EJECT_TOGGLE", false),
        "disk_next": ("DISK_NEXT", false),
        "disk_prev": ("DISK_PREV", false),
        "osk": ("OSK", false),
        "game_focus": ("GAME_FOCUS_TOGGLE", false),
        "grab_mouse": ("GRAB_MOUSE_TOGGLE", false),
        "turbo_fire": ("TURBO_FIRE_TOGGLE", false)
    ]

    static func encodeRemoteMessage(port: Int32, controlIndex: Int, state: Int16) -> Data {
        let device: Int32
        let index: Int32
        let id: Int32
        if controlIndex < 16 {
            device = deviceJoypad
            index = 0
            id = Int32(controlIndex)
        } else {
            device = deviceAnalog
            let axis = controlIndex - 16
            index = Int32(axis / 2)
            id = Int32(axis % 2)
        }

        var data = Data(capacity: messageLen)
        var pLE = port.littleEndian
        var dLE = device.littleEndian
        var iLE = index.littleEndian
        var idLE = id.littleEndian
        var sLE = state.littleEndian
        var pad: UInt16 = 0

        withUnsafeBytes(of: &pLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &dLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &iLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &idLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &sLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &pad) { data.append(contentsOf: $0) }
        return data
    }

    static func axisFromStick(_ v: Int8, invert: Bool) -> Int16 {
        let clamped = max(-127, min(127, Int(v)))
        let signed = invert ? -clamped : clamped
        let scaled = (signed * 32767) / 127
        return Int16(max(-32768, min(32767, scaled)))
    }

    static func mapPadState(padKind: String, flags: UInt8, stickX: Int8, stickY: Int8, stickRX: Int8, stickRY: Int8, buttons: UInt32) -> (buttons: UInt16, axes: [Int16]) {
        var outButtons: UInt16 = 0
        func mapBit(_ pmpBit: Int, _ retroId: Int) {
            if (buttons & (1 << pmpBit)) != 0 {
                outButtons |= (1 << retroId)
            }
        }

        if padKind == "nes" {
            mapBit(9, idB)
            mapBit(10, idA)
            mapBit(0, idX)
            mapBit(1, idY)
            mapBit(6, idStart)
            mapBit(7, idSelect)
            mapBit(2, idUp)
            mapBit(3, idDown)
            mapBit(4, idLeft)
            mapBit(5, idRight)
            return (outButtons, [0, 0, 0, 0])
        } else {
            mapBit(0, idA)
            mapBit(1, idB)
            mapBit(19, idX)
            mapBit(20, idY)
            mapBit(21, idL)
            mapBit(22, idR)
            mapBit(23, idL2)
            mapBit(24, idR2)
            mapBit(25, idL3)
            mapBit(26, idR3)
            mapBit(6, idStart)
            mapBit(7, idSelect)
            mapBit(2, idUp)
            mapBit(3, idDown)
            mapBit(4, idLeft)
            mapBit(5, idRight)

            let sticksValid = (flags & 0x02) != 0
            let extValid = sticksValid && ((flags & 0x04) != 0)
            let lx: Int16 = sticksValid ? axisFromStick(stickX, invert: false) : 0
            let ly: Int16 = sticksValid ? axisFromStick(stickY, invert: true) : 0
            let rx: Int16 = extValid ? axisFromStick(stickRX, invert: false) : 0
            let ry: Int16 = extValid ? axisFromStick(stickRY, invert: true) : 0
            return (outButtons, [lx, ly, rx, ry])
        }
    }
}

final class SilentAudioKeepAlive {
    private var player: AVAudioPlayer?

    func start() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let sampleRate: UInt32 = 8000
            let numSamples: UInt32 = 8000
            let dataSize = numSamples * 2
            let fileSize = 36 + dataSize
            var wav = Data(capacity: Int(44 + dataSize))

            func appendASCII(_ s: String) { wav.append(contentsOf: s.utf8) }
            func appendU32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) } }
            func appendU16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) } }

            appendASCII("RIFF"); appendU32(fileSize); appendASCII("WAVE")
            appendASCII("fmt "); appendU32(16); appendU16(1); appendU16(1)
            appendU32(sampleRate); appendU32(sampleRate * 2); appendU16(2); appendU16(16)
            appendASCII("data"); appendU32(dataSize)
            wav.append(Data(count: Int(dataSize)))

            let p = try AVAudioPlayer(data: wav)
            p.numberOfLoops = -1
            p.volume = 0.0
            p.prepareToPlay()
            p.play()
            player = p
        } catch {
        }
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}
