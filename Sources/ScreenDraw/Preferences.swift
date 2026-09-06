import AppKit
import Carbon.HIToolbox
import Foundation

enum Preferences {
    private static let defaults = UserDefaults.standard

    static var haloEnabled: Bool {
        get { defaults.object(forKey: "haloEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "haloEnabled") }
    }

    static var spotlightEnabled: Bool {
        get { defaults.bool(forKey: "spotlightEnabled") }
        set { defaults.set(newValue, forKey: "spotlightEnabled") }
    }

    static var fadeEnabled: Bool {
        get { defaults.bool(forKey: "fadeEnabled") }
        set { defaults.set(newValue, forKey: "fadeEnabled") }
    }

    static var fadeDuration: TimeInterval {
        get {
            let value = defaults.double(forKey: "fadeDuration")
            return value > 0 ? value : 3
        }
        set { defaults.set(newValue, forKey: "fadeDuration") }
    }

    static var hotkeyCode: UInt32 {
        get {
            let value = defaults.object(forKey: "hotkeyCode") as? Int
            return UInt32(value ?? Int(kVK_ANSI_D))
        }
        set { defaults.set(Int(newValue), forKey: "hotkeyCode") }
    }

    static var hotkeyCarbonModifiers: UInt32 {
        get {
            let value = defaults.object(forKey: "hotkeyCarbonModifiers") as? Int
            return UInt32(value ?? Int(controlKey | optionKey))
        }
        set { defaults.set(Int(newValue), forKey: "hotkeyCarbonModifiers") }
    }

    static var hotkeyDisplay: String {
        HotKey.format(code: hotkeyCode, carbonModifiers: hotkeyCarbonModifiers)
    }
}

enum HotKey {
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        return carbon
    }

    static func cocoaModifiers(from carbon: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbon & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if carbon & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbon & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbon & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }

    static func format(code: UInt32, carbonModifiers: UInt32) -> String {
        var parts = ""
        if carbonModifiers & UInt32(controlKey) != 0 { parts += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { parts += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts += "⌘" }
        parts += glyph(for: code)
        return parts
    }

    static func glyph(for code: UInt32) -> String {
        switch Int(code) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Escape: return "Esc"
        case kVK_Tab: return "⇥"
        default: return "Key"
        }
    }
}
