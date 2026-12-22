import Testing
import UnboundCore
import UnboundFixtures

@MainActor
func verifyDocuments(_ documents: [DocumentProof]) async throws {
    for document in documents {
        let result = try await document.evaluate()
        let findings = result.issues.map(\.rawValue).sorted().joined(separator: ",")
        let words = result.words.map { "\($0.errors)/\($0.count)" } ?? "manual"
        let counts = "pages \(document.pages.count) passages \(result.passages) warnings \(result.warnings)"
        print("Corpus \(document.code) \(counts) errors \(words)")
        #expect(result.issues.isEmpty, "\(document.code) \(findings)")
    }
}

@Test @MainActor
func pairedManualCorpus() async throws {
    let opening = PageProof.text([
        Mark("A Field Guide to Tides", 674, kind: .title),
        Mark("At dawn, the water beneath the footbridge is still.", 570),
        Mark("weather-worn gauge", 455),
        Mark("Before you begin", 365, kind: .heading),
        Mark("1. Find the same mark", 321, kind: .listItem),
        Mark("2. Keep the date", 295, kind: .listItem),
        Mark("3. Write down any changes", 269, kind: .listItem),
    ])
    let inserted = PageProof.text([
        Mark("Choosing a reference point", 674, kind: .title),
        Mark("A copper nail sits just above the top", 608),
    ])
    let readings = PageProof.text([
        Mark("Reading the water", 674, kind: .title),
        Mark("The painted numbers run up", 610),
        Mark("A second observation", 535, kind: .heading),
        Mark("Wait until the wash from the ferry has settled.", 497),
        Mark("Compare the two readings before you leave.", 446),
        Mark("If the second mark is higher", 397),
        Mark("A single observation gives a height.", 312),
    ])
    let gauge = PageProof.gap(
        .graphics,
        [
            Mark("At the harbor wall", 674),
            Mark("Follow the painted scale", 610),
            Mark("Figure 1. The harbor gauge", 276),
        ])
    let notebook = PageProof.text([
        Mark("Keeping a notebook", 674, kind: .title),
        Mark("The station log uses", 605),
        Mark("tide --station east\n    --time 08:15 --height 1.20", 550, kind: .code),
        Mark("In the evening the path reappears.", 445),
    ])
    try await verifyDocuments([
        DocumentProof("T1", ReferenceManual.pdf(.original), [opening, readings, gauge, notebook]),
        DocumentProof("T2", ReferenceManual.pdf(.inserted), [opening, inserted, readings, gauge, notebook]),
        DocumentProof(
            "T3", ReferenceManual.pdf(.duplicated), [opening, readings, readings, gauge, notebook]),
        DocumentProof("T4", ReferenceManual.pdf(.deleted), [opening, gauge, notebook]),
    ])
}
