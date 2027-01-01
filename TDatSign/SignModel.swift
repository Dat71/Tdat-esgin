import Foundation
import UIKit
import Security

@MainActor
final class SignModel: ObservableObject {
    @Published var options = SigningOptions()
    @Published var identity: SigningIdentity?
    @Published var tls: TLSIdentity?
    @Published var selectedIPA: URL?
    @Published var apps: [SignedApp] = []
    @Published var busy = false
    @Published var status = "Sẵn sàng"
    @Published var error: String?
    @Published var serverURL: URL?
    let output: URL
    private let worker = DispatchQueue(label: "vn.tdat.sign.worker", qos: .userInitiated)
    private let installer = LocalInstaller()
    private var background: UIBackgroundTaskIdentifier = .invalid

    init() {
        output = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Signed", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            identity = try Vault.load(SigningIdentity.self, account: "signing")
            tls = try Vault.load(TLSIdentity.self, account: "tls")
            let index = output.appendingPathComponent("history.json")
            if FileManager.default.fileExists(atPath: index.path) {
                apps = try JSONDecoder().decode([SignedApp].self, from: Data(contentsOf: index))
                    .filter { FileManager.default.fileExists(atPath: output.appendingPathComponent($0.filename).path) }
            }
        } catch { self.error = error.localizedDescription }
    }

    static func importedData(_ url: URL, maximum: Int = 10 * 1024 * 1024) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= maximum else { throw SignError("Tệp chứng chỉ quá lớn (tối đa 10 MB).") }
        return try Data(contentsOf: url)
    }

    func saveCertificate(p12: Data, password: String, provision: Data) throws {
        let secIdentity = try Vault.identity(p12: p12, password: password)
        let profile = try Provisioning(data: provision)
        try profile.validate(identity: secIdentity)
        let record = SigningIdentity(p12: p12, password: password, profile: provision,
                                     name: profile.name, expiry: profile.expiry)
        try Vault.save(record, account: "signing")
        identity = record
        status = "Đã lưu chứng chỉ trên iPhone"
    }
    func deleteCertificate() {
        do { try Vault.delete("signing"); identity = nil } catch { self.error = error.localizedDescription }
    }
    func saveTLS(p12: Data, password: String, host: String) throws {
        _ = try Vault.identity(p12: p12, password: password)
        guard host.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else { throw SignError("Tên miền HTTPS không hợp lệ.") }
        let record = TLSIdentity(p12: p12, password: password, host: host)
        try Vault.save(record, account: "tls")
        tls = record
    }
    func deleteTLS() {
        do { try Vault.delete("tls"); stopServer(); tls = nil } catch { self.error = error.localizedDescription }
    }

    func importIPA(_ source: URL) {
        guard !busy else { return }
        busy = true
        status = "Đang nhập IPA từ Tệp…"
        worker.async {
            let granted = source.startAccessingSecurityScopedResource()
            defer { if granted { source.stopAccessingSecurityScopedResource() } }
            do {
                guard source.pathExtension.lowercased() == "ipa" else { throw SignError("Chọn tệp có đuôi .ipa.") }
                let inbox = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("Input", isDirectory: true)
                try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
                let destination = inbox.appendingPathComponent(UUID().uuidString + ".ipa")
                try FileManager.default.copyItem(at: source, to: destination)
                Task { @MainActor in
                    if let previous = self.selectedIPA { try? FileManager.default.removeItem(at: previous) }
                    self.selectedIPA = destination
                    self.status = "Đã nhập \(source.lastPathComponent)"
                    self.busy = false
                }
            } catch { Task { @MainActor in self.error = error.localizedDescription; self.busy = false; self.status = "Nhập IPA thất bại" } }
        }
    }

    func sign(bundleID: String, name: String) {
        guard !busy, let selectedIPA else { return }
        let identity = self.identity
        let options = self.options
        if identity == nil && !options.configurationOnly { error = "Nhập chứng chỉ trước khi ký."; return }
        stopServer()
        busy = true
        UIApplication.shared.isIdleTimerDisabled = true
        background = UIApplication.shared.beginBackgroundTask(withName: "Sign IPA") { [weak self] in
            Task { @MainActor in
                // iOS cannot guarantee long signing jobs in the background.
                self?.status = "Hãy mở lại TDat Sign để tiếp tục; iOS có thể tạm dừng khi chạy nền."
                self?.endBackground()
            }
        }
        let directory = output
        worker.async {
            do {
                let app = try SigningEngine.sign(ipa: selectedIPA, identity: identity,
                                                 bundleID: bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 displayName: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 outputDirectory: directory, options: options) { message in
                    Task { @MainActor in self.status = message }
                }
                Task { @MainActor in
                    self.apps.insert(app, at: 0)
                    self.persist()
                    self.status = "Ký xong: \(app.name)"
                    self.finishWork()
                    if options.installAfter && !options.configurationOnly { self.install(app) }
                }
            } catch { Task { @MainActor in self.error = error.localizedDescription; self.status = "Ký thất bại"; self.finishWork() } }
        }
    }

    func file(_ app: SignedApp) -> URL { output.appendingPathComponent(app.filename) }
    func delete(_ app: SignedApp) {
        guard !busy else { return }
        stopServer()
        do { try FileManager.default.removeItem(at: file(app)); apps.removeAll { $0.id == app.id }; persist() }
        catch { self.error = error.localizedDescription }
    }
    private func persist() {
        do { try JSONEncoder().encode(apps).write(to: output.appendingPathComponent("history.json"), options: .atomic) }
        catch { self.error = "IPA đã ký vẫn còn trong Tệp, nhưng không lưu được lịch sử: \(error.localizedDescription)" }
    }
    private func finishWork() { busy = false; UIApplication.shared.isIdleTimerDisabled = false; endBackground() }
    private func endBackground() {
        if background != .invalid { UIApplication.shared.endBackgroundTask(background); background = .invalid }
    }
    func stopServer() { installer.stop(); serverURL = nil; endBackground() }

    func install(_ app: SignedApp) {
        guard !busy else { return }
        guard let tls else { error = "Mở tab Cài đặt và nhập chứng chỉ HTTPS trước. Bạn vẫn có thể xuất IPA đã ký."; return }
        stopServer(); busy = true
        status = "Đang mở HTTPS trên iPhone…"
        Task {
            do {
                let base = try await installer.start(app: app, file: file(app), tls: tls)
                // Use the system trust store: no accept-all TLS delegate or trust override.
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 12
                config.connectionProxyDictionary = [:]
                let session = URLSession(configuration: config)
                defer { session.invalidateAndCancel() }
                let (data, response) = try await session.data(from: base.appendingPathComponent("health"))
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      String(data: data, encoding: .utf8) == base.lastPathComponent else {
                    throw SignError("Không xác nhận được HTTPS nội bộ.")
                }
                serverURL = base
                background = UIApplication.shared.beginBackgroundTask(withName: "Local install") { [weak self] in
                    Task { @MainActor in self?.stopServer() }
                }
                var components = URLComponents()
                components.scheme = "itms-services"
                components.host = ""
                components.queryItems = [URLQueryItem(name: "action", value: "download-manifest"),
                                         URLQueryItem(name: "url", value: base.appendingPathComponent("manifest.plist").absoluteString)]
                guard let url = components.url, await UIApplication.shared.open(url) else {
                    throw SignError("iOS không mở được yêu cầu cài đặt.")
                }
                status = "Đã gửi yêu cầu cài cho iOS. Kiểm tra thông báo và màn hình chính."
                busy = false
            } catch {
                stopServer(); busy = false; status = "Chưa gửi được yêu cầu cài"
                self.error = "\(error.localizedDescription)\nChứng chỉ HTTPS phải còn hạn, khớp tên miền và được iOS tin cậy."
            }
        }
    }
}
