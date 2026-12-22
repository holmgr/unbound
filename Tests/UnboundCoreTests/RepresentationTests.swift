import Foundation
import Testing

@testable import UnboundCore

@Test func validatorsBelongOnlyToTheCheckedRepresentation() throws {
    let source = try PublisherURL("https://manuals.example.com/current")
    let target = try PublisherURL("https://files.example.com/a?id=2")
    let next = try PublisherURL("https://files.example.com/a?id=3")
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let stamp = "Tue, 14 Nov 2023 22:13:00 GMT"
    let record = Representation(
        effective: target,
        headers: [
            "ETAG": "\"v2\"", "Last-modified": stamp, "Cache-Control": "max-age=20",
            "Set-Cookie": "unrelated-control", "x-filename": "unrelated-control",
        ], requested: now, received: now)
    #expect(record.conditions(for: source).isEmpty)
    #expect(record.conditions(for: next).isEmpty)
    #expect(record.conditions(for: target) == ["If-None-Match": "\"v2\"", "If-Modified-Since": stamp])
    #expect(try JSONEncoder().encode(record).range(of: Data("unrelated-control".utf8)) == nil)
    #expect(record.validated(at: source, headers: [:], requested: now, received: now) == nil)
    #expect(record.validated(at: target, headers: ["ETag": "\"v3\""], requested: now, received: now) == nil)
    let later = now.addingTimeInterval(24)
    let updated = try #require(
        record.validated(
            at: target, headers: ["cache-control": "no-cache", "ETag": "W/\"v2\""], requested: later,
            received: later))
    #expect(updated.conditions(for: target)["If-None-Match"] == "W/\"v2\"")
    #expect(updated.conditions(for: target)["If-Modified-Since"] == stamp)
    #expect(updated.policy.verifiedAt == later)
    #expect(updated.policy.reuse(at: later) == .connectionRequired)
    let purge = try #require(
        record.validated(
            at: target, headers: ["Cache-Control": "no-store"], requested: later, received: later))
    #expect(!purge.policy.allowsStorage)
    #expect(purge.conditions(for: target).isEmpty)
}

@Test func noConditionalReuseWithoutASafeValidator() throws {
    let target = try PublisherURL("https://manuals.example.com/current")
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    for invalid in [
        "*", "not-quoted", "\"part\" , \"two\"", "\"aa\r\nOrigin: x\"", "\"a b\"",
        "\"" + String(repeating: "v", count: 5_000) + "\"",
    ] {
        let response = Representation(
            effective: target, headers: ["ETag": invalid, "Last-Modified": "never"],
            requested: now, received: now)
        #expect(response.conditions(for: target).isEmpty)
        #expect(response.validated(at: target, headers: [:], requested: now, received: now) == nil)
    }
    let stamp = "Tue, 14 Nov 2023 22:13:00 GMT"
    let response = Representation(
        effective: target, headers: ["last-modified": stamp], requested: now, received: now)
    #expect(response.conditions(for: target) == ["If-Modified-Since": stamp])
    #expect(
        response.validated(
            at: target, headers: ["last-modified": "Tue, 14 Nov 2023 23:13:00 GMT"],
            requested: now, received: now) == nil)
    #expect(response.validated(at: target, headers: [:], requested: now, received: now) != nil)
}
