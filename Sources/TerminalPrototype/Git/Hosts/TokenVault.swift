import Foundation
import Security
import Synchronization

/// Keeps the tokens that someone typed in.
nonisolated protocol TokenVault: Sendable {
    func token(for account: HostAccount) -> String?
    func keep(_ token: String, for account: HostAccount) throws
    func forget(_ account: HostAccount)
}

/// The login keychain of macOS. No other app reads what is in there without asking the user.
nonisolated struct Keychain: TokenVault {
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)" }
    }

    /// SkeinTest keeps its own.
    private let service = Bundle.main.bundleIdentifier ?? "Skein"

    private func query(_ account: HostAccount) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service,
            kSecAttrAccount: "\(account.username)@\(account.host)",
        ]
    }

    func token(for account: HostAccount) -> String? {
        var found: CFTypeRef?
        let question = query(account).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(question as CFDictionary, &found) == errSecSuccess else { return nil }
        return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    func keep(_ token: String, for account: HostAccount) throws {
        let value = [kSecValueData: Data(token.utf8), kSecAttrLabel: "Skein (\(account.host))" as CFString] as [CFString: Any]
        var status = SecItemUpdate(query(account) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(value) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func forget(_ account: HostAccount) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

/// Forgets everything when the app ends. For tests and for where nothing may be kept.
nonisolated final class MemoryVault: TokenVault {
    private let tokens = Mutex<[String: String]>([:])

    private func key(_ account: HostAccount) -> String { "\(account.username)@\(account.host)" }

    func token(for account: HostAccount) -> String? { tokens.withLock { $0[key(account)] } }
    func keep(_ token: String, for account: HostAccount) { tokens.withLock { $0[key(account)] = token } }
    func forget(_ account: HostAccount) { tokens.withLock { $0[key(account)] = nil } }
}
