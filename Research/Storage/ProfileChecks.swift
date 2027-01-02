import Foundation

@main
enum ProfileChecks {
    static func main() {
        let group = "ABCDEFGHIJ.com.holmgr.Unbound.StorageTrial"
        var valid = TrialProfile(
            login: "unboundtrial", signed: true, sandboxed: true, application: group,
            groups: [group], network: false)
        precondition(valid.allowed)
        func reject(_ change: (inout TrialProfile) -> Void) {
            var profile = valid
            change(&profile)
            precondition(!profile.allowed)
        }
        reject { $0.login = "personal" }
        reject { $0.signed = false }
        reject { $0.sandboxed = false }
        reject { $0.network = true }
        reject { $0.groups = [] }
        reject { $0.groups = [group, "unrelated"] }
        reject { $0.application = "ABCDEFGHIJ.com.holmgr.Unbound" }
        reject {
            $0.application = ""
            $0.groups = [""]
        }
        valid.application = "ABCDEFGHIJ.com.holmgr.Unbound.Development"
        valid.groups = [valid.application]
        precondition(!valid.allowed)
        precondition(!TrialProfile.currentAllowed())
        print("Trial profile checks passed")
    }
}
