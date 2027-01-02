import Security

enum TrialCleanup {
    // Successful recovery also includes no-op launches with an active library.
    static func finished(directoryAbsent: Bool, status: OSStatus) -> Bool {
        directoryAbsent && status == errSecItemNotFound
    }
}
