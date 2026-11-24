import Foundation

/// cloud-init NoCloud podešavanje za Ubuntu cloud image: korisnik, lozinka, SSH ključ i ime mašine.
/// Seed ISO (labela "cidata") pravi sama aplikacija (ISO9660Writer), pa ništa ne treba raditi na Mac-u.
struct CloudInitConfig: Equatable {
    var hostname: String
    var username: String
    var password: String
    var sshAuthorizedKeys: [String] = []
    /// Promena instance-id znači "nova mašina" za cloud-init (ponovo pravi korisnika, SSH ključeve hosta...).
    var instanceID: String

    /// Linux korisničko ime: mala slova, cifre, _ i -, počinje slovom ili _, najviše 32 znaka.
    static func isValidUsername(_ s: String) -> Bool {
        guard let first = s.first, s.count <= 32, first.isLowercase || first == "_" else { return false }
        return s.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "_" || $0 == "-" }
            && !["root", "daemon", "bin", "sys", "nobody", "admin"].contains(s)
    }

    /// Ime mašine iz imena VM-a ("Ubuntu Server 2" → "ubuntu-server-2").
    static func hostname(from name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en"))
        var out = ""
        for ch in folded.lowercased() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch) }
            else if !out.isEmpty && out.last != "-" { out.append("-") }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "ubuntu" : String(out.prefix(63))
    }
}

enum CloudInit {
    /// Poruka sa kraja svakog boot-a (cloud-init final_message). Kad se pojavi u konzoli, SSH radi.
    static let readyMarker = "VIRTUALPC cloud-init finished"

    static func metaData(_ c: CloudInitConfig) -> String {
        """
        instance-id: \(yaml(c.instanceID))
        local-hostname: \(yaml(c.hostname))

        """
    }

    static func userData(_ c: CloudInitConfig) -> String {
        var keys = ""
        let cleanKeys = c.sshAuthorizedKeys.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !cleanKeys.isEmpty {
            keys = "    ssh_authorized_keys:\n" + cleanKeys.map { "      - \(yaml($0))\n" }.joined()
        }
        // Na telefonu bez JIT-a je svaki CPU ciklus skup: bez apt ažuriranja pri prvom boot-u,
        // a automatska ažuriranja u pozadini su isključena (korisnik pokreće apt kad hoće).
        return """
        #cloud-config
        hostname: \(yaml(c.hostname))
        manage_etc_hosts: true
        users:
          - name: \(yaml(c.username))
            gecos: "VirtualPC"
            groups: [adm, sudo]
            shell: /bin/bash
            sudo: "ALL=(ALL) NOPASSWD:ALL"
            lock_passwd: false
            plain_text_passwd: \(yaml(c.password))
        \(keys)ssh_pwauth: true
        chpasswd:
          expire: false
        growpart:
          mode: auto
          devices: ["/"]
        package_update: false
        package_upgrade: false
        write_files:
          - path: /etc/ssh/sshd_config.d/60-virtualpc.conf
            permissions: "0644"
            content: |
              PasswordAuthentication yes
              KbdInteractiveAuthentication yes
        runcmd:
          - [systemctl, disable, --now, unattended-upgrades.service, apt-daily.timer, apt-daily-upgrade.timer]
          - [systemctl, enable, --now, ssh]
          - [systemctl, enable, --now, serial-getty@ttyAMA0.service]
        final_message: "\(readyMarker) after $UPTIME seconds"

        """
    }

    static func seedISO(_ c: CloudInitConfig, date: ISO9660Writer.Timestamp = .init(Date())) -> Data {
        ISO9660Writer.build(volumeID: "cidata", files: [
            .init(name: "meta-data", data: Data(metaData(c).utf8)),
            .init(name: "user-data", data: Data(userData(c).utf8)),
        ], date: date)
    }

    /// YAML string pod dvostrukim navodnicima (radi za bilo koju lozinku: razmak, #, :, ", \).
    static func yaml(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if u.value < 0x20 || u.value == 0x7F { out += String(format: "\\x%02X", u.value) }
                else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}
