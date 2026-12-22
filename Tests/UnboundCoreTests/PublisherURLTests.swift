import Foundation
import Testing

@testable import UnboundCore

@Test func allEntryPointsKeepSignedQueriesButDiscardFragmentsAndDiagnostics() throws {
    let raw = "https://Manuals.Example.com/v%202/?order=3&token=a%2Bb%2F#page=24"
    let link = try PublisherURL(" \n" + raw + "\n")
    #expect(link.host == "manuals.example.com")
    #expect(link.url.absoluteString == "https://manuals.example.com/v%202/?order=3&token=a%2Bb%2F")
    #expect(!String(describing: link).contains("token"))
    #expect(!String(reflecting: link).contains("example"))
    #expect(try PublisherURL("https://Böcker.se/Ä").host == "xn--bcker-jua.se")
    for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["URL": raw], format: format, options: 0)
        #expect(try PublisherURL(webLocation: data) == link)
    }
    #expect(try JSONDecoder().decode(PublisherURL.self, from: JSONEncoder().encode(link)) == link)
    #expect(throws: LinkFailure.invalidLink) {
        try PublisherURL(webLocation: Data(repeating: 0, count: 65537))
    }
    #expect(throws: LinkFailure.invalidLink) { try PublisherURL(webLocation: Data("broken".utf8)) }
    let tampered = try JSONEncoder().encode("https://127.0.0.1/secret")
    #expect(throws: LinkFailure.nonpublic) { try JSONDecoder().decode(PublisherURL.self, from: tampered) }
}

@Test func rejectCredentialsAmbiguousHostsAndNonpublicLinksBeforeResolving() throws {
    for value in ["http://manuals.example.com/a.pdf", "ftp://manuals.example.com/", "file:///tmp/x"] {
        #expect(throws: LinkFailure.httpsRequired) { try PublisherURL(value) }
    }
    for value in [
        "https://user:pass@manuals.example.com", "https://@manuals.example.com",
        "https://manuals.example.com@localhost",
    ] {
        #expect(throws: LinkFailure.credentials) { try PublisherURL(value) }
    }
    for authority in [
        "localhost", "localhost.", "printer.local", "a.internal", "foo.localhost", "a.onion",
        "a.invalid", "host", "foo。local", "169.254.169.254", "127.0.0.1", "10.1.1.2",
        "0.0.0.0", "100.64.1.2", "172.20.1.1", "192.168.1.1", "198.18.1.1", "224.1.2.3",
        "255.255.255.255", "192.0.2.1", "198.51.100.10", "203.0.113.1",
        "[::]", "[::1]", "[fe80::123]", "[fc00::1]", "[2001:db8::1]", "[2002:7f00:1::]",
        "[::ffff:127.0.0.1]", "[64:ff9b::a00:1]", "[3fff::123:1]",
    ] {
        #expect(throws: LinkFailure.nonpublic) { try PublisherURL("https://" + authority + "/x") }
    }
    for authority in [
        "127.1", "2130706433", "0x7f000001", "0177.0.0.1", "0x7f.0.0.1", "%31%32%37.0.0.1",
        "[fe80::1%25lo0]", "-a.b.net", "foo..com", "example.com:", "example.com:0",
        "example.com:65536", "example.com\\@manuals.example.com", "example.com\n.test",
    ] {
        #expect(throws: (any Error).self) { try PublisherURL("https://" + authority + "/x") }
    }
}

@Test func everyResolvedAddressMustBePublicIncludingMixedFamilies() throws {
    let link = try PublisherURL("https://manuals.example.com:8443/a")
    try link.validate(resolved: ["8.8.8.8", "2606:4700:4700::1111"])
    for value in ["8.8.8.8", "172.32.0.1", "100.128.0.1", "[2606:4700:4700::1111]"] {
        _ = try PublisherURL("https://\(value)/")
    }
    #expect(throws: LinkFailure.resolutionFailed) { try link.validate(resolved: []) }
    for bad in ["127.0.0.2", "::1", "fc00::1", "0.1.0.1", "bad", "::ffff:192.168.0.1", "8.8.8.8%lo0"] {
        #expect(throws: LinkFailure.nonpublic) { try link.validate(resolved: ["8.8.8.8", bad]) }
    }
}
