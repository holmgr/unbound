import Testing
import UnboundCore

@testable import UnboundFixtures

@Test @MainActor
func manualCorpus() async throws {
    try await verifyDocuments([rainGauge(), logbook(), map()])
}

private func rainGauge() -> DocumentProof {
    var page = ProofPage()
    page.line("After a shower", y: 680, size: 25, face: .heading)
    page.paragraph(
        [
            "Measure at the same hour every day, including dry days.",
            "Enter the value in millimeters on the card beside the door.",
        ], y: 608)
    page.line("The morning round", y: 536, size: 17, face: .heading)
    page.line("1) Hold the cylinder upright.", y: 482)
    page.line("2) Read the lowest point of the curve.", y: 448)
    page.line("3) Empty the cylinder and replace it.", y: 414)
    page.line("A trace is different from a zero.", y: 360, face: .italic)
    return DocumentProof(
        "D06", SyntheticPDF.render([page], title: "After a shower"),
        [
            .text([
                Mark("After a shower", 680, kind: .title),
                Mark("Measure at the same hour", 608), Mark("The morning round", 536, kind: .heading),
                Mark("1) Hold the cylinder upright.", 482, kind: .listItem),
                Mark("2) Read the lowest point of the curve.", 448, kind: .listItem),
                Mark("3) Empty the cylinder and replace it.", 414, kind: .listItem),
                Mark("A trace is different from a zero.", 360),
            ])
        ])
}

private func logbook() -> DocumentProof {
    var page = ProofPage()
    page.line("Reading a sample", y: 679, size: 25, face: .heading)
    page.paragraph(
        [
            "Discard a line only when every field is empty.",
            "Indent the last two instructions by four spaces.",
        ], y: 581)
    page.line("for row in records:", y: 480, size: 12, face: .code)
    page.line("    keep = any(row)", y: 463, size: 12, face: .code)
    page.line("    print(row, keep)", y: 446, size: 12, face: .code)
    page.line("The final column records the decision.", y: 386)
    return DocumentProof(
        "D07", SyntheticPDF.render([page], title: "Reading a sample"),
        [
            .text([
                Mark("Reading a sample", 679, kind: .title), Mark("Discard a line only", 581),
                Mark("for row in records:\n    keep = any(row)\n    print(row, keep)", 480, kind: .code),
                Mark("The final column records the decision.", 386),
            ])
        ])
}

private func map() -> DocumentProof {
    var page = ProofPage()
    page.line("A walk to the mill", y: 660, size: 25, face: .heading)
    page.line("Cross the stream at the marked bridge.", y: 610)
    page.content += """
        q 0.81 0.90 0.84 rg 72 250 450 310 re f
        0.12 0.45 0.8 RG 18 w 270 250 m 260 400 420 300 310 560 c S
        0.32 0.15 0.07 RG 6 w 100 300 m 354 464 l 500 498 l S
        0.09 0.07 0.05 RG 4 w 324 433 m 341 461 l 363 447 l 345 419 l h S Q

        """
    page.line("Bridge", y: 459, x: 275, size: 12)
    page.line("The brown path leads uphill.", y: 202, face: .italic)
    return DocumentProof(
        "D08", SyntheticPDF.render([page], title: "A walk to the mill"),
        [
            .gap(
                .graphics,
                [
                    Mark("A walk to the mill", 660), Mark("Cross the stream", 610),
                    Mark("Bridge", 459, x: 275), Mark("The brown path leads uphill.", 202),
                ])
        ])
}
