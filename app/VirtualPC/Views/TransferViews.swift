import SwiftUI

/// Pregled VM-a pronađenog u fajlu (VirtualPC, VirtualBox OVA/OVF/.vbox ili samo disk) pre uvoza.
/// Podešavanja se mogu promeniti, jer VirtualBox ne zna za iPhone (npr. manje RAM-a, ARM64 gost).
struct ImportVMView: View {
    let plan: ImportPlan
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var transfer: TransferCenter
    @State private var config: VMConfiguration

    init(plan: ImportPlan) {
        self.plan = plan
        _config = State(initialValue: plan.config)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: icon)
                            .font(.title2).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Brand.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.sourceName).font(.headline)
                                .lineLimit(2).truncationMode(.middle)
                            Text("\(plan.formatLabel) · disk \(config.diskSizeGB) GB")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                } footer: {
                    if plan.formatLabel != "VirtualPC" {
                        Text("Disk se konvertuje u qcow2. Prazan prostor se ne kopira, pa novi fajl zauzima samo onoliko koliko je stvarno upisano.")
                    }
                }
                Section("Mašina") {
                    TextField("Ime", text: $config.name)
                    Picker("Arhitektura", selection: $config.architecture) {
                        ForEach(VMArchitecture.allCases) { Text($0.label).tag($0) }
                    }
                    Stepper("CPU jezgra: \(config.cpuCores)", value: $config.cpuCores,
                            in: 1...max(1, ProcessInfo.processInfo.processorCount))
                    Stepper("RAM: \(config.memoryMB) MB", value: $config.memoryMB, in: 64...maxMemoryMB, step: 64)
                    if config.architecture.isX86 {
                        Picker("Hardver", selection: $config.hardware) {
                            ForEach(VMHardwareProfile.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    Picker("Prikaz", selection: $config.display) {
                        ForEach(VMDisplayMode.allCases) { Text($0.label).tag($0) }
                    }
                }
                if !config.portForwards.isEmpty {
                    Section("Prosleđeni portovi (iz VirtualBox NAT-a)") {
                        ForEach(config.portForwards) { Text("Telefon \(String($0.hostPort)) → VM \(String($0.guestPort))") }
                            .onDelete { config.portForwards.remove(atOffsets: $0) }
                    }
                }
                if config.memoryMB > maxMemoryMB {
                    Label("VM traži \(config.memoryMB) MB, a telefon može da da najviše \(maxMemoryMB) MB. Uvoz će smanjiti RAM na \(maxMemoryMB) MB.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if !plan.notes.isEmpty {
                    Section("Napomene") {
                        ForEach(plan.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle("Uvoz VM-a")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Otkaži") { transfer.cancelPlan() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uvezi") {
                        config.memoryMB = min(config.memoryMB, maxMemoryMB)
                        plan.config = config
                        transfer.performImport(plan, store: store)
                    }
                    .disabled(config.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var maxMemoryMB: Int { max(512, Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 2)) }

    private var icon: String {
        switch plan.formatLabel {
        case "VirtualPC": "desktopcomputer"
        case let f where f.contains("OVA"): "shippingbox"
        default: "externaldrive"
        }
    }
}

/// Kartica sa napretkom dugog uvoza/izvoza.
struct TransferProgressCard: View {
    let job: TransferCenter.Job
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(job.title).font(.headline).lineLimit(2).truncationMode(.middle)
            if let p = job.progress {
                ProgressView(value: p).tint(Brand.violet)
                Text("\(Int(p * 100))%").font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
            HStack {
                Text("Ne zatvaraj aplikaciju dok traje.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Otkaži", role: .cancel, action: onCancel).buttonStyle(.bordered)
            }
        }
        .padding(16)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

/// Posle izvoza: fajl je u Files → VirtualPC → Exports, a odavde ide AirDrop-om, u iCloud Drive...
struct ExportDoneView: View {
    let url: URL
    @EnvironmentObject var transfer: TransferCenter
    @Environment(\.dismiss) private var dismiss

    private var size: String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    private var isOVA: Bool { url.pathExtension.lowercased() == "ova" }

    var body: some View {
        NavigationStack {
            // Položeno na Duo-u visina je ~466 pt, pa sadržaj mora moći da se pomera.
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: isOVA ? "shippingbox" : "desktopcomputer")
                            .font(.title2).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Brand.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(url.lastPathComponent).font(.headline)
                                .lineLimit(2).truncationMode(.middle)
                            Text(size).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Text(isOVA
                         ? String(localized: "U VirtualBox-u: File → Import Appliance… i izaberi ovaj fajl.")
                         : String(localized: "Na drugom uređaju otvori fajl u VirtualPC-u (ili Uvezi u listi VM-ova)."))
                    Text("Fajl je sačuvan u Files → Na mom iPhone-u → VirtualPC → Exports.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ShareLink(item: url) {
                        Label("Podeli ili sačuvaj…", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    Button("Obriši izvezeni fajl", role: .destructive) {
                        transfer.deleteExport(url)
                        dismiss()
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding()
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Izvezeno")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gotovo") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Meni "Izvezi" (detalji VM-a i dugi pritisak na VM u listi).
struct ExportMenuItems: View {
    let vm: VMConfiguration
    @EnvironmentObject var store: VMStore
    @EnvironmentObject var engine: VMEngineManager
    @EnvironmentObject var transfer: TransferCenter

    var body: some View {
        let stopped = engine.state(of: vm) == .stopped || { if case .failed = engine.state(of: vm) { true } else { false } }()
        ForEach(VMTransfer.ExportFormat.allCases) { format in
            Button {
                transfer.export(vm, format: format, store: store)
            } label: {
                Label(format.label, systemImage: format == .ova ? "shippingbox" : "square.and.arrow.up")
            }
            .disabled(!stopped || transfer.isBusy)
        }
        if !stopped { Text("Zaustavi VM pre izvoza") }
    }
}

/// Zajednički modifikator: sheet-ovi za uvoz/izvoz, napredak i greške. Kači se na koren aplikacije.
struct TransferPresentation: ViewModifier {
    @EnvironmentObject var transfer: TransferCenter

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let job = transfer.job {
                    TransferProgressCard(job: job) { transfer.cancelJob() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.default, value: transfer.job == nil)
            .sheet(item: $transfer.plan) { ImportVMView(plan: $0) }
            .sheet(item: Binding(get: { transfer.finishedExport.map(IdentifiedURL.init) },
                                 set: { transfer.finishedExport = $0?.url })) { ExportDoneView(url: $0.url) }
            .alert("Greška", isPresented: Binding(get: { transfer.error != nil }, set: { if !$0 { transfer.error = nil } })) {
                Button("U redu", role: .cancel) {}
            } message: {
                Text(transfer.error ?? "")
            }
    }
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: URL { url }
}
