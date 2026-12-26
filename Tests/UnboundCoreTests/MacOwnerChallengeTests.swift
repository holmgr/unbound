import CryptoKit
import Foundation
import LocalAuthentication
import Security
import Testing

@testable import UnboundCore

@Test
func keychainIdentityRequiresTheSignedApplicationGroupAndSeparatesProfiles() throws {
    let bundle = "com.example.Reader"
    for application in [nil, "", bundle, ".\(bundle)", "*.\(bundle)", "EXAMPLE.\(bundle).Development"] {
        #expect(KeychainIdentity(bundle: bundle, application: application) == nil)
    }
    #expect(KeychainIdentity(bundle: nil, application: "EXAMPLE.\(bundle)") == nil)
    let context = LAContext()
    defer { context.invalidate() }
    let identity = try #require(KeychainIdentity(bundle: bundle, application: "EXAMPLE.\(bundle)"))
    let debug = try #require(
        KeychainIdentity(bundle: "\(bundle).Development", application: "EXAMPLE.\(bundle).Development"))
    let query = identity.query(context)
    let other = debug.query(context)
    #expect(query[kSecAttrAccessGroup as String] as? String == "EXAMPLE.\(bundle)")
    #expect(query[kSecAttrService as String] as? String != other[kSecAttrService as String] as? String)
    #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
    #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
    #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
    #expect(query[kSecUseAuthenticationContext as String] as? LAContext === context)
    #expect(query[kSecReturnData as String] as? Bool == true)
    #expect(query[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String)
    #expect(query[kSecValueData as String] == nil)
}

@Test
func keychainEnrollmentRequiresThisDeviceAndUserPresence() throws {
    let context = LAContext()
    defer { context.invalidate() }
    let identity = try #require(
        KeychainIdentity(bundle: "com.example.Test", application: "TEST.com.example.Test"))
    #expect(throws: ReadingError.authenticationFailed) {
        try identity.enrollment(context, bytes: Data(count: 16))
    }
    let add = try identity.enrollment(context, bytes: Data(count: 32))
    let expected = try #require(
        SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil))
    let acl = try #require(add[kSecAttrAccessControl as String])
    #expect(CFEqual(acl as CFTypeRef, expected))
    #expect(add[kSecUseDataProtectionKeychain as String] as? Bool == true)
    #expect(add[kSecAttrSynchronizable as String] as? Bool == false)
    #expect(add[kSecAttrAccessGroup as String] as? String == "TEST.com.example.Test")
    #expect(add[kSecUseAuthenticationContext as String] as? LAContext === context)
    #expect((add[kSecValueData as String] as? Data)?.count == 32)
    #expect(add[kSecReturnData as String] == nil)
    #expect(add[kSecMatchLimit as String] == nil)
}

@Test
func unauthenticatedOrInvalidatedMacChallengesCannotAttemptKeyAccess() async throws {
    let challenge = MacOwnerChallenge()
    await #expect(throws: ReadingError.authenticationFailed) { try await challenge.readKey() }
    await #expect(throws: ReadingError.authenticationFailed) { try await challenge.addKey() }
    await challenge.invalidate()
    await #expect(throws: ReadingError.authenticationFailed) { try await challenge.readKey() }
    await #expect(throws: ReadingError.authenticationFailed) { try await challenge.addKey() }
}

@Test(.libraryFixture) @MainActor
func aHiddenPrivateFactoryWindowFailsBeforeCreatingAPrompt() async throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let store = LibraryStore(root: space.root, scope: .protected)
    let id = UUID()
    let owner = WindowSession.privateWindow(id: id, store: store, visible: { false })
    #expect(owner.scope == .protected && owner.id == id)
    await #expect(throws: ReadingError.cancelled) { try await owner.setUpPrivateLibrary() }
    await #expect(throws: ReadingError.cancelled) { try await owner.unlock() }
    #expect(owner.isLocked)
    #expect(space.files.isEmpty)
}

@Test
func keychainRemovalTargetsOnlyTheLocalLibraryKeyAndToleratesAnAbsentItem() throws {
    let identity = try #require(
        KeychainIdentity(bundle: "com.example.Test", application: "TEST.com.example.Test"))
    let context = LAContext()
    defer { context.invalidate() }
    let deletion = identity.deletion(context)
    #expect(deletion[kSecClass as String] as? String == kSecClassGenericPassword as String)
    #expect(deletion[kSecAttrAccessGroup as String] as? String == "TEST.com.example.Test")
    #expect(deletion[kSecAttrService as String] as? String == "com.example.Test.PrivateLibrary")
    #expect(deletion[kSecAttrAccount as String] as? String == "library-key-v1")
    #expect(deletion[kSecAttrSynchronizable as String] as? Bool == false)
    #expect(deletion[kSecUseDataProtectionKeychain as String] as? Bool == true)
    #expect(deletion[kSecUseAuthenticationContext as String] as? LAContext === context)
    #expect(context.interactionNotAllowed)
    #expect(deletion[kSecReturnData as String] == nil)
    #expect(deletion[kSecMatchLimit as String] == nil)
    #expect(deletion[kSecValueData as String] == nil)
    try KeychainIdentity.requireDeletion(errSecSuccess)
    try KeychainIdentity.requireDeletion(errSecItemNotFound)
    for code in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecMissingEntitlement]
    {
        #expect(throws: StorageFailure.unavailable) { try KeychainIdentity.requireDeletion(code) }
    }
}
