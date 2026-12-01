import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Mali XML DOM (imena bez namespace prefiksa: "ovf:id" → "id", "vbox:Machine" → "Machine").
final class XMLNode {
    let name: String
    var attributes: [String: String] = [:]
    var children: [XMLNode] = []
    var text = ""
    init(name: String) { self.name = name }

    func child(_ n: String) -> XMLNode? { children.first { $0.name == n } }
    func all(_ n: String) -> [XMLNode] { children.filter { $0.name == n } }
    /// Svi potomci sa imenom `n`, redom kako se pojavljuju u dokumentu.
    func descendants(_ n: String) -> [XMLNode] {
        var out: [XMLNode] = []
        for c in children {
            if c.name == n { out.append(c) }
            out += c.descendants(n)
        }
        return out
    }
    subscript(attr: String) -> String? { attributes[attr] }
    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func parse(_ data: Data) throws -> XMLNode {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else {
            throw TransferError.corrupt(String(localized: "XML (\(parser.parserError?.localizedDescription ?? String(localized: "nepoznata greška")))"))
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []
        static func local(_ s: String) -> String { s.split(separator: ":").last.map(String.init) ?? s }
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let n = XMLNode(name: Self.local(elementName))
            for (k, v) in attributeDict { n.attributes[Self.local(k)] = v }
            if let top = stack.last { top.children.append(n) } else { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
    }
}

/// Opis mašine pročitan iz OVF-a ili .vbox fajla, pre nego što postane VMConfiguration.
struct ForeignMachine {
    var name: String
    var osType: String?            // VirtualBox OSType, npr. "WindowsXP", "Ubuntu_64"
    var cimOSID: Int?              // OVF OperatingSystemSection ovf:id
    var cpus: Int = 1
    var memoryMB: Int = 1024
    var diskFile: String?          // ime/putanja fajla prvog hard diska
    var diskUUID: String?          // .vbox: UUID diska u trenutnom stanju (može biti snapshot disk)
    var media: [String: String] = [:]   // .vbox: UUID → putanja svih diskova (i snapshot-ova)
    var snapshotCount = 0
    var diskCapacity: UInt64?      // bajtova
    var portForwards: [PortForward] = []
    var extraDisks = 0
    var notes: [String] = []
}

enum VirtualBoxFormat {
    // MARK: OVF

    static func parseOVF(_ data: Data) throws -> ForeignMachine {
        let root = try XMLNode.parse(data)
        guard root.name == "Envelope" else { throw TransferError.corrupt(String(localized: "OVF (nema Envelope)")) }
        var files: [String: String] = [:]
        for f in root.child("References")?.all("File") ?? [] {
            if let id = f["id"], let href = f["href"] { files[id] = href }
        }
        struct OVFDisk { let file: String?; let capacity: UInt64? }
        var disks: [String: OVFDisk] = [:]
        for d in root.descendants("DiskSection").flatMap({ $0.all("Disk") }) {
            guard let id = d["diskId"] else { continue }
            var cap = d["capacity"].flatMap(UInt64.init)
            if let c = cap, let unit = d["capacityAllocationUnits"] { cap = c * allocationMultiplier(unit) }
            disks[id] = OVFDisk(file: d["fileRef"].flatMap { files[$0] }, capacity: cap)
        }
        guard let system = root.descendants("VirtualSystem").first else {
            throw TransferError.unsupported(String(localized: "OVF bez VirtualSystem (više mašina u jednom paketu nije podržano)"))
        }
        var m = ForeignMachine(name: system.child("Name")?.trimmed ?? system["id"] ?? String(localized: "Uvezena VM"))
        if let os = system.child("OperatingSystemSection") {
            m.cimOSID = os["id"].flatMap(Int.init)
            m.osType = os.child("OSType")?.trimmed
        }
        var hardDisks: [String] = []
        for item in system.child("VirtualHardwareSection")?.all("Item") ?? [] {
            let type = item.child("ResourceType")?.trimmed
            let qty = (item.child("VirtualQuantity")?.trimmed).flatMap(UInt64.init)
            switch type {
            case "3": if let q = qty { m.cpus = Int(q) }
            case "4":
                if let q = qty {
                    let unit = item.child("AllocationUnits")?.trimmed ?? "byte * 2^20"
                    m.memoryMB = Int(q * allocationMultiplier(unit) / 1_048_576)
                }
            case "17":
                if let host = item.child("HostResource")?.trimmed {
                    hardDisks.append(host.split(separator: "/").last.map(String.init) ?? host)
                }
            default: break
            }
        }
        // VirtualBox OVA sadrži i svoj <vbox:Machine> sa tačnijim podacima (npr. NAT portovi).
        if let machine = system.descendants("Machine").first {
            apply(machine: machine, to: &m)
        }
        let firstDisk = hardDisks.first.flatMap { disks[$0] } ?? disks.values.first
        m.diskFile = firstDisk?.file
        m.diskCapacity = firstDisk?.capacity
        m.extraDisks = max(0, max(hardDisks.count, disks.count) - 1)
        return m
    }

    private static func allocationMultiplier(_ unit: String) -> UInt64 {
        // "byte", "byte * 2^20", "MegaBytes", "GigaBytes"...
        let u = unit.lowercased().replacingOccurrences(of: " ", with: "")
        if let r = u.range(of: "2^"), let e = UInt64(u[r.upperBound...].prefix { $0.isNumber }) { return 1 << e }
        if u.hasPrefix("kilo") || u == "kb" { return 1 << 10 }
        if u.hasPrefix("mega") || u == "mb" { return 1 << 20 }
        if u.hasPrefix("giga") || u == "gb" { return 1 << 30 }
        return 1
    }

    // MARK: .vbox

    /// .vbox (VirtualBox podešavanja VM-a). Vraća i putanju prvog diska kako je zapisana (često relativna).
    /// Kod VM-a sa snapshot-ovima disk trenutnog stanja je diferencijalni disk u Snapshots/; njegov
    /// lanac do osnovnog diska se spaja pri uvozu (vidi `media` i DiskOpener).
    static func parseVBox(_ data: Data) throws -> ForeignMachine {
        let root = try XMLNode.parse(data)
        guard let machine = root.name == "Machine" ? root : root.child("Machine") else {
            throw TransferError.corrupt(String(localized: ".vbox (nema Machine)"))
        }
        var m = ForeignMachine(name: machine["name"] ?? String(localized: "Uvezena VM"))
        apply(machine: machine, to: &m)

        // Svi diskovi iz MediaRegistry (snapshot diskovi su ugnježdeni u roditelja).
        let registry = machine.child("MediaRegistry")?.child("HardDisks")
        for hd in registry?.descendants("HardDisk") ?? [] {
            if let id = DiskOpener.normalizeUUID(hd["uuid"]), let loc = hd["location"] { m.media[id] = loc }
        }
        let firstBase = registry?.all("HardDisk").first?["location"]

        // Disk trenutnog stanja: samo <Hardware> same mašine, ne i <Snapshot> elementi
        // (oni dolaze pre njega u fajlu i imaju svoje, starije diskove).
        // VirtualBox 7 drži StorageControllers u Hardware, stariji direktno u Machine.
        let controllers = machine.child("Hardware")?.child("StorageControllers") ?? machine.child("StorageControllers")
        let attached = (controllers?.descendants("AttachedDevice") ?? []).filter { $0["type"] == "HardDisk" }
        if let uuid = DiskOpener.normalizeUUID(attached.first?.child("Image")?["uuid"]) {
            m.diskUUID = uuid
            m.diskFile = m.media[uuid]
        } else {
            m.diskFile = firstBase
        }
        m.extraDisks = max(0, attached.count - 1)

        m.snapshotCount = machine.descendants("Snapshot").count
        if m.snapshotCount > 0 {
            let current = machine["currentSnapshot"].flatMap { cur in
                machine.descendants("Snapshot").first { $0["uuid"] == cur }?["name"]
            }
            m.notes.append(current.map { String(localized: "VM ima \(m.snapshotCount) snapshot(a); uvozi se trenutno stanje (posle snapshot-a „\($0)”).") }
                           ?? String(localized: "VM ima \(m.snapshotCount) snapshot(a); uvozi se trenutno stanje."))
        }
        return m
    }

    /// Zajednička polja iz <Machine> (i u .vbox i unutar VirtualBox OVF-a).
    private static func apply(machine: XMLNode, to m: inout ForeignMachine) {
        if let n = machine["name"], !n.isEmpty { m.name = n }
        if let os = machine["OSType"], !os.isEmpty { m.osType = os }
        guard let hw = machine.child("Hardware") else { return }
        if let c = hw.child("CPU")?["count"].flatMap(Int.init) { m.cpus = c }
        if let r = hw.child("Memory")?["RAMSize"].flatMap(Int.init) { m.memoryMB = r }
        var forwards: [PortForward] = []
        for adapter in hw.child("Network")?.all("Adapter") ?? [] where adapter["enabled"] != "false" {
            for rule in adapter.child("NAT")?.all("Forwarding") ?? [] {
                // proto 1 = TCP (0 = UDP, koji QEMU hostfwd ovde ne koristimo)
                guard (rule["proto"] ?? "1") == "1",
                      let host = rule["hostport"].flatMap(Int.init),
                      let guest = rule["guestport"].flatMap(Int.init) else { continue }
                forwards.append(PortForward(hostPort: host, guestPort: guest))
            }
        }
        if !forwards.isEmpty { m.portForwards = forwards }
    }

    // MARK: VirtualBox → VirtualPC

    static func configuration(for m: ForeignMachine) -> VMConfiguration {
        let os = (m.osType ?? "").lowercased()
        var arch: VMArchitecture = .x86_64
        var hw: VMHardwareProfile = .modern
        let is64 = os.hasSuffix("_64")
        if os.contains("arm64") || os.contains("aarch64") || os.hasSuffix("_arm") {
            arch = .aarch64
        } else if ["windows31", "windows95", "windows98", "windowsme", "dos", "os2"].contains(where: { os.hasPrefix($0) })
                    || [16, 17, 18, 14].contains(m.cimOSID ?? -1) {
            arch = .i386; hw = .legacyPC                  // CIM: 16 Win95, 17 Win98, 14 DOS
        } else if ["windowsxp", "windows2000", "windowsnt", "windows2003"].contains(where: { os.hasPrefix($0) })
                    || [58, 67, 69, 70, 71].contains(m.cimOSID ?? -1) {
            arch = is64 ? .x86_64 : .i386; hw = .windowsXP
        } else if !os.isEmpty && !is64 && !os.hasPrefix("windows") && !os.hasPrefix("other") {
            arch = .i386                                   // 32-bitni Linux i ostali
        }
        let gb = UInt64(1) << 30
        var vm = VMConfiguration(
            name: m.name, architecture: arch,
            cpuCores: min(max(1, m.cpus), max(1, ProcessInfo.processInfo.processorCount)),
            memoryMB: max(64, m.memoryMB),
            diskSizeGB: Int(max(1, ceilDiv(m.diskCapacity ?? 8 * gb, gb))),
            display: .graphical, portForwards: m.portForwards,
            hardware: hw, bootFromCD: false)
        if hw == .legacyPC { vm.cpuCores = 1 }
        return vm
    }

    // MARK: VirtualPC → OVF

    /// VirtualBox OSType i CIM id za izvoz.
    static func osType(for vm: VMConfiguration) -> (vbox: String, cim: Int, description: String) {
        let lower = vm.name.lowercased()
        switch (vm.architecture, vm.hardware) {
        case (.aarch64, _):
            return lower.contains("ubuntu") ? ("Ubuntu_arm64", 94, "Ubuntu (ARM64)") : ("Linux_arm64", 101, "Linux (ARM64)")
        case (_, .legacyPC):
            if lower.contains("95") { return ("Windows95", 16, "Microsoft Windows 95") }
            if lower.contains("dos") { return ("DOS", 14, "DOS") }
            return ("Windows98", 17, "Microsoft Windows 98")
        case (.x86_64, .windowsXP): return ("WindowsXP_64", 71, "Microsoft Windows XP 64-Bit")
        case (_, .windowsXP):
            return lower.contains("2000") ? ("Windows2000", 58, "Microsoft Windows 2000") : ("WindowsXP", 67, "Microsoft Windows XP")
        case (.x86_64, .modern):
            return lower.contains("ubuntu") ? ("Ubuntu_64", 94, "Ubuntu 64-Bit") : ("Linux26_64", 101, "Linux 2.6 / 3.x / 4.x (64-bit)")
        case (_, .modern):
            return lower.contains("ubuntu") ? ("Ubuntu", 93, "Ubuntu") : ("Linux26", 36, "Linux 2.6 / 3.x / 4.x (32-bit)")
        }
    }

    /// OVF 1.0 deskriptor kakav VirtualBox pravi i uvozi ("Import Appliance").
    static func makeOVF(for vm: VMConfiguration, diskFile: String, diskCapacity: UInt64) -> String {
        let os = osType(for: vm)
        let legacy = vm.architecture.isX86 && vm.hardware != .modern
        let x = xmlEscape
        let nic = legacy ? "PCNet32" : "E1000"   // XP i 98 imaju ugrađen AMD PCnet drajver
        let controller = legacy
            ? """
                  <Item>
                    <rasd:Caption>ideController0</rasd:Caption>
                    <rasd:Description>IDE Controller</rasd:Description>
                    <rasd:ElementName>ideController0</rasd:ElementName>
                    <rasd:InstanceID>3</rasd:InstanceID>
                    <rasd:ResourceSubType>PIIX4</rasd:ResourceSubType>
                    <rasd:ResourceType>5</rasd:ResourceType>
                  </Item>
            """
            : """
                  <Item>
                    <rasd:Address>0</rasd:Address>
                    <rasd:Caption>sataController0</rasd:Caption>
                    <rasd:Description>SATA Controller</rasd:Description>
                    <rasd:ElementName>sataController0</rasd:ElementName>
                    <rasd:InstanceID>3</rasd:InstanceID>
                    <rasd:ResourceSubType>AHCI</rasd:ResourceSubType>
                    <rasd:ResourceType>20</rasd:ResourceType>
                  </Item>
            """
        return """
        <?xml version="1.0"?>
        <Envelope ovf:version="1.0" xml:lang="en-US" xmlns="http://schemas.dmtf.org/ovf/envelope/1" xmlns:ovf="http://schemas.dmtf.org/ovf/envelope/1" xmlns:rasd="http://schemas.dmtf.org/wbem/wscim/1/cim-schema/2/CIM_ResourceAllocationSettingData" xmlns:vssd="http://schemas.dmtf.org/wbem/wscim/1/cim-schema/2/CIM_VirtualSystemSettingData" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:vbox="http://www.virtualbox.org/ovf/machine">
          <References>
            <File ovf:id="file1" ovf:href="\(x(diskFile))"/>
          </References>
          <DiskSection>
            <Info>List of the virtual disks used in the package</Info>
            <Disk ovf:capacity="\(diskCapacity)" ovf:diskId="vmdisk1" ovf:fileRef="file1" ovf:format="http://www.vmware.com/interfaces/specifications/vmdk.html#streamOptimized"/>
          </DiskSection>
          <NetworkSection>
            <Info>Logical networks used in the package</Info>
            <Network ovf:name="NAT">
              <Description>Logical network used by this appliance.</Description>
            </Network>
          </NetworkSection>
          <VirtualSystem ovf:id="\(x(vm.name))">
            <Info>A virtual machine</Info>
            <ProductSection>
              <Info>Meta-information about the installed software</Info>
              <Product>\(x(vm.name))</Product>
              <Vendor>VirtualPC</Vendor>
            </ProductSection>
            <OperatingSystemSection ovf:id="\(os.cim)">
              <Info>The kind of installed guest operating system</Info>
              <Description>\(x(os.description))</Description>
              <vbox:OSType ovf:required="false">\(os.vbox)</vbox:OSType>
            </OperatingSystemSection>
            <VirtualHardwareSection>
              <Info>Virtual hardware requirements for a virtual machine</Info>
              <System>
                <vssd:ElementName>Virtual Hardware Family</vssd:ElementName>
                <vssd:InstanceID>0</vssd:InstanceID>
                <vssd:VirtualSystemIdentifier>\(x(vm.name))</vssd:VirtualSystemIdentifier>
                <vssd:VirtualSystemType>virtualbox-2.2</vssd:VirtualSystemType>
              </System>
              <Item>
                <rasd:Caption>\(vm.cpuCores) virtual CPU</rasd:Caption>
                <rasd:Description>Number of virtual CPUs</rasd:Description>
                <rasd:ElementName>\(vm.cpuCores) virtual CPU</rasd:ElementName>
                <rasd:InstanceID>1</rasd:InstanceID>
                <rasd:ResourceType>3</rasd:ResourceType>
                <rasd:VirtualQuantity>\(vm.cpuCores)</rasd:VirtualQuantity>
              </Item>
              <Item>
                <rasd:AllocationUnits>MegaBytes</rasd:AllocationUnits>
                <rasd:Caption>\(vm.memoryMB) MB of memory</rasd:Caption>
                <rasd:Description>Memory Size</rasd:Description>
                <rasd:ElementName>\(vm.memoryMB) MB of memory</rasd:ElementName>
                <rasd:InstanceID>2</rasd:InstanceID>
                <rasd:ResourceType>4</rasd:ResourceType>
                <rasd:VirtualQuantity>\(vm.memoryMB)</rasd:VirtualQuantity>
              </Item>
        \(controller)
              <Item>
                <rasd:AddressOnParent>0</rasd:AddressOnParent>
                <rasd:Caption>disk1</rasd:Caption>
                <rasd:Description>Disk Image</rasd:Description>
                <rasd:ElementName>disk1</rasd:ElementName>
                <rasd:HostResource>/disk/vmdisk1</rasd:HostResource>
                <rasd:InstanceID>4</rasd:InstanceID>
                <rasd:Parent>3</rasd:Parent>
                <rasd:ResourceType>17</rasd:ResourceType>
              </Item>
              <Item>
                <rasd:AutomaticAllocation>true</rasd:AutomaticAllocation>
                <rasd:Caption>Ethernet adapter on 'NAT'</rasd:Caption>
                <rasd:Connection>NAT</rasd:Connection>
                <rasd:ElementName>Ethernet adapter on 'NAT'</rasd:ElementName>
                <rasd:InstanceID>5</rasd:InstanceID>
                <rasd:ResourceSubType>\(nic)</rasd:ResourceSubType>
                <rasd:ResourceType>10</rasd:ResourceType>
              </Item>
            </VirtualHardwareSection>
          </VirtualSystem>
        </Envelope>

        """
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
