import Foundation

// CLI test za cloud-init seed: `vpcseed <out-dir>` piše user-data, meta-data i seed.iso
// (fiksan datum, pa je izlaz uvek isti i poredi se sa Python referencom).
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let config = CloudInitConfig(hostname: CloudInitConfig.hostname(from: "Ubuntu Server Čačak #2"),
                             username: "vahid", password: "virt\"ual pc#: \\x",
                             sshAuthorizedKeys: ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKey vahid@mac", ""],
                             instanceID: "virtualpc-test-0001")
let date = ISO9660Writer.Timestamp(year: 2026, month: 1, day: 1)
try Data(CloudInit.metaData(config).utf8).write(to: out.appendingPathComponent("meta-data"))
try Data(CloudInit.userData(config).utf8).write(to: out.appendingPathComponent("user-data"))
try CloudInit.seedISO(config, date: date).write(to: out.appendingPathComponent("seed.iso"))
for (u, ok) in [("vahid", true), ("ubuntu", true), ("Vahid", false), ("root", false), ("1abc", false), ("a-b_c9", true)] {
    precondition(CloudInitConfig.isValidUsername(u) == ok, "isValidUsername(\(u))")
}
print("hostname \(config.hostname)")
