import Foundation
import Testing
import UnboundCore

private let received = Date(timeIntervalSince1970: 1_700_000_000)  // Tue, 14 Nov 2023 22:13:20 GMT
private func policy(_ fields: [String: String], delay: TimeInterval = 0) -> CachePolicy {
    CachePolicy(headers: fields, requested: received.addingTimeInterval(-delay), received: received)
}

@Test func offlinePermissionIsIndependentOfFreshnessAndSharedCacheRules() throws {
    let unspecified = policy([:])
    #expect(!unspecified.isFresh(at: received))
    #expect(unspecified.reuse(at: received) == .offline)
    #expect(unspecified.allowsQuotedAnchors)
    let regular = policy(["Cache-Control": "private, max-age=60, proxy-revalidate, s-maxage=0"])
    #expect(regular.isFresh(at: received.addingTimeInterval(59)))
    #expect(!regular.isFresh(at: received.addingTimeInterval(60)))
    #expect(regular.mayPin(at: received.addingTimeInterval(60)))
    #expect(regular.reuse(at: .distantFuture) == .offline)
    #expect(try JSONDecoder().decode(CachePolicy.self, from: JSONEncoder().encode(regular)) == regular)
}

@Test func explicitRestrictionsWinRegardlessOfOrderCaseOrQuotedCommas() {
    for value in [
        "NO-STORE", "private, no-store, max-age=90", "no-cache, NO-STORE", "No-Store = 1",
        "extension=\"foo,bar\", no-store", "no-store, public, immutable",
    ] {
        let rule = policy(["CaChE-CoNtRoL": value])
        #expect(!rule.allowsStorage)
        #expect(!rule.allowsQuotedAnchors)
        #expect(!rule.mayPin(at: received))
        #expect(rule.reuse(at: received) == .onlineOnly)
    }
    for value in ["public, no-cache", "no-cache=\"a,b\", max-age=60", "No-CaChE, must-revalidate"] {
        let rule = policy(["Cache-Control": value])
        #expect(rule.allowsStorage)
        #expect(!rule.allowsQuotedAnchors)
        #expect(!rule.mayPin(at: received))
        #expect(rule.reuse(at: received) == .connectionRequired)
    }
    #expect(policy(["Cache-Control": "x=\"no-store,foo\", private"]).allowsStorage)
    #expect(!policy(["Cache-Control": "extension=\"broken, no-store"]).allowsStorage)
}

@Test func correctedAgeIncludesTransitAndAgeAndExpiresAtTheExactBoundary() {
    let deadline = received.addingTimeInterval(46)
    let rule = policy(
        [
            "Cache-Control": "must-revalidate, max-age=\"60\"",
            "Date": "Tue, 14 Nov 2023 22:13:12 GMT", "Age": "11",
            "Expires": "Thu, 01 Jan 1970 00:00:00 GMT",
        ], delay: 3)
    #expect(rule.reuse(at: received) == .offlineUntil(deadline))
    #expect(rule.mayPin(at: deadline.addingTimeInterval(-0.1)))
    #expect(!rule.isFresh(at: deadline))
    #expect(!rule.mayPin(at: deadline))
    #expect(rule.reuse(at: deadline) == .connectionRequired)
    #expect(rule.reuse(at: received.addingTimeInterval(-1)) == .connectionRequired)
    #expect(!rule.allowsQuotedAnchors)
    let apparent = policy(
        [
            "Cache-Control": "max-age=90, must-revalidate",
            "Date": "Tue, 14 Nov 2023 22:12:20 GMT", "Age": "3",
        ], delay: 2)
    #expect(apparent.reuse(at: received) == .offlineUntil(received.addingTimeInterval(30)))
}

@Test func expiresAndInvalidFreshnessNeverExtendMandatoryRevalidation() {
    let expiry = policy([
        "Cache-Control": "must-revalidate",
        "Date": "Tue, 14 Nov 2023 22:13:00 GMT", "Expires": "Tue, 14 Nov 2023 22:14:00 GMT",
    ])
    #expect(expiry.reuse(at: received) == .offlineUntil(received.addingTimeInterval(40)))
    for fields in [
        ["Cache-Control": "must-revalidate"],
        ["Cache-Control": "must-revalidate, max-age=100, max-age=10"],
        ["Cache-Control": "must-revalidate, max-age=12x", "Expires": "Tue, 14 Nov 2023 22:14:00 GMT"],
        ["Cache-Control": "must-revalidate, max-age=100", "Age": "-2"],
        ["Cache-Control": "must-revalidate, max-age=100", "Age": "999999999999999999999999999"],
        ["Cache-Control": "must-revalidate, max-age=100", "Date": "unknown"],
    ] {
        #expect(policy(fields).reuse(at: received) == .connectionRequired)
    }
}

@Test func validationMergesMatchingRulesAndReplacesChangedPolicy() {
    let old = policy(["Cache-Control": "max-age=60, must-revalidate", "Age": "59", "Vary": "Accept-Encoding"])
    let now = received.addingTimeInterval(400)
    let renewed = old.updating(headers: [:], requested: now, received: now)
    #expect(renewed.verifiedAt == now)
    #expect(renewed.reuse(at: now) == .offlineUntil(now.addingTimeInterval(60)))
    let restricted = renewed.updating(headers: ["cache-control": "no-cache"], requested: now, received: now)
    #expect(restricted.reuse(at: now) == .connectionRequired)
    let purged = restricted.updating(headers: ["Cache-Control": "no-store"], requested: now, received: now)
    #expect(!purged.allowsStorage)
    #expect(!purged.mayPin(at: now))
    #expect(!old.updating(headers: ["Vary": "*"], requested: now, received: now).allowsStorage)
    #expect(!policy(["Vary": "Accept, Cookie"]).allowsStorage)
    #expect(policy(["Vary": "Accept, Accept-Encoding"]).allowsStorage)
    #expect(!policy(["Vary": "Origin, If-None-Match"]).allowsStorage)
}

@Test(arguments: [
    "Origin", "User-Agent", "Accept-Encoding, Origin",
    "Origin, Access-Control-Request-Headers, Access-Control-Request-Method",
])
func varyingOnAFieldThatNeverChangesStillAllowsSaving(vary: String) {
    #expect(policy(["Vary": vary, "Cache-Control": "public"]).reuse(at: .now) == .offline)
}
