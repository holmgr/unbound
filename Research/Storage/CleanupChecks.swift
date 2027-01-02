import Foundation
import Security

@main
enum CleanupChecks {
    static func main() throws {
        for status in [errSecSuccess, errSecInteractionNotAllowed, errSecNotAvailable, errSecItemNotFound] {
            for absent in [false, true] {
                let result = TrialCleanup.finished(directoryAbsent: absent, status: status)
                precondition(result == (absent && status == errSecItemNotFound))
            }
        }
        print("Trial cleanup checks passed")
    }
}
