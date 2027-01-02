import Darwin
import Foundation
import Security

/// Research host only. Check before accessing Application Support or a Keychain item.
struct TrialProfile {
    static let bundle = "com.holmgr.Unbound.StorageTrial"
    var login: String
    var signed: Bool
    var sandboxed: Bool
    var application: String
    var groups: [String]
    var network: Bool

    var allowed: Bool {
        guard login == "unboundtrial", signed, sandboxed, !network, groups == [application],
            let team = application.split(separator: ".").first,
            team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) })
        else { return false }
        return application == "\(team).\(Self.bundle)"
    }

    static func currentAllowed() -> Bool {
        guard getuid() == geteuid(), getuid() >= 501, let entry = getpwuid(getuid()),
            let name = entry.pointee.pw_name, Bundle.main.bundleIdentifier == bundle,
            FileManager.default.fileExists(
                atPath: Bundle.main.bundleURL.appending(path: "Contents/embedded.provisionprofile").path)
        else { return false }
        let login = String(cString: name)
        var code: SecCode?
        var rule: SecRequirement?
        let requirement = "anchor apple generic and identifier \"\(bundle)\""
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
            SecCodeCheckValidity(code, [], rule) == errSecSuccess,
            let task = SecTaskCreateFromSelf(nil)
        else { return false }
        func entitlement(_ key: String) -> Any? {
            SecTaskCopyValueForEntitlement(task, key as CFString, nil)
        }
        guard let app = entitlement("com.apple.application-identifier") as? String,
            let groups = entitlement("keychain-access-groups") as? [String]
        else { return false }
        return TrialProfile(
            login: login, signed: true,
            sandboxed: entitlement("com.apple.security.app-sandbox") as? Bool == true,
            application: app, groups: groups,
            network: entitlement("com.apple.security.network.client") != nil
                || entitlement("com.apple.security.network.server") != nil
        ).allowed
    }
}
