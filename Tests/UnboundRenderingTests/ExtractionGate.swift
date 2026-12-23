import Foundation
import os

@testable import UnboundCore

/// Holds every PDF extraction while closed, so a test's ordering never depends on time.
final class ExtractionGate: Sendable {
    private let closed = OSAllocatedUnfairLock(initialState: false)

    func close() {
        closed.withLock {
            if !$0 { SourcePDF.workQueue.suspend() }
            $0 = true
        }
    }

    func release() {
        closed.withLock {
            if $0 { SourcePDF.workQueue.resume() }
            $0 = false
        }
    }

    @MainActor func closeOnNextSlice(of display: ReadingPresentation) {
        withObservationTracking {
            _ = display.slice
        } onChange: {
            self.close()
        }
    }
}
