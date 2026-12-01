import CryptoKit
import Foundation
import UIKit

/// Ubuntu Server cloud image za ARM64 (zvanični, cloud-images.ubuntu.com). Već instaliran sistem:
/// nema instalera, VM bootuje odmah, a cloud-init pri prvom boot-u napravi korisnika i uključi SSH.
enum UbuntuRelease: String, CaseIterable, Identifiable {
    case noble = "24.04", jammy = "22.04"
    var id: String { rawValue }
    var label: String { self == .noble ? "Ubuntu 24.04 LTS (Noble)" : "Ubuntu 22.04 LTS (Jammy)" }
    var codename: String { self == .noble ? "noble" : "jammy" }
    var fileName: String { "ubuntu-\(rawValue)-server-cloudimg-arm64.img" }
    var folder: URL { URL(string: "https://cloud-images.ubuntu.com/releases/\(codename)/release/")! }
    var imageURL: URL { folder.appendingPathComponent(fileName) }
    var checksumsURL: URL { folder.appendingPathComponent("SHA256SUMS") }
}

/// Šta korisnik bira na ekranu "Ubuntu Server u par klikova".
struct UbuntuQuickSetup {
    var name = "Ubuntu Server"
    var release: UbuntuRelease = .noble
    var username = "ubuntu"
    var password = "virtualpc"
    var sshKey = ""
    var cpuCores = 2
    var memoryMB = 2048
    var diskSizeGB = 16
    var sshHostPort = 2222
    var startAfterCreate = true
}

/// Preuzima cloud image (sa napretkom, proverom SHA256 i keširanjem), pravi cloud-init seed i VM.
/// Drugi Ubuntu VM ne preuzima ništa: slika iz keša se klonira (APFS, bez dodatnog prostora).
@MainActor
final class UbuntuCloudInstaller: ObservableObject {
    enum Phase: Equatable {
        case idle
        case checking
        case downloading(received: Int64, total: Int64)
        case verifying
        case creating
        case done(UUID)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    private var downloader: FileDownloader?
    private var task: Task<Void, Never>?
    private var resumeData: [UbuntuRelease: Data] = [:]

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .verifying, .creating: true
        default: false
        }
    }

    /// Keš slika: Library/Caches/CloudImages. iOS sme da ga obriše kad nema mesta; tada se slika ponovo preuzima.
    static let cacheFolder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = caches.appendingPathComponent("CloudImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func cachedImage(_ release: UbuntuRelease) -> URL? {
        let url = cacheFolder.appendingPathComponent(release.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func start(_ setup: UbuntuQuickSetup, store: VMStore, engine: VMEngineManager) {
        guard !isBusy else { return }
        task = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let image = try await ensureImage(setup.release)
                phase = .creating
                let vm = try createVM(setup, image: image, store: store)
                phase = .done(vm.id)
                store.lastCreatedID = vm.id
                if setup.startAfterCreate { engine.start(vm, store: store) }
            } catch is CancellationError {
                phase = .idle
            } catch let e as URLError where e.code == .cancelled {
                phase = .idle
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        downloader?.cancel()
        task?.cancel()
    }

    func reset() { if !isBusy { phase = .idle } }

    // MARK: Slika

    private func ensureImage(_ release: UbuntuRelease) async throws -> URL {
        if let cached = Self.cachedImage(release) { return cached }
        phase = .checking
        let expected = try await Self.expectedSHA256(release)
        phase = .downloading(received: 0, total: 0)
        let downloader = FileDownloader()
        self.downloader = downloader
        defer { self.downloader = nil }
        let tmp: URL
        do {
            tmp = try await downloader.download(release.imageURL, resumeData: resumeData[release]) { [weak self] received, total in
                Task { @MainActor in
                    guard let self, case .downloading = self.phase else { return }
                    self.phase = .downloading(received: received, total: total)
                }
            }
            resumeData[release] = nil
        } catch {
            // Prekinuto preuzimanje (Wi-Fi, aplikacija u pozadini) nastavlja se od mesta gde je stalo.
            if let data = (error as? URLError)?.downloadTaskResumeData { resumeData[release] = data }
            throw error
        }
        try Task.checkCancellation()
        phase = .verifying
        let actual = try await Task.detached(priority: .userInitiated) { try Self.sha256(of: tmp) }.value
        guard actual == expected else {
            try? FileManager.default.removeItem(at: tmp)
            throw InstallError.checksumMismatch
        }
        let dest = Self.cacheFolder.appendingPathComponent(release.fileName)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// SHA256 iz zvaničnog SHA256SUMS fajla (isti folder kao slika).
    static func expectedSHA256(_ release: UbuntuRelease) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: release.checksumsURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = String(data: data, encoding: .utf8) else {
            throw InstallError.noChecksum
        }
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: ["*"]) == release.fileName {
                return String(parts[0]).lowercased()
            }
        }
        throw InstallError.noChecksum
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: VM

    private func createVM(_ s: UbuntuQuickSetup, image: URL, store: VMStore) throws -> VMConfiguration {
        // Ako je port već zauzet drugim VM-om, uzmi sledeći slobodan (2223, 2224...).
        let used = Set(store.machines.flatMap { $0.portForwards.map(\.hostPort) })
        var port = s.sshHostPort
        while used.contains(port) { port += 1 }

        var vm = VMConfiguration(name: s.name.trimmingCharacters(in: .whitespaces), architecture: .aarch64,
                                 cpuCores: s.cpuCores, memoryMB: s.memoryMB, diskSizeGB: s.diskSizeGB,
                                 display: .serialConsole,
                                 portForwards: [PortForward(hostPort: port, guestPort: 22)],
                                 keepRunningInBackground: true, hardware: .modern, bootFromCD: false,
                                 baseImageFileName: "base.qcow2", seedFileName: "seed.iso")
        vm.sshUser = s.username
        let config = CloudInitConfig(hostname: CloudInitConfig.hostname(from: vm.name), username: s.username,
                                     password: s.password,
                                     sshAuthorizedKeys: s.sshKey.split(whereSeparator: \.isNewline).map(String.init),
                                     instanceID: "virtualpc-\(vm.id.uuidString.lowercased())")
        // copyItem na APFS-u pravi klon: 600 MB slike se ne kopira i ne zauzima dodatni prostor.
        try store.create(vm) { folder in
            try FileManager.default.copyItem(at: image, to: folder.appendingPathComponent("base.qcow2"))
            try CloudInit.seedISO(config).write(to: folder.appendingPathComponent("seed.iso"))
        }
        return vm
    }

    enum InstallError: LocalizedError {
        case noChecksum, checksumMismatch
        var errorDescription: String? {
            switch self {
            case .noChecksum: String(localized: "Ne mogu da pročitam SHA256SUMS sa cloud-images.ubuntu.com.")
            case .checksumMismatch: String(localized: "Preuzeta slika nije ispravna (SHA256 se ne poklapa). Pokušaj ponovo.")
            }
        }
    }
}

/// URLSession preuzimanje velikog fajla sa napretkom i nastavkom (resumeData).
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private var progress: ((Int64, Int64) -> Void)?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var lastReport = Date.distantPast

    func download(_ url: URL, resumeData: Data?, progress: @escaping (Int64, Int64) -> Void) async throws -> URL {
        self.progress = progress
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 6 * 3600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                self.continuation = cont
                let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
                self.task = task
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        task?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        guard now.timeIntervalSince(lastReport) > 0.25 else { return }
        lastReport = now
        progress?(totalBytesWritten, max(totalBytesExpectedToWrite, 0))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Fajl na `location` nestaje čim se ova metoda vrati, pa ga odmah premeštamo.
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".img")
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            finish(.success(dest))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        session?.finishTasksAndInvalidate()
    }
}
