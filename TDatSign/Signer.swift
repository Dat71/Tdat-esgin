import Foundation
import ZIPFoundation
import ZSign
import UIKit

struct SignedApp: Identifiable, Codable {
    var id: UUID
    var filename: String
    var name: String
    var bundleID: String
    var version: String
    var date: Date
}

enum SigningEngine {
    static func sign(ipa: URL, identity: SigningIdentity?, bundleID: String, displayName: String,
                     outputDirectory: URL, options: SigningOptions, report: @escaping (String) -> Void) throws -> SignedApp {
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
            guard !overflow, next <= UInt64(Int64.max / 3) else {
                throw SignError("IPA vượt giới hạn lưu trữ của hệ thống.")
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
        guard var info = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: infoURL), options: [], format: nil) as? [String: Any],
              let originalID = info["CFBundleIdentifier"] as? String,
              let executable = info["CFBundleExecutable"] as? String,
              !executable.contains("/"), !executable.contains(".."),
              fm.fileExists(atPath: app.appendingPathComponent(executable).path) else {
            throw SignError("IPA thiếu Info.plist hoặc tệp thực thi hợp lệ.")
        }
        let selectedID = (bundleID.isEmpty ? originalID : bundleID) + (options.clone ? ".copy" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8) : "")
        guard selectedID.range(of: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$", options: .regularExpression) != nil else {
            throw SignError("Bundle ID không hợp lệ.")
        }
        if !options.version.isEmpty { info["CFBundleShortVersionString"] = options.version }
        if options.documentBrowser { info["UIFileSharingEnabled"] = true; info["LSSupportsOpeningDocumentsInPlace"] = true }
        if options.removeURLs { info.removeValue(forKey: "CFBundleURLTypes") }
        if options.removeSupportedDevices { info.removeValue(forKey: "UISupportedDevices") }
        if !options.plistJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let extra = try JSONSerialization.jsonObject(with: Data(options.plistJSON.utf8)) as? [String: Any] else { throw SignError("Info.plist JSON phải là một object.") }
            info.merge(extra) { _, new in new }
        }
        info["CFBundleIdentifier"] = selectedID
        if !displayName.isEmpty { info["CFBundleDisplayName"] = displayName; info["CFBundleName"] = displayName }
        if options.removePlugins {
            let plugins = app.appendingPathComponent("PlugIns")
            if fm.fileExists(atPath: plugins.path) { try fm.removeItem(at: plugins) }
        }
        if let data = options.icon, let image = UIImage(data: data) {
            for size in [120, 180] {
                let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
                let png = renderer.pngData { _ in image.draw(in: CGRect(x: 0, y: 0, width: size, height: size)) }
                try png.write(to: app.appendingPathComponent("TDatIcon\(size).png"))
            }
            info["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["TDatIcon120", "TDatIcon180"], "UIPrerenderedIcon": false]]
            info.removeValue(forKey: "CFBundleIcons~ipad")
        }
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: infoURL)
        if !options.configurationOnly {
            guard let identity else { throw SignError("Chưa có chứng chỉ.") }
            let profile = try Provisioning(data: identity.profile)
            try profile.validate(identity: Vault.identity(p12: identity.p12, password: identity.password))
            guard profile.accepts(bundleID: selectedID) else { throw SignError("Bundle ID không được profile cho phép.") }
            let key = job.appendingPathComponent("signing.p12")
            let provision = job.appendingPathComponent("signing.mobileprovision")
            try identity.p12.write(to: key, options: [.atomic, .completeFileProtection])
            try identity.profile.write(to: provision, options: [.atomic, .completeFileProtection])
            report("Đang ký trên iPhone…")
            let result = zsign(app.path, key.path, key.path, provision.path, identity.password, selectedID, displayName)
            guard result == 0 else { throw SignError("Ký thất bại (\(result)). Kiểm tra IPA, chứng chỉ và profile.") }
        }

        let id = UUID()
        let custom = options.packageName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !custom.contains("/"), !custom.contains("\\"), !custom.contains("\0"), custom != ".", custom != ".." else { throw SignError("Tên file không hợp lệ.") }
        let filename = custom.isEmpty ? "TDat-\(id.uuidString).ipa" : (custom.hasSuffix(".ipa") ? custom : custom + ".ipa")
        let destination = outputDirectory.appendingPathComponent(filename)
        guard !fm.fileExists(atPath: destination.path) else { throw SignError("Tên IPA xuất đã tồn tại. Chọn tên khác.") }
        report("Đang đóng gói IPA…")
        do {
            try fm.zipItem(at: payload, to: destination, shouldKeepParent: true, compressionMethod: options.fastCompression ? .none : .deflate)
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
