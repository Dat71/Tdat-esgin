import Foundation
import ZIPFoundation
import ZSign

struct SignedApp: Identifiable, Codable {
    var id: UUID
    var filename: String
    var name: String
    var bundleID: String
    var version: String
    var date: Date
}

enum SigningEngine {
    static func sign(ipa: URL, identity: SigningIdentity, bundleID: String, displayName: String,
                     outputDirectory: URL, report: @escaping (String) -> Void) throws -> SignedApp {
        let fm = FileManager.default
        let job = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: job, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete])
        defer { try? fm.removeItem(at: job) }
        let expanded = job.appendingPathComponent("Expanded", isDirectory: true)
        try fm.createDirectory(at: expanded, withIntermediateDirectories: true)

        report("Đang kiểm tra IPA…")
        let archive = try Archive(url: ipa, accessMode: .read)
        var total: UInt64 = 0
        var paths = Set<String>()
        for entry in archive {
            let path = entry.path
            guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"),
                  !path.split(separator: "/").contains(".."), entry.type != .symlink,
                  paths.insert(path).inserted else {
                throw SignError("IPA chứa đường dẫn không hỗ trợ, đường dẫn trùng hoặc liên kết tượng trưng.")
            }
            let (next, overflow) = total.addingReportingOverflow(UInt64(entry.uncompressedSize))
            guard !overflow, next <= 8 * 1024 * 1024 * 1024, paths.count <= 200_000 else {
                throw SignError("IPA giải nén vượt giới hạn 8 GB hoặc quá nhiều tệp.")
            }
            total = next
        }
        let available = try outputDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage ?? 0
        guard available > Int64(total * 2 + 256 * 1024 * 1024) else {
            throw SignError("Không đủ dung lượng trống để giải nén và đóng gói IPA.")
        }
        report("Đang giải nén…")
        try fm.unzipItem(at: ipa, to: expanded)
        let payload = expanded.appendingPathComponent("Payload", isDirectory: true)
        let apps = try fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first else { throw SignError("IPA phải chứa đúng một Payload/*.app.") }
        let infoURL = app.appendingPathComponent("Info.plist")
        guard let info = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: infoURL), options: [], format: nil) as? [String: Any],
              let originalID = info["CFBundleIdentifier"] as? String,
              let executable = info["CFBundleExecutable"] as? String,
              !executable.contains("/"), !executable.contains(".."),
              fm.fileExists(atPath: app.appendingPathComponent(executable).path) else {
            throw SignError("IPA thiếu Info.plist hoặc tệp thực thi hợp lệ.")
        }
        let selectedID = bundleID.isEmpty ? originalID : bundleID
        guard selectedID.range(of: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$", options: .regularExpression) != nil else {
            throw SignError("Bundle ID không hợp lệ.")
        }
        let profile = try Provisioning(data: identity.profile)
        try profile.validate(identity: Vault.identity(p12: identity.p12, password: identity.password))
        guard profile.accepts(bundleID: selectedID) else { throw SignError("Bundle ID không được profile cho phép.") }

        let key = job.appendingPathComponent("signing.p12")
        let provision = job.appendingPathComponent("signing.mobileprovision")
        try identity.p12.write(to: key, options: [.atomic, .completeFileProtection])
        try identity.profile.write(to: provision, options: [.atomic, .completeFileProtection])
        report("Đang ký trên iPhone…")
        // Serialized by SignModel's worker queue; the C++ library uses global state.
        let result = zsign(app.path, key.path, key.path, provision.path, identity.password, bundleID, displayName)
        guard result == 0 else { throw SignError("Ký thất bại (\(result)). Kiểm tra IPA, chứng chỉ và profile.") }

        let id = UUID()
        let filename = "TDat-\(id.uuidString).ipa"
        let destination = outputDirectory.appendingPathComponent(filename)
        report("Đang đóng gói IPA…")
        do {
            try fm.zipItem(at: payload, to: destination, shouldKeepParent: true, compressionMethod: .deflate)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
        return SignedApp(id: id, filename: filename,
                         name: displayName.isEmpty ? (info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? "Ứng dụng") : displayName,
                         bundleID: selectedID, version: info["CFBundleShortVersionString"] as? String ?? "1.0",
                         date: Date())
    }
}
