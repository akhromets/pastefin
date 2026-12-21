import CryptoKit
import Foundation
import Security

/// The release signing identity and the history key have independent lifetimes.
struct HistoryCipher {
    enum Failure: Error { case keychain(OSStatus), invalidKey, invalidFile }
    private static let header = Data("Clipstack-GCM-1\n".utf8)
    private let key: SymmetricKey

    init(key: SymmetricKey) { self.key = key }

    #if STORE
    private static let service = (Bundle.main.bundleIdentifier ?? "com.akhromets.Pastefin.Unbundled") + ".history"
    #else
    private static let service = "dev.local.clipstack.history"
    #endif

    static func keychain(create: Bool, service: String = HistoryCipher.service) throws -> Self {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "history-v1"
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound && create {
            let key = SymmetricKey(size: .bits256)
            var entry = query
            entry[kSecAttrLabel as String] = "Clipstack History"
            entry[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
            let added = SecItemAdd(entry as CFDictionary, nil)
            guard added == errSecSuccess || added == errSecDuplicateItem else { throw Failure.keychain(added) }
            // Confirm the persisted key is readable before attempting migration.
            return try keychain(create: false, service: service)
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let bytes = result as? Data, bytes.count == 32 else { throw Failure.invalidKey }
        return Self(key: SymmetricKey(data: bytes))
    }

    static func encrypted(_ data: Data) -> Bool { data.starts(with: header) }

    func seal(_ data: Data, context: String) throws -> Data {
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(context.utf8))
        guard let combined = box.combined else { throw Failure.invalidFile }
        return Self.header + combined
    }

    func open(_ data: Data, context: String) throws -> Data {
        guard Self.encrypted(data) else { throw Failure.invalidFile }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(Self.header.count))
        return try AES.GCM.open(box, using: key, authenticating: Data(context.utf8))
    }

    static func blob(_ id: UUID, _ name: String) -> String { "blob/\(id.uuidString)/\(name)" }
}
