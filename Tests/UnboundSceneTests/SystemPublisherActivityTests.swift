import Foundation
import Testing
import UnboundCore

@testable import UnboundViews

@Test @MainActor
func systemPublisherActivityMakesADeferrableHourlyOpportunityPerBundle() {
    let name = "com.holmgr.Unbound.SyntheticTests"
    let adapter = SystemPublisherActivity(identifier: name)
    let scheduler = adapter.makeScheduler()
    #expect(scheduler.identifier == name + ".checkPublishers")
    #expect(scheduler.identifier == adapter.makeScheduler().identifier)
    #expect(scheduler.repeats)
    #expect(scheduler.interval == 3600 && scheduler.tolerance == 900)
    #expect(scheduler.qualityOfService == .background)
    #expect(!adapter.shouldDefer)
    adapter.invalidate()
}

@Test @MainActor
func systemPublisherActivityOnlyConsultsTheSystemDuringItsOwnJob() {
    let adapter = SystemPublisherActivity(identifier: "com.holmgr.Unbound.SyntheticTests")
    adapter.schedule { .finished }
    // The scheduler raises an Objective-C exception outside its activity.
    #expect(!adapter.shouldDefer)
    adapter.schedule { .finished }
    #expect(!adapter.shouldDefer)
    adapter.invalidate()
    #expect(!adapter.shouldDefer)
}

@Test(arguments: [true, false]) @MainActor
func systemPublisherActivityMapsDeferredAndCompletedPasses(deferPass: Bool) async {
    let result = await SystemPublisherActivity.outcome { deferPass ? .deferred : .finished }
    #expect(result == (deferPass ? .deferred : .finished))
}
