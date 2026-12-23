import Darwin
import Foundation
import Testing

@testable import UnboundCore

@Test(.libraryFixture, arguments: [true, false])
func directoryLeaseEndsEvenIfTheDescriptorWasDuplicatedBeforeExec(exclusive: Bool) throws {
    let space = try ScratchSpace()
    defer { try? space.remove() }
    let files = ManagedFiles(root: space.root, scope: .protected)
    let copy: Int32
    do {
        let lease = try DirectoryLease(files, exclusive: exclusive)
        // Model another reference between a process launch and close-on-exec.
        copy = fcntl(lease.descriptor, F_DUPFD_CLOEXEC, 0)
        try #require(copy >= 0)
        #expect(throws: StorageFailure.conflict) { try DirectoryLease(files, exclusive: true) }
        withExtendedLifetime(lease) {}
    }
    defer { Darwin.close(copy) }
    let reacquired = try DirectoryLease(files, exclusive: true)
    #expect(fcntl(copy, F_GETFD) != -1)
    #expect(throws: StorageFailure.conflict) { try DirectoryLease(files, exclusive: false) }
    withExtendedLifetime(reacquired) {}
}
