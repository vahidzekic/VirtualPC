import UIKit

/// X11 keysym kodovi koje VNC šalje. QEMU ih prevodi u PS/2 scancode po US rasporedu.
enum Keysym {
    static let backspace: UInt32 = 0xff08
    static let tab: UInt32 = 0xff09
    static let enter: UInt32 = 0xff0d
    static let escape: UInt32 = 0xff1b
    static let delete: UInt32 = 0xffff
    static let home: UInt32 = 0xff50
    static let left: UInt32 = 0xff51
    static let up: UInt32 = 0xff52
    static let right: UInt32 = 0xff53
    static let down: UInt32 = 0xff54
    static let pageUp: UInt32 = 0xff55
    static let pageDown: UInt32 = 0xff56
    static let end: UInt32 = 0xff57
    static let insert: UInt32 = 0xff63
    static let shift: UInt32 = 0xffe1
    static let control: UInt32 = 0xffe3
    static let alt: UInt32 = 0xffe9
    static let windows: UInt32 = 0xffeb             // Super_L: Start meni u Windows-u
    static let capsLock: UInt32 = 0xffe5
    static func f(_ n: Int) -> UInt32 { 0xffbe + UInt32(n - 1) }   // F1…F12

    /// Znakovi koji na US tastaturi traže Shift.
    private static let shifted = Set("~!@#$%^&*()_+{}|:\"<>?")

    /// Keysym za jedan otkucani znak sa ekranske tastature, i da li treba držati Shift.
    static func forCharacter(_ ch: Character) -> (keysym: UInt32, shift: Bool)? {
        switch ch {
        case "\n", "\r": return (enter, false)
        case "\t": return (tab, false)
        default: break
        }
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return nil }
        let v = scalar.value
        // Latin-1 keysym kodovi su isti kao Unicode. Ostalo (npr. š, ć) US tastatura gosta ionako nema.
        guard (0x20...0x7e).contains(v) else { return nil }
        return (v, ch.isUppercase || shifted.contains(ch))
    }

    /// Hardverska tastatura (Magic Keyboard, Bluetooth): HID kod → keysym, za tastere bez znaka.
    static func forHID(_ code: UIKeyboardHIDUsage) -> UInt32? {
        switch code {
        case .keyboardReturnOrEnter, .keypadEnter: return enter
        case .keyboardEscape: return escape
        case .keyboardDeleteOrBackspace: return backspace
        case .keyboardDeleteForward: return delete
        case .keyboardTab: return tab
        case .keyboardLeftArrow: return left
        case .keyboardRightArrow: return right
        case .keyboardUpArrow: return up
        case .keyboardDownArrow: return down
        case .keyboardHome: return home
        case .keyboardEnd: return end
        case .keyboardPageUp: return pageUp
        case .keyboardPageDown: return pageDown
        case .keyboardInsert: return insert
        case .keyboardLeftShift, .keyboardRightShift: return shift
        case .keyboardLeftControl, .keyboardRightControl: return control
        case .keyboardLeftAlt, .keyboardRightAlt: return alt
        case .keyboardLeftGUI, .keyboardRightGUI: return windows
        case .keyboardCapsLock: return capsLock
        case .keyboardSpacebar: return 0x20
        default:
            let f1 = UIKeyboardHIDUsage.keyboardF1.rawValue
            if (f1...(f1 + 11)).contains(code.rawValue) { return f(code.rawValue - f1 + 1) }
            return nil
        }
    }
}
