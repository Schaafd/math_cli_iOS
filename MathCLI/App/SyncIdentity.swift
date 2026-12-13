import AuthenticationServices
import Foundation
import Observation
import Security

@MainActor
protocol SyncCredentials {
    func load() throws -> String?
    func store(_ value: String?) throws
    func verify(_ value: String) async throws -> Bool
}

/// No app account is created. Store only Apple's opaque identifier, on this
/// device. No names, emails, authorization codes or tokens go into a notebook.
@MainActor
private struct AppleCredentials: SyncCredentials {
    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.codingzen.MathCLI.Sync",
         kSecAttrAccount as String: "AppleUser"]
    }

    func load() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var object: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &object)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = object as? Data,
              let id = String(data: data, encoding: .utf8), !id.isEmpty else { throw SyncIdentity.Problem.keychain }
        return id
    }

    func store(_ value: String?) throws {
        guard let value else {
            let result = SecItemDelete(item as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { throw SyncIdentity.Problem.keychain }
            return
        }
        let fields: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let result = SecItemAdd(item.merging(fields) { _, value in value } as CFDictionary, nil)
        if result == errSecDuplicateItem {
            guard SecItemUpdate(item as CFDictionary, fields as CFDictionary) == errSecSuccess else {
                throw SyncIdentity.Problem.keychain
            }
        } else if result != errSecSuccess { throw SyncIdentity.Problem.keychain }
    }

    func verify(_ value: String) async throws -> Bool {
        let state = try await ASAuthorizationAppleIDProvider().credentialState(forUserID: value)
        return state == .authorized
    }
}

@MainActor
@Observable
final class SyncIdentity {
    enum Problem: LocalizedError {
        case signInRequired, keychain, unavailable
        var errorDescription: String? {
            switch self {
            case .signInRequired: "Sign in with Apple to sync. Your notebooks are available locally."
            case .keychain: "Unlock this device and try again. Sync cannot access the saved login."
            case .unavailable: "Apple couldn’t confirm your sign-in. Sync is paused. Try again when connected."
            }
        }
    }

    private let credentials: any SyncCredentials
    private let defaults: UserDefaults
    private let pendingRemoval = "MathCLI.SyncPendingSignOut"
    private var generation = 0
    private var activeUser: String?
    private(set) var checking = false
    private(set) var issue: String?
    var signedIn: Bool { activeUser != nil }

    init(credentials: (any SyncCredentials)? = nil, defaults: UserDefaults = .standard) {
        self.credentials = credentials ?? AppleCredentials()
        self.defaults = defaults
    }

    func authorize(_ user: String) async throws {
        guard !user.isEmpty else { throw Problem.signInRequired }
        generation &+= 1
        let ticket = generation
        checking = true
        activeUser = nil
        defer { if generation == ticket { checking = false } }
        guard try await credentials.verify(user), generation == ticket, !Task.isCancelled else {
            throw Problem.signInRequired
        }
        try credentials.store(user)
        defaults.removeObject(forKey: pendingRemoval)
        activeUser = user
        issue = nil
    }

    /// A failed check pauses I/O. Only a confirmed invalid credential or an
    /// explicit sign-out removes the keychain entry. Never grant offline access
    /// to sync based on a previous preference or a valid folder bookmark.
    @discardableResult
    func refresh() async -> Bool {
        guard !checking, !Task.isCancelled else { return false }
        if defaults.bool(forKey: pendingRemoval) {
            // The Keychain may have been locked at sign-out. Never use that
            // credential again, even if the app was relaunched meanwhile.
            signOut()
            return false
        }
        generation &+= 1
        let ticket = generation
        do {
            guard let id = try credentials.load() else { activeUser = nil; issue = nil; return false }
            let allowed = try await credentials.verify(id)
            guard generation == ticket, !Task.isCancelled else { return false }
            guard allowed else { signOut(); return false }
            activeUser = id
            issue = nil
            return true
        } catch {
            guard generation == ticket, !Task.isCancelled else { return false }
            activeUser = nil
            issue = (error as? Problem ?? .unavailable).localizedDescription
            return false
        }
    }

    func signOut() {
        generation &+= 1
        activeUser = nil
        checking = false
        do {
            try credentials.store(nil)
            defaults.removeObject(forKey: pendingRemoval)
            issue = nil
        } catch {
            defaults.set(true, forKey: pendingRemoval)
            issue = Problem.keychain.localizedDescription
        }
    }
}
