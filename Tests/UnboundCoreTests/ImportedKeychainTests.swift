import Foundation
import LocalAuthentication
import Security
import Testing

@testable import UnboundCore

struct ImportedKeychainTests {
    @Test func exactTargetsSeparateLegacyControlAndEveryEnrollment() throws {
        let identity = try #require(
            KeychainIdentity(bundle: "com.example.Trial", application: "TEST.com.example.Trial"))
        let context = LAContext()
        defer { context.invalidate() }
        let first = UUID()
        let next = UUID()
        let legacy = identity.deletion(context)
        let targets: [ImportedKeychain.Item] = [.control, .key(first), .key(next)]
        var accounts = Set<String>()
        for item in targets {
            let query = identity.importedItem(item, context: context)
            #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
            #expect(query[kSecAttrAccessGroup as String] as? String == "TEST.com.example.Trial")
            #expect(query[kSecAttrService as String] as? String == "com.example.Trial.ImportedLibrary")
            #expect(
                query[kSecAttrService as String] as? String != legacy[kSecAttrService as String] as? String)
            #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
            #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
            #expect(query[kSecUseAuthenticationContext as String] as? LAContext === context)
            #expect(query[kSecValueData as String] == nil)
            accounts.insert(try #require(query[kSecAttrAccount as String] as? String))
        }
        #expect(accounts == ["control-v1", "protected-key-v1.\(first)", "protected-key-v1.\(next)"])
        #expect(legacy[kSecAttrAccount as String] as? String == "library-key-v1")
    }

    @Test func onlyAnExactDurableDecisionPermitsRetirement() throws {
        let id = UUID()
        let setup = PrivateEnrollment(owner: UUID(), id: id, phase: .enrolling)
        let active = try setup.transition(to: .active)
        let retired = try active.transition(to: .retiring)
        for state in [setup, active, retired] {
            #expect(try PrivateEnrollment(record: state.record) == state)
            #expect(throws: StorageFailure.corrupt) {
                try PrivateEnrollment(record: state.record + Data([0]))
            }
            #expect(throws: StorageFailure.conflict) { try state.transition(to: .enrolling) }
        }
        #expect(throws: StorageFailure.conflict) { try retired.transition(to: .active) }
        #expect(throws: StorageFailure.conflict) { try retired.transition(to: .retiring) }
        #expect(throws: StorageFailure.conflict) { try active.requireRetirement(of: id) }
        #expect(throws: StorageFailure.conflict) { try retired.requireRetirement(of: UUID()) }
        try retired.requireRetirement(of: id)
        #expect(try setup.transition(to: .retiring) == retired)
        #expect(throws: StorageFailure.corrupt) { try PrivateEnrollment(record: Data()) }
    }
}

final class FixtureItems: ImportedKeychain.Items {
    var values: [String: Data] = [:]
    var unavailable = false
    var deletions: [String] = []
    var adds = 0

    func account(_ attributes: [String: Any]) -> String {
        #expect(attributes[kSecAttrService as String] as? String == "com.example.Trial.ImportedLibrary")
        #expect(
            (attributes[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true)
        return attributes[kSecAttrAccount as String] as? String ?? ""
    }

    func read(_ query: [String: Any]) -> (OSStatus, Data?) {
        if unavailable { return (errSecInteractionNotAllowed, nil) }
        guard let data = values[account(query)] else { return (errSecItemNotFound, nil) }
        return (errSecSuccess, data)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        let name = account(attributes)
        guard values[name] == nil else { return errSecDuplicateItem }
        if name == "control-v1" {
            #expect(
                attributes[kSecAttrAccessible as String] as? String
                    == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        } else {
            guard let acl = attributes[kSecAttrAccessControl as String],
                let required = SecAccessControlCreateWithFlags(
                    nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
            else { return errSecParam }
            #expect(CFEqual(acl as CFTypeRef, required))
        }
        values[name] = attributes[kSecValueData as String] as? Data
        adds += 1
        return errSecSuccess
    }

    func update(_ query: [String: Any], value: Data) -> OSStatus {
        let name = account(query)
        guard values[name] != nil else { return errSecItemNotFound }
        values[name] = value
        return errSecSuccess
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        let name = account(query)
        deletions.append(name)
        return values.removeValue(forKey: name) == nil ? errSecItemNotFound : errSecSuccess
    }

    func adapter() throws -> ImportedKeychain {
        let identity = try #require(
            KeychainIdentity(bundle: "com.example.Trial", application: "TEST.com.example.Trial"))
        return ImportedKeychain(identity: identity, context: LAContext(), items: self)
    }
}

extension ImportedKeychainTests {
    @Test func retryNeverReplacesAKeyOrReusesRetirementAuthority() throws {
        let items = FixtureItems()
        let store = try items.adapter()
        let setup = try store.begin(owner: UUID())
        let first = try store.enroll(setup)
        let reopened = try items.adapter()
        #expect(try reopened.enroll(setup) == first)
        #expect(items.adds == 2)
        let active = try reopened.advance(setup, to: .active)
        #expect(throws: StorageFailure.conflict) { try store.advance(setup, to: .retiring) }
        #expect(throws: StorageFailure.conflict) { try store.deleteKey(receipt: active.id) }
        #expect(items.deletions.isEmpty)
        let retired = try store.advance(active, to: .retiring)
        #expect(throws: StorageFailure.conflict) { try store.deleteKey(receipt: UUID()) }
        #expect(throws: StorageFailure.conflict) { try store.finish(retired) }
        try reopened.deleteKey(receipt: retired.id)
        try reopened.deleteKey(receipt: retired.id)
        try reopened.finish(retired)
        #expect(items.values.isEmpty)
        let replacement = try store.begin(owner: UUID())
        _ = try store.enroll(replacement)
        let count = items.deletions.count
        #expect(throws: StorageFailure.conflict) { try reopened.deleteKey(receipt: retired.id) }
        #expect(throws: StorageFailure.conflict) { try reopened.finish(retired) }
        #expect(items.deletions.count == count)
        #expect(try store.control() == replacement)
    }

    @Test func unavailableAccessAndLostActiveKeyCannotStartEnrollment() throws {
        let items = FixtureItems()
        let store = try items.adapter()
        items.unavailable = true
        #expect(throws: StorageFailure.unavailable) { try store.begin(owner: UUID()) }
        #expect(items.adds == 0)
        items.unavailable = false
        let setup = try store.begin(owner: UUID())
        _ = try store.enroll(setup)
        let active = try store.advance(setup, to: .active)
        items.values["protected-key-v1.\(active.id)"] = nil
        #expect(throws: StorageFailure.notFound) { try store.readKey(active) }
        #expect(throws: StorageFailure.conflict) { try store.enroll(active) }
        #expect(throws: StorageFailure.conflict) { try store.begin(owner: UUID()) }
        #expect(items.adds == 2)
        let retiring = try store.advance(active, to: .retiring)
        items.unavailable = true
        #expect(throws: StorageFailure.unavailable) { try store.deleteKey(receipt: retiring.id) }
        #expect(items.deletions.isEmpty)
    }
}

extension ImportedKeychainTests {
    @Test(.libraryFixture)
    func systemAdapterRefusesAnInjectedRootBeforeAnyPromptOrKeychainRequest() async throws {
        let space = try ScratchSpace()
        defer { try? space.remove() }
        let library = ImportedLibrary(support: space.root)
        _ = try library.create()
        let challenge = MacOwnerChallenge()
        await #expect(throws: ReadingError.restricted) {
            try await challenge.validateImported(library, setup: true)
        }
        await #expect(throws: ReadingError.restricted) {
            try await challenge.reviewImportedRemoval(library)
        }
        await #expect(throws: ReadingError.restricted) {
            try await challenge.recoverImportedRemoval(library)
        }
        let items = FixtureItems()
        let keys = try items.adapter()
        let id = try library.setUpPrivate(using: keys)
        let review = try library.reviewRetirement(using: keys)
        await #expect(throws: ReadingError.restricted) {
            try await challenge.confirmImportedRemoval(library, review: review) {
                Issue.record("Unexpected removal commitment")
            }
        }
        #expect(try library.openPrivate(using: keys) == id)
        #expect(items.deletions.isEmpty)
    }
}
