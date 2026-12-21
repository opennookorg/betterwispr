import Foundation
import Security

/// The tiny secret interface the install identifier needs, so tests can use
/// memory instead of the login keychain.
public protocol TelemetrySecretStorage: Sendable {
    func read() throws -> String?
    func write(_ value: String) throws
    func delete() throws
}

public enum TelemetryKeychainError: Error, Equatable, Sendable {
    case status(OSStatus)
}

/// A nonsynchronizing, device-only keychain item, like the app's API keys.
public struct KeychainTelemetrySecrets: TelemetrySecretStorage {
    private let service: String
    private let account: String

    public init(service: String = "com.betterwispr.telemetry", account: String = "install-id") {
        self.service = service
        self.account = account
    }

    public func read() throws -> String? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { throw TelemetryKeychainError.status(status) }
        return value
    }

    public func write(_ value: String) throws {
        let attributes = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = base.merging(attributes) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TelemetryKeychainError.status(status) }
    }

    public func delete() throws {
        let status = SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TelemetryKeychainError.status(status) }
    }

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }
}

/// A random UUID made on this Mac and kept in the keychain. It is not derived
/// from an account, an email, a hostname or a hardware serial, and opting out
/// removes it so a later opt-in starts from a new one.
public struct InstallIdentifier: Sendable {
    private let storage: any TelemetrySecretStorage
    private let makeUUID: @Sendable () -> UUID

    public init(storage: any TelemetrySecretStorage = KeychainTelemetrySecrets(),
                makeUUID: @escaping @Sendable () -> UUID = { UUID() }) {
        self.storage = storage
        self.makeUUID = makeUUID
    }

    /// The stored identifier, or a new one written now. A stored value that is
    /// not a UUID is replaced rather than sent.
    public func resume() throws -> String {
        if let value = try storage.read(), UUID(uuidString: value) != nil { return value }
        let value = makeUUID().uuidString.lowercased()
        try storage.write(value)
        return value
    }

    public func current() throws -> String? {
        guard let value = try storage.read(), UUID(uuidString: value) != nil else { return nil }
        return value
    }

    public func remove() throws {
        try storage.delete()
    }
}
