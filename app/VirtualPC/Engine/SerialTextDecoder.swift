import Foundation

/// Pretvara bajtove sa serijske konzole u tekst za prikaz: spaja UTF-8 znakove koji su
/// stigli u dva dela, uklanja ANSI escape sekvence (boje, pomeranje kursora) i "\r\n" svodi na "\n".
final class SerialTextDecoder {
    private var pending = Data()
    private var inEscape = false

    func decode(_ data: Data) -> String {
        pending.append(data)
        // Ne seci UTF-8 znak na pola: zadrži nepotpun kraj za sledeći put.
        var cut = pending.count
        var back = 0
        while back < 3, cut - back - 1 >= 0 {
            let b = pending[pending.startIndex + cut - back - 1]
            if b & 0xC0 == 0x80 { back += 1; continue }
            if b & 0x80 != 0 {
                let need = b & 0xE0 == 0xC0 ? 2 : b & 0xF0 == 0xE0 ? 3 : 4
                if back + 1 < need { cut -= back + 1 }
            }
            break
        }
        let chunk = pending.prefix(cut)
        pending = Data(pending.suffix(from: pending.startIndex + cut))
        let text = String(decoding: chunk, as: UTF8.self)

        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            if inEscape {
                // CSI se završava slovom; jednoznakovne sekvence (ESC c, ESC 7…) takođe.
                if ch.isLetter || ch == "~" { inEscape = false }
                continue
            }
            switch ch {
            case "\u{1B}": inEscape = true
            case "\r\n", "\n": out.append("\n")
            case "\r", "\u{07}", "\0": continue
            case "\u{08}": if !out.isEmpty { out.removeLast() }
            default: out.append(ch)
            }
        }
        return out
    }
}
