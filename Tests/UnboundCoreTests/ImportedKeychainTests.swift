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
        let setup = PrivateEnrollment(id: id, phase: .enrolling)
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
