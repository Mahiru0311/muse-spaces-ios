import Foundation
import CryptoKit
import Security

/// AES-GCM encrypted persistence for app-owned configuration files.
/// The encryption key is device-only in Keychain; failures never fall back
/// to writing new plaintext data.
enum SecureFileStore {
    private static let magic = Data("MUSESPACES1".utf8)
    private static let keychainService = "com.ling.musespaces.secure-files"
    private static let keychainAccount = "configuration-key-v1"

    enum StoreError: LocalizedError {
        case keychain(OSStatus)
        case invalidEnvelope
        case encryptionFailed

        var errorDescription: String? {
            switch self {
            case .keychain(let status): return "无法安全读取本地密钥（Keychain：\(status)）"
            case .invalidEnvelope: return "本地加密数据格式无效，原文件未被覆盖。"
            case .encryptionFailed: return "本地数据加密失败，原文件未被覆盖。"
            }
        }
    }

    /// Returns nil when the file does not exist. Legacy JSON is returned as-is
    /// so callers can decode it and migrate it on the next successful save.
    static func read(from url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let raw = try Data(contentsOf: url)
        guard raw.starts(with: magic) else { return raw }
        let payload = raw.dropFirst(magic.count)
        guard let box = try? AES.GCM.SealedBox(combined: Data(payload)) else {
            throw StoreError.invalidEnvelope
        }
        do {
            return try AES.GCM.open(box, using: SymmetricKey(data: encryptionKey()))
        } catch {
            throw StoreError.invalidEnvelope
        }
    }

    static func isEncrypted(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: magic.count)) == magic
    }

    static func write(_ data: Data, to url: URL) throws {
        let key = SymmetricKey(data: try encryptionKey())
        guard let box = try? AES.GCM.seal(data, using: key),
              let combined = box.combined else {
            throw StoreError.encryptionFailed
        }
        var output = magic
        output.append(combined)
        try output.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func encryptionKey() throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let key = result as? Data, key.count == 32 {
            return key
        }
        guard status == errSecItemNotFound else { throw StoreError.keychain(status) }

        var bytes = [UInt8](repeating: 0, count: 32)
        let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard randomStatus == errSecSuccess else { throw StoreError.keychain(randomStatus) }
        let key = Data(bytes)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: key
        ]
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        if addStatus == errSecSuccess { return key }
        // Another caller may have created the key between lookup and insert.
        if addStatus == errSecDuplicateItem {
            var retryResult: CFTypeRef?
            let retryStatus = SecItemCopyMatching(query as CFDictionary, &retryResult)
            if retryStatus == errSecSuccess, let retryKey = retryResult as? Data, retryKey.count == 32 {
                return retryKey
            }
            throw StoreError.keychain(retryStatus)
        }
        throw StoreError.keychain(addStatus)
    }
}
