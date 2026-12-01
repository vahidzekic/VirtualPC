import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let virtualPCVM = UTType(exportedAs: "com.vahidzekic.virtualpc.vm", conformingTo: .archive)
    static let ova = UTType(importedAs: "com.vahidzekic.virtualpc.ova", conformingTo: .archive)
    static let ovf = UTType(importedAs: "com.vahidzekic.virtualpc.ovf", conformingTo: .xml)
    static let vbox = UTType(importedAs: "com.vahidzekic.virtualpc.vbox", conformingTo: .xml)
    static let vdi = UTType(importedAs: "com.vahidzekic.virtualpc.vdi", conformingTo: .diskImage)
    static let vmdk = UTType(importedAs: "com.vahidzekic.virtualpc.vmdk", conformingTo: .diskImage)
    static let qcow2 = UTType(importedAs: "com.vahidzekic.virtualpc.qcow2", conformingTo: .diskImage)

    /// Šta se može izabrati za uvoz. `.folder` = ceo VirtualBox folder VM-a, `.data` = .img/.raw i ostalo.
    static let vmImportTypes: [UTType] = [.virtualPCVM, .ova, .ovf, .vbox, .vdi, .vmdk, .qcow2, .folder, .diskImage, .data]
}

/// Uvoz i izvoz u pozadini, sa napretkom i otkazivanjem. Deli ga cela aplikacija (i "Otvori u VirtualPC").
@MainActor
final class TransferCenter: ObservableObject {
    struct Job {
        var title: String
        var progress: Double?
        let cancel: TransferCancellation
    }

    @Published var job: Job?
    @Published var plan: ImportPlan?
    @Published var error: String?
    @Published var finishedExport: URL?
    @Published var lastImported: VMConfiguration?
    private var scoped: [URL] = []
    private var inboxFiles: [URL] = []

    /// Izvezeni fajlovi: Files → Na mom iPhone-u → VirtualPC → Exports.
    static let exportsFolder: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    var isBusy: Bool { job != nil }

    // MARK: Uvoz

    func analyze(_ urls: [URL]) {
        guard !isBusy, !urls.isEmpty else { return }
        releaseAccess()
        scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        inboxFiles = urls.filter { $0.path.contains("/Documents/Inbox/") }
        job = Job(title: String(localized: "Čitam \(urls[0].lastPathComponent)…"), progress: nil, cancel: TransferCancellation())
        Task.detached(priority: .userInitiated) {
            let result = Result { try VMTransfer.analyze(urls) }
            await MainActor.run {
                self.job = nil
                switch result {
                case .success(let plan): self.plan = plan
                case .failure(let e):
                    self.error = e.localizedDescription
                    self.releaseAccess()
                }
            }
        }
    }

    func cancelPlan() {
        plan = nil
        releaseAccess()
    }

    func performImport(_ plan: ImportPlan, store: VMStore) {
        self.plan = nil
        let cancel = TransferCancellation()
        let name = plan.config.name
        let title = plan.formatLabel == "VirtualPC" ? String(localized: "Uvozim „\(name)“…") : String(localized: "Konvertujem disk za „\(name)“…")
        job = Job(title: title, progress: 0, cancel: cancel)
        let root = store.root
        let report = progressReporter()
        Task.detached(priority: .userInitiated) {
            let result = Result { try VMTransfer.runImport(plan, vmsRoot: root, cancel: cancel, progress: report) }
            await MainActor.run {
                self.job = nil
                switch result {
                case .success(let config):
                    do {
                        try store.save(config)
                        self.lastImported = config
                        for f in self.inboxFiles { try? FileManager.default.removeItem(at: f) }
                    } catch { self.error = error.localizedDescription }
                case .failure(let e):
                    if case TransferError.cancelled = e {} else { self.error = e.localizedDescription }
                }
                self.releaseAccess()
            }
        }
    }

    // MARK: Izvoz

    func export(_ vm: VMConfiguration, format: VMTransfer.ExportFormat, store: VMStore) {
        guard !isBusy else { return }
        do { try store.ensureDisk(for: vm) } catch {
            self.error = error.localizedDescription
            return
        }
        let folder = store.folder(for: vm)
        let name = VMTransfer.safeFileName(vm.name)
        var dest = Self.exportsFolder.appendingPathComponent("\(name).\(format.fileExtension)")
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = Self.exportsFolder.appendingPathComponent("\(name) \(n).\(format.fileExtension)")
            n += 1
        }
        let cancel = TransferCancellation()
        job = Job(title: String(localized: "Izvozim „\(vm.name)“ (\(format == .ova ? "VirtualBox OVA" : "VirtualPC"))…"), progress: 0, cancel: cancel)
        let report = progressReporter()
        let target = dest
        Task.detached(priority: .userInitiated) {
            let result = Result { try VMTransfer.export(vm, folder: folder, format: format, to: target, cancel: cancel, progress: report) }
            await MainActor.run {
                self.job = nil
                switch result {
                case .success: self.finishedExport = target
                case .failure(let e):
                    if case TransferError.cancelled = e {} else { self.error = e.localizedDescription }
                }
            }
        }
    }

    func cancelJob() { job?.cancel.cancel() }

    func deleteExport(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        finishedExport = nil
    }

    // MARK: Pomoćno

    private func releaseAccess() {
        scoped.forEach { $0.stopAccessingSecurityScopedResource() }
        scoped = []
    }

    /// Napredak stiže sa pozadinske niti; UI se osvežava najviše 10 puta u sekundi.
    private func progressReporter() -> TransferProgress {
        let lock = NSLock()
        var last = Date.distantPast
        return { [weak self] value in
            lock.lock()
            let now = Date()
            let send = value >= 1 || now.timeIntervalSince(last) > 0.1
            if send { last = now }
            lock.unlock()
            guard send else { return }
            DispatchQueue.main.async { self?.job?.progress = value }
        }
    }
}
