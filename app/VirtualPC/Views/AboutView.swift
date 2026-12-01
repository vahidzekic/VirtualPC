import SwiftUI

/// "O aplikaciji": verzija, licence (QEMU je GPLv2, pa izvorni kod mora biti dostupan),
/// politika privatnosti i podrška. App Store traži da linkovi za privatnost i podršku rade i iz aplikacije.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    static let sourceURL = URL(string: "https://github.com/vahidzekic/VirtualPC")!
    static let privacyURL = URL(string: "https://vahidzekic.github.io/VirtualPC/privacy.html")!
    static let supportURL = URL(string: "https://vahidzekic.github.io/VirtualPC/support.html")!
    static let qemuLicenseURL = URL(string: "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html")!

    private var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image("LaunchLogo")
                            .resizable().scaledToFit()
                            .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("VirtualPC").font(.title3.bold())
                            Text("Verzija \(version)").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Text("Virtuelne mašine na iPhone-u i iPad-u, uz QEMU. Sistem koji pokrećeš (Linux, Windows, DOS) donosiš sam: ISO, disk ili uvoz iz VirtualBox-a.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Privatnost") {
                    Text("VirtualPC ne prikuplja podatke i nema analitiku ni reklame. Virtuelne mašine ostaju na uređaju. Mreža se koristi samo kad je ti pokreneš: preuzimanje Ubuntu cloud slike sa cloud-images.ubuntu.com i saobraćaj samih virtuelnih mašina.")
                        .font(.footnote)
                    Link(destination: Self.privacyURL) { Label("Politika privatnosti", systemImage: "hand.raised") }
                    Link(destination: Self.supportURL) { Label("Podrška", systemImage: "questionmark.circle") }
                }

                Section {
                    Link(destination: Self.sourceURL) { Label("Izvorni kod (GitHub)", systemImage: "chevron.left.forwardslash.chevron.right") }
                    Link(destination: Self.qemuLicenseURL) { Label("GNU GPL v2", systemImage: "doc.text") }
                } header: {
                    Text("Open source")
                } footer: {
                    Text("Ova aplikacija koristi QEMU (© Fabrice Bellard i QEMU saradnici), licenciran pod GNU GPL v2, kao i biblioteke iz UTM projekta (Apache 2.0) i njihove zavisnosti (GLib, pixman, libslirp i druge, pod LGPL/MIT/BSD licencama). Kompletan izvorni kod, uključujući naše izmene QEMU-a, nalazi se na linku iznad.")
                }
            }
            .navigationTitle("O aplikaciji")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Gotovo") { dismiss() } }
            }
        }
    }
}
