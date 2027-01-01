import Foundation
import Security

struct SigningIdentity: Codable {
    var p12: Data
    var password: String
    var profile: Data
    var name: String
    var expiry: Date
}

struct TLSIdentity: Codable {
    var p12: Data
    var password: String
    var host: String
}

enum Vault {
    private static let service = "vn.tdat.sign.local-secrets"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func save<T: Encodable>(_ value: T, account: String) throws {
        let data = try JSONEncoder().encode(value)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SignError("Không lưu được Keychain (\(status)).") }
    }

    static func load<T: Decodable>(_ type: T.Type, account: String) throws -> T? {
        var search = query(account)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw SignError("Không đọc được Keychain (\(status)). Mở khóa máy rồi thử lại.")
        }
        return try JSONDecoder().decode(type, from: data)
    }

    static func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SignError("Không xóa được chứng chỉ (\(status)).")
        }
    }

    static func identity(p12: Data, password: String) throws -> SecIdentity {
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData,
                                    [kSecImportExportPassphrase as String: password] as CFDictionary,
                                    &items)
        guard status == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let identity = first[kSecImportItemIdentity as String] else {
            throw SignError("Không mở được P12. Kiểm tra mật khẩu và khóa riêng (\(status)).")
        }
        return identity as! SecIdentity
    }
}

struct Provisioning {
    let name: String
    let expiry: Date
    let appIdentifier: String
    let certificates: [Data]

    // Read only the CMS-embedded plist for metadata. This is not a CMS trust verdict;
    // iOS performs final provisioning and certificate validation at installation.
    init(data: Data) throws {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil
              ) as? [String: Any],
              let name = plist["Name"] as? String,
              let expiry = plist["ExpirationDate"] as? Date,
              let entitlements = plist["Entitlements"] as? [String: Any],
              let identifier = entitlements["application-identifier"] as? String,
              let certificates = plist["DeveloperCertificates"] as? [Data] else {
            throw SignError("Tệp mobileprovision không đọc được hoặc thiếu dữ liệu.")
        }
        guard (plist["ProvisionsAllDevices"] as? Bool == true)
                || !(plist["ProvisionedDevices"] as? [String] ?? []).isEmpty else {
            throw SignError("Profile App Store không cho cài trực tiếp. Dùng profile Development, Ad Hoc hoặc Enterprise phù hợp.")
        }
        self.name = name
        self.expiry = expiry
        self.appIdentifier = identifier
        self.certificates = certificates
    }

    func accepts(bundleID: String) -> Bool {
        guard let separator = appIdentifier.firstIndex(of: ".") else { return false }
        let allowed = String(appIdentifier[appIdentifier.index(after: separator)...])
        if allowed == "*" { return true }
        if allowed.hasSuffix(".*") { return bundleID.hasPrefix(String(allowed.dropLast())) }
        return bundleID == allowed
    }

    func validate(identity: SecIdentity) throws {
        guard expiry > Date() else { throw SignError("Profile đã hết hạn.") }
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert,
              certificates.contains(SecCertificateCopyData(cert) as Data) else {
            throw SignError("P12 không khớp chứng chỉ trong mobileprovision.")
        }
    }
}
