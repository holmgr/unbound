import CoreGraphics
import Foundation
import PDFKit
import Testing
import UnboundCore

@testable import UnboundFixtures

/// Reserved evaluation families. Freeze the inputs and labels together before extraction.
enum ReservedDocuments {
    static func make() throws -> [DocumentProof] {
        [try menu(), lighthouse(), archive(), try quilting(), ticket()]
    }

    private static func menu() throws -> DocumentProof {
        let pdf = try QuartzPages.render(count: 1) { context, _ in
            QuartzPages.draw("Café Lumière", on: context, x: 95, y: 676, font: "Helvetica-Bold", size: 23)
            QuartzPages.draw(
                "At a corner table, Inès drew a triangle in the spilled sugar.",
                on: context, x: 95, y: 608, font: "Helvetica", size: 13)
            QuartzPages.draw(
                "Her coffee was cold. Across the road a baker set out the first",
                on: context, x: 95, y: 588, font: "Helvetica", size: 13)
            QuartzPages.draw(
                "loaves of the morning. It was 06:35.",
                on: context, x: 95, y: 568, font: "Helvetica", size: 13)
            QuartzPages.draw(
                "She wrote the time on a paper napkin and tucked it away.",
                on: context, x: 95, y: 512, font: "Helvetica", size: 13)
        }
        return DocumentProof(
            "H01", pdf,
            [
                .text([
                    Mark("Café Lumière", 676, kind: .title, x: 95),
                    Mark("At a corner table, Inès", 608, x: 95),
                    Mark("Her coffee was cold.", 588, x: 95), Mark("It was 06:35.", 568, x: 95),
                    Mark("She wrote the time", 512, x: 95),
                ])
            ],
            text: """
                Café Lumière
                At a corner table, Inès drew a triangle in the spilled sugar. Her coffee was cold.
                Across the road a baker set out the first loaves of the morning. It was 06:35.
                She wrote the time on a paper napkin and tucked it away.
                """)
    }

    private static func lighthouse() -> DocumentProof {
        var before = ProofPage()
        before.line("Under the stairs", y: 633, size: 29, face: .heading)
        before.paragraph(
            [
                "Every keeper had left a note under the third stair. The oldest",
                "was a pencil sketch of a cat. The newest was a train ticket.",
            ], y: 539)
        before.line("It was still valid.", y: 440, face: .italic)
        var after = ProofPage()
        after.line("One week later", y: 651, size: 29, face: .heading)
        after.paragraph(
            [
                "The cat returned. We gave her a name and a blue-and-white dish.",
                "She chose to sleep on the landing, directly in front of the clock.",
            ], y: 574)
        after.line("That night we all slept through the chimes.", y: 461)
        return DocumentProof(
            "H02", SyntheticPDF.render([before, after], title: "Keeper notes"),
            [
                .text([
                    Mark("Under the stairs", 633, kind: .title), Mark("Every keeper had left", 539),
                    Mark("It was still valid.", 440),
                ]),
                .text([
                    Mark("One week later", 651, kind: .title), Mark("The cat returned.", 574),
                    Mark("That night we all slept", 461),
                ]),
            ],
            text: """
                Under the stairs
                Every keeper had left a note under the third stair. The oldest was a pencil sketch of a cat.
                The newest was a train ticket. It was still valid.
                One week later
                The cat returned. We gave her a name and a blue-and-white dish. She chose to sleep
                on the landing, directly in front of the clock. That night we all slept through the chimes.
                """)
    }

    private static func archive() -> DocumentProof {
        var page = ProofPage()
        page.line("Shelf cards", y: 635, size: 24, face: .heading)
        page.line("Each shelf has its own two-letter code.", y: 526)
        page.line("Example", y: 474, size: 17, face: .heading)
        page.line("shelf: NW", y: 420, x: 106, size: 13, face: .code)
        page.line("  row: 03", y: 402, x: 106, size: 13, face: .code)
        page.line("  card: 017", y: 384, x: 106, size: 13, face: .code)
        page.line("Keep the leading zeros when sorting.", y: 318)
        return DocumentProof(
            "H03", SyntheticPDF.render([page], title: "Shelf cards"),
            [
                .text([
                    Mark("Shelf cards", 635, kind: .title), Mark("Each shelf has", 526),
                    Mark("Example", 474, kind: .heading),
                    Mark("shelf: NW\n  row: 03\n  card: 017", 420, kind: .code, x: 106),
                    Mark("Keep the leading zeros", 318),
                ])
            ])
    }

    private static func quilting() throws -> DocumentProof {
        let pdf = try QuartzPages.render(count: 2) { context, index in
            if index == 0 {
                QuartzPages.draw("Joining four squares", on: context, y: 640, size: 24)
                QuartzPages.draw(
                    "Start at the blue corner. Alternate colors as you sew.", on: context, y: 572)
                QuartzPages.draw("Turn the finished piece over and press the seams.", on: context, y: 507)
            } else {
                for j in 0..<4 {
                    let blue = j == 0 || j == 3
                    context.setFillColor(red: blue ? 0.1 : 0.8, green: 0.45, blue: blue ? 0.7 : 0.1, alpha: 1)
                    context.fill(
                        CGRect(x: 128 + (j % 2) * 145, y: 300 + (j / 2) * 145, width: 145, height: 145))
                }
                QuartzPages.draw("The two blue corners touch at the center.", on: context, y: 250)
            }
        }
        return DocumentProof(
            "H04", pdf,
            [
                .text([
                    Mark("Joining four squares", 640), Mark("Start at the blue corner.", 572),
                    Mark("Turn the finished piece", 507),
                ]),
                .gap(.graphics, [Mark("The two blue corners", 250)]),
            ])
    }

    private static func ticket() -> DocumentProof {
        var page = ProofPage()
        page.line("Checked baggage", y: 623, size: 26, face: .heading)
        page.line("Retain the perforated stub.", y: 565, face: .italic)
        page.content += "BT /F3 15 Tf 0 -1 1 0 488 520 Tm (LUGGAGE 073-29) Tj ET\n"
        page.line("Claim before the last bus.", y: 210)
        return DocumentProof(
            "H05", SyntheticPDF.render([page], title: "Checked baggage"),
            [
                .gap(
                    .complexLayout,
                    [
                        Mark("Checked baggage", 623), Mark("Retain the perforated stub.", 565),
                        Mark("Claim before the last bus.", 210),
                    ])
            ])
    }
}

@Test @MainActor
func reservedCorpusIsCompleteAndSeparate() throws {
    let inputs = try ReservedDocuments.make()
    #expect(inputs.map(\.code) == ["H01", "H02", "H03", "H04", "H05"])
    #expect(inputs.count * 5 >= 19 + inputs.count)
    for input in inputs {
        #expect(PDFDocument(data: input.data)?.pageCount == input.pages.count)
    }
}
