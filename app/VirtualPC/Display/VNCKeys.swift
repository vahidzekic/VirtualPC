import UIKit

/// X11 keysym kodovi koje VNC šalje. QEMU ih prevodi u PS/2 scancode po US rasporedu.
enum Keysym {
    static let backspace: UInt32 = 0xff08
    static let tab: UInt32 = 0xff09
    static let enter: UInt32 = 0xff0d
    static let pause: UInt32 = 0xff13
    static let scrollLock: UInt32 = 0xff14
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
    static let printScreen: UInt32 = 0xff61
    static let insert: UInt32 = 0xff63
    static let menu: UInt32 = 0xff67                // taster za kontekstni meni
    static let numLock: UInt32 = 0xff7f
    static let shift: UInt32 = 0xffe1
    static let rightShift: UInt32 = 0xffe2
    static let control: UInt32 = 0xffe3
    static let rightControl: UInt32 = 0xffe4
    static let capsLock: UInt32 = 0xffe5
    static let alt: UInt32 = 0xffe9
    static let rightAlt: UInt32 = 0xffea
    static let windows: UInt32 = 0xffeb             // Super_L: Start meni u Windows-u
    static let rightWindows: UInt32 = 0xffec
    static func f(_ n: Int) -> UInt32 { 0xffbe + UInt32(n - 1) }   // F1…F12
    static func letter(_ c: Character) -> UInt32 { c.unicodeScalars.first!.value }   // npr. "e" za Win+E

    static let modifiers: Set<UInt32> = [shift, rightShift, control, rightControl, alt, rightAlt,
                                         windows, rightWindows]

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

    /// Hardverska tastatura (Magic Keyboard, Bluetooth): HID kod fizičkog tastera → keysym US tastature.
    /// Ide po položaju tastera, ne po znaku, pa radi isto bez obzira na raspored podešen na telefonu,
    /// a pritisak i puštanje uvek šalju isti keysym. Shift/Ctrl/Alt stižu kao zasebni tasteri.
    static func forHID(_ code: UIKeyboardHIDUsage) -> UInt32? {
        let c = code.rawValue
        switch c {
        case 0x04...0x1D: return 0x61 + UInt32(c - 0x04)          // a…z
        case 0x1E...0x26: return 0x31 + UInt32(c - 0x1E)          // 1…9
        case 0x27: return 0x30                                    // 0
        case 0x28: return enter
        case 0x29: return escape
        case 0x2A: return backspace
        case 0x2B: return tab
        case 0x2C: return 0x20                                    // razmak
        case 0x2D: return 0x2d                                    // -
        case 0x2E: return 0x3d                                    // =
        case 0x2F: return 0x5b                                    // [
        case 0x30: return 0x5d                                    // ]
        case 0x31, 0x32: return 0x5c                              // \ (i ISO #)
        case 0x33: return 0x3b                                    // ;
        case 0x34: return 0x27                                    // '
        case 0x35: return 0x60                                    // `
        case 0x36: return 0x2c                                    // ,
        case 0x37: return 0x2e                                    // .
        case 0x38: return 0x2f                                    // /
        case 0x39: return capsLock
        case 0x3A...0x45: return f(c - 0x3A + 1)                  // F1…F12
        case 0x46: return printScreen
        case 0x47: return scrollLock
        case 0x48: return pause
        case 0x49: return insert
        case 0x4A: return home
        case 0x4B: return pageUp
        case 0x4C: return delete
        case 0x4D: return end
        case 0x4E: return pageDown
        case 0x4F: return right
        case 0x50: return left
        case 0x51: return down
        case 0x52: return up
        case 0x53: return numLock
        case 0x54: return 0xffaf                                  // numerička /
        case 0x55: return 0xffaa                                  // numerička *
        case 0x56: return 0xffad                                  // numerička -
        case 0x57: return 0xffab                                  // numerička +
        case 0x58: return 0xff8d                                  // numerički Enter
        case 0x59...0x61: return 0xffb1 + UInt32(c - 0x59)        // numerički 1…9
        case 0x62: return 0xffb0                                  // numerički 0
        case 0x63: return 0xffae                                  // numerička tačka
        case 0x64: return 0x3c                                    // ISO taster levo od Z (< >)
        case 0x65: return menu
        case 0xE0: return control
        case 0xE1: return shift
        case 0xE2: return alt
        case 0xE3: return windows
        case 0xE4: return rightControl
        case 0xE5: return rightShift
        case 0xE6: return rightAlt
        case 0xE7: return rightWindows
        default: return nil
        }
    }
}
