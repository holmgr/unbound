import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The data protection Keychain uses provisioning entitlements, including on macOS.
/// Never fall back to the file-based Keychain for an unsigned or ad hoc build.
package struct KeychainIdentity: Sendable {
    private let bundle: String
    private let group: String

    package init?(bundle: String?, application: String?) {
        guard let bundle, !bundle.isEmpty, let application,
            let prefix = application.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
                .first,
            !prefix.isEmpty, prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
            application == "\(prefix).\(bundle)"
        else { return nil }
        self.bundle = bundle
        group = application
    }

    static var current: Self? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        let app = SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil)
        return Self(bundle: Bundle.main.bundleIdentifier, application: app as? String)
    }

    private func attributes(_ context: LAContext) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: bundle + ".PrivateLibrary",
            kSecAttrAccount as String: "library-key-v1",
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: context,
        ]
    }

    func deletion(_ context: LAContext) -> [String: Any] {
        context.interactionNotAllowed = true
        return attributes(context)
    }

    static func requireDeletion(_ status: OSStatus) throws {
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StorageFailure.unavailable
        }
    }

    func query(_ context: LAContext) -> [String: Any] {
        var query = attributes(context)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        return query
    }

    func enrollment(_ context: LAContext, bytes: Data) throws -> [String: Any] {
        guard bytes.count == 32,
            let control = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
        else { throw ReadingError.authenticationFailed }
        var add = attributes(context)
        add[kSecAttrAccessControl as String] = control
        add[kSecValueData as String] = bytes
        return add
    }
}

actor MacOwnerChallenge: OwnerChallenge {
    // SecItem requests can block. Neither the main actor nor the document worker runs them.
    private static let queue = DispatchSerialQueue(
        label: "com.holmgr.Unbound.authentication", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { Self.queue.asUnownedSerialExecutor() }

    private let usesAppProfile: Bool

    init(store: LibraryStore? = nil) {
        usesAppProfile =
            store?.scope == .protected
            && store?.root
                == URL.applicationSupportDirectory.appending(component: "Unbound").standardizedFileURL
    }

    private var context: LAContext?
    private var identity: KeychainIdentity?
    private var invalidated = false

    func confirmOwner() async throws {
        try await confirm(reason: String(localized: "Unlock this private window and its saved documents."))
    }

    func confirmRemoval() async throws {
        try await confirm(
            reason: String(localized: "Remove all private library data and its key from this Mac."))
    }

    private func confirm(reason: String) async throws {
        try Task.checkCancellation()
        guard !invalidated, context == nil, let application = KeychainIdentity.current else {
            throw ReadingError.authenticationFailed
        }
        let fresh = LAContext()
        context = fresh
        fresh.touchIDAuthenticationAllowableReuseDuration = 0
        guard fresh.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            throw ReadingError.authenticationFailed
        }
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            fresh.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                if success {
                    reply.resume()
                } else if let failure = error as? LAError,
                    [.userCancel, .systemCancel, .appCancel].contains(failure.code)
                {
                    reply.resume(throwing: CancellationError())
                } else {
                    reply.resume(throwing: ReadingError.authenticationFailed)
                }
            }
        }
        try Task.checkCancellation()
        guard !invalidated, context === fresh else { throw CancellationError() }
        // Only this prompt may authorize access. No extra prompt after deactivation.
        fresh.interactionNotAllowed = true
        identity = application
    }

    func readKey() throws -> SymmetricKey? {
        try Task.checkCancellation()
        guard !invalidated, let identity, let context else { throw ReadingError.authenticationFailed }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(identity.query(context) as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, var bytes = result as? Data, bytes.count == 32 else {
            throw ReadingError.authenticationFailed
        }
        result = nil
        defer { bytes.resetBytes(in: bytes.indices) }
        try Task.checkCancellation()
        return SymmetricKey(data: bytes)
    }

    func addKey() throws {
        try Task.checkCancellation()
        guard !invalidated, let identity, let context else { throw ReadingError.authenticationFailed }
        var bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        defer { bytes.resetBytes(in: bytes.indices) }
        let entry = try identity.enrollment(context, bytes: bytes)
        let result = SecItemAdd(entry as CFDictionary, nil)
        // Another window may already have enrolled. The caller must read back the winner.
        guard result == errSecSuccess || result == errSecDuplicateItem else {
            throw ReadingError.authenticationFailed
        }
    }

    /// Only the committed removal path calls this. Cold recovery has no
    /// previous authentication context and must not ask for the lost key.
    func deleteKey() throws {
        guard usesAppProfile, !invalidated, let application = KeychainIdentity.current else {
            throw StorageFailure.unavailable
        }
        let deletion = application.deletion(context ?? LAContext())
        try KeychainIdentity.requireDeletion(SecItemDelete(deletion as CFDictionary))
    }

    func invalidate() {
        invalidated = true
        identity = nil
        context?.invalidate()
        context = nil
    }
}

extension WindowSession {
    public static var hasPrivateKeychainIdentity: Bool { KeychainIdentity.current != nil }

    public static func privateWindow(
        id: UUID = UUID(), store: LibraryStore, visible: @escaping @MainActor () -> Bool
    ) -> WindowSession {
        privateWindow(id: id, store: store, visible: visible, make: { MacOwnerChallenge(store: store) })
    }

    package static func privateWindow(
        id: UUID = UUID(), store: LibraryStore, visible: @escaping @MainActor () -> Bool,
        make: @escaping @MainActor () -> any OwnerChallenge
    ) -> WindowSession {
        let device = DeviceAuthenticator(store: store, visible: visible, make: make)
        return WindowSession(scope: .protected, id: id, authenticator: device)
    }
}

extension KeychainIdentity {
    /// No legacy account fallback and no service-wide selector.
    func importedItem(_ item: ImportedKeychain.Item, context: LAContext) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: bundle + ".ImportedLibrary",
            kSecAttrAccount as String: item.account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: context,
        ]
    }
}

/// Only this actor can pair a real system backend with the current signed profile.
/// Tests supply their own item store, never a selectable authentication mode.
private struct SystemImportedItems: ImportedKeychain.Items {
    func read(_ query: [String: Any]) -> (OSStatus, Data?) {
        guard query[kSecReturnData as String] as? Bool == true else {
            return (SecItemCopyMatching(query as CFDictionary, nil), nil)
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func update(_ query: [String: Any], value: Data) -> OSStatus {
        SecItemUpdate(query as CFDictionary, [kSecValueData as String: value] as CFDictionary)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }
}

extension MacOwnerChallenge {
    private func importedProfile(_ library: ImportedLibrary) throws -> KeychainIdentity {
        guard !usesAppProfile, !invalidated, context == nil,
            library.support == URL.applicationSupportDirectory, let profile = KeychainIdentity.current
        else { throw ReadingError.restricted }
        return profile
    }

    private func importedAccess(_ profile: KeychainIdentity, _ context: LAContext) -> ImportedKeychain {
        ImportedKeychain(identity: profile, context: context, items: SystemImportedItems())
    }

    func validateImported(_ library: ImportedLibrary, setup: Bool) async throws -> UUID {
        let profile = try importedProfile(library)
        defer { invalidate() }
        try await confirmOwner()
        guard let context, !invalidated else { throw CancellationError() }
        let access = importedAccess(profile, context)
        return try setup ? library.setUpPrivate(using: access) : library.openPrivate(using: access)
    }

    func reviewImportedRemoval(_ library: ImportedLibrary) throws -> ImportedLibrary.Retirement {
        let profile = try importedProfile(library)
        let silent = LAContext()
        defer { silent.invalidate() }
        return try library.reviewRetirement(using: importedAccess(profile, silent))
    }

    func keepImportedPrivate(_ library: ImportedLibrary, review: ImportedLibrary.Retirement) async throws {
        let profile = try importedProfile(library)
        defer { invalidate() }
        try await confirmOwner()
        guard let context, !invalidated else { throw CancellationError() }
        try library.keepPrivate(review, using: importedAccess(profile, context))
    }

    func confirmImportedRemoval(
        _ library: ImportedLibrary, review: ImportedLibrary.Retirement,
        didCommit: @Sendable () -> Void = {}
    ) async throws {
        let profile = try importedProfile(library)
        defer { invalidate() }
        try await confirmRemoval()
        guard let context, !invalidated else { throw CancellationError() }
        try library.retire(review, using: importedAccess(profile, context)) { step in
            if step == .committed { didCommit() }
        }
    }

    func recoverImportedRemoval(_ library: ImportedLibrary) throws {
        let profile = try importedProfile(library)
        let silent = LAContext()
        defer { silent.invalidate() }
        try library.resumeRetirement(using: importedAccess(profile, silent))
    }
}
