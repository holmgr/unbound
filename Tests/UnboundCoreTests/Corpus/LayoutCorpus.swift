import Testing
import UnboundCore

@testable import UnboundFixtures

@Test @MainActor
func complexLayoutCorpus() async throws {
    try await verifyDocuments([columns(), inventory(), formula(), spine(), itinerary()])
}

private func columns() -> DocumentProof {
    var page = ProofPage()
    page.line("On the platform", y: 680, size: 25, face: .heading)
    page.line("Trains left at eight and ten.", y: 609)
    page.line("We packed the night before.", y: 586)
    page.line("Neither departure suited us.", y: 563)
    page.line("At eleven the fog lifted.", y: 609, x: 312)
    page.line("A slow tram made its way", y: 586, x: 312)
    page.line("through the empty square.", y: 563, x: 312)
    return DocumentProof(
        "D11", SyntheticPDF.render([page], title: "Two columns"),
        [
            .gap(.complexLayout, [Mark("On the platform", 680)])
        ])
}

private func inventory() -> DocumentProof {
    var page = ProofPage()
    page.line("Seed inventory", y: 682, size: 23, face: .heading)
    for (row, fields) in [["Variety", "Packets", "Seeds"], ["Oak", "4", "12"], ["Willow", "2", "62"]]
        .enumerated()
    {
        for (index, field) in fields.enumerated() {
            page.line(field, y: 590 - row * 32, x: 72 + 137 * index)
        }
    }
    page.line("Counts were taken in October.", y: 387)
    return DocumentProof(
        "D12", SyntheticPDF.render([page], title: "Seed inventory"),
        [
            .gap(.complexLayout, [Mark("Seed inventory", 682), Mark("Counts were taken in October.", 387)])
        ])
}

private func formula() -> DocumentProof {
    var page = ProofPage()
    page.line("The area of a square", y: 682, size: 25, face: .heading)
    page.line("The exponent refers to both dimensions.", y: 620)
    page.line("A = s", y: 516, x: 203, size: 22, face: .italic)
    page.line("2", y: 528, x: 249, size: 12)
    page.line("Use the same unit on both sides.", y: 424)
    return DocumentProof(
        "D13", SyntheticPDF.render([page], title: "Area"),
        [
            .gap(.complexLayout, [Mark("The area of a square", 682), Mark("Use the same unit", 424)])
        ])
}

private func spine() -> DocumentProof {
    var page = ProofPage()
    page.line("The binding", y: 688, size: 28, face: .heading)
    page.line("The spine title reads from the bottom.", y: 602)
    page.content += "BT /F2 18 Tf 0 1 -1 0 366 210 Tm (Folding a sheet) Tj ET\n"
    return DocumentProof(
        "D14", SyntheticPDF.render([page], title: "Binding"),
        [
            .gap(.complexLayout, [Mark("The binding", 688), Mark("The spine title", 602)])
        ])
}

private func itinerary() -> DocumentProof {
    var page = ProofPage()
    page.line("The evening return", y: 644, size: 24, face: .heading)
    page.line("Visit these places in order.", y: 588)
    for (index, label) in ["The water tower", "The northern gate", "The lantern room"].enumerated() {
        page.content += "BT /F1 14 Tf 72 \(511-index*30) Td (\\225 \(label)) Tj ET\n"
    }
    return DocumentProof(
        "D15", SyntheticPDF.render([page], title: "The evening return"),
        [
            .text([
                Mark("The evening return", 644, kind: .title), Mark("Visit these places", 588),
                Mark("• The water tower", 511, kind: .listItem),
                Mark("• The northern gate", 481, kind: .listItem),
                Mark("• The lantern room", 451, kind: .listItem),
            ])
        ])
}
