import Testing
import UnboundCore

@MainActor
@Test func privateWindowDeniesQueriesBeforeRevealingAnyState() {
    let privateWindow = WindowSession(scope: .protected)
    let ordinary = WindowSession(scope: .ordinary)
    #expect(privateWindow.isLocked)
    for command in [ReadingCommand.read, .copy, .share, .print, .export, .inspect] {
        #expect(throws: ReadingError.locked) { try privateWindow.perform(command) }
        #expect(throws: ReadingError.empty) { try ordinary.perform(command) }
    }
}

@MainActor
@Test func closingRevokesEvenAnOrdinaryWindow() {
    let window = WindowSession(scope: .ordinary)
    window.close()
    #expect(throws: ReadingError.closed) { try window.perform(.read) }
}
