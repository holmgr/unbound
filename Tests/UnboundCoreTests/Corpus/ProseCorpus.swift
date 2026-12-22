import Foundation
import Testing
import UnboundCore

@testable import UnboundFixtures

@Test @MainActor
func proseCorpus() async throws {
    try await verifyDocuments([archiveLetter(), glass(), floatingGarden(), nightTrain(), ledger()])
}

private func archiveLetter() -> DocumentProof {
    var page = ProofPage()
    page.line("17 September", y: 680, x: 398, size: 12, face: .italic)
    page.line("Dear Nora,", y: 618)
    page.paragraph(
        [
            "A parcel came for you this morning. It was tied with blue string and",
            "smelled faintly of cloves. The postmark was too pale to read.",
        ], y: 570)
    page.paragraph(
        [
            "I left it on the third shelf, between the atlas and the red box.",
            "If you arrive after six, I will be in the garden.",
        ], y: 500)
    page.line("With love,", y: 406, face: .italic)
    page.line("Ada", y: 379, face: .italic)
    return DocumentProof(
        "D01", SyntheticPDF.render([page], title: "A letter"),
        [
            .text([
                Mark("17 September", 680, x: 398), Mark("Dear Nora,", 618),
                Mark("A parcel came for you this morning.", 570), Mark("I left it on the third shelf", 500),
                Mark("With love,", 406), Mark("Ada", 379),
            ])
        ],
        text: """
            17 September
            Dear Nora,
            A parcel came for you this morning. It was tied with blue string and smelled faintly of cloves.
            The postmark was too pale to read.
            I left it on the third shelf, between the atlas and the red box. If you arrive after six,
            I will be in the garden.
            With love,
            Ada
            """)
}

private func glass() -> DocumentProof {
    var first = ProofPage()
    first.line("Glass after rain", y: 680, size: 26, face: .heading)
    first.paragraph(
        [
            "The first drops rolled from the greenhouse roof. The rest waited,",
            "each with a tiny version of the row of houses across the street.",
        ], y: 622)
    var second = ProofPage()
    second.paragraph(
        [
            "By noon the panes were dry. A crooked line of dust traced the path",
            "of a drop that had found its way past the old patch of putty.",
        ], y: 651)
    var pages = [first, second]
    for index in pages.indices {
        pages[index].line("WINDOW STUDIES", y: 755, x: 240, size: 9, face: .heading)
        pages[index].line(String(index + 1), y: 33, x: index == 0 ? 522 : 65, size: 11)
    }
    return DocumentProof(
        "D02", SyntheticPDF.render(pages, title: "Glass after rain"),
        [
            .text([Mark("Glass after rain", 680, kind: .title), Mark("The first drops rolled", 622)]),
            .text([Mark("By noon the panes were dry.", 651), Mark("of a drop that had found", 630)]),
        ],
        text: """
            Glass after rain
            The first drops rolled from the greenhouse roof. The rest waited, each with a tiny version
            of the row of houses across the street.
            By noon the panes were dry. A crooked line of dust traced the path of a drop that had found
            its way past the old patch of putty.
            """)
}

private func floatingGarden() -> DocumentProof {
    var page = ProofPage()
    page.paragraph(
        [
            "The narrow walkways between the floating gardens looked like foot-",
            "paths from above. Their hand-painted signs faced the water.",
        ], y: 602)
    page.paragraph(
        [
            "The harvest took three days. On the fourth, a flat-bottomed boat",
            "arrived carrying a pair of well-worn baskets.",
        ], y: 510)
    return DocumentProof(
        "D03", SyntheticPDF.render([page], title: "Floating gardens"),
        [
            .text([
                Mark("The narrow walkways", 602), Mark("Their hand-painted signs", 581),
                Mark("The harvest took three days.", 510), Mark("well-worn baskets.", 489),
            ])
        ],
        text: """
            The narrow walkways between the floating gardens looked like footpaths from above.
            Their hand-painted signs faced the water. The harvest took three days.
            On the fourth, a flat-bottomed boat arrived carrying a pair of well-worn baskets.
            """, wraps: [9: "foot-paths"])
}

private func nightTrain() -> DocumentProof {
    var page = ProofPage()
    page.line("The last carriage", y: 674, size: 27, face: .heading)
    page.paragraph(
        [
            "At 23:07, Mira folded the timetable and put it in her coat.",
            "The station clock had lost exactly twelve minutes since Tuesday.",
        ], y: 594)
    page.line("\"Is there another train?\" she asked.", y: 499, face: .italic)
    page.paragraph(
        [
            "The porter shook his head. He picked up a small green lamp and",
            "walked her to the very last carriage.",
        ], y: 459)
    return DocumentProof(
        "D04", SyntheticPDF.render([page], title: "The last carriage"),
        [
            .text([
                Mark("The last carriage", 674, kind: .title), Mark("At 23:07,", 594),
                Mark("\"Is there another train?\"", 499), Mark("The porter shook his head.", 459),
            ])
        ],
        text: """
            The last carriage
            At 23:07, Mira folded the timetable and put it in her coat. The station clock had lost
            exactly twelve minutes since Tuesday.
            "Is there another train?" she asked.
            The porter shook his head. He picked up a small green lamp and walked her to the very last carriage.
            """)
}

private func ledger() -> DocumentProof {
    var pages: [ProofPage] = []
    var labels: [PageProof] = []
    var text = ""
    // A long generated journal exercises repeated furniture, digit widths and every page boundary.
    for number in 1...96 {
        var page = ProofPage()
        page.line("THE WORKSHOP JOURNAL", y: 756, size: 9, face: .heading)
        page.line("Entry \(number)", y: 684, size: 24, face: .heading)
        page.paragraph(
            [
                "Today I took out plate \(number) and counted the narrow lines.",
                "There were \(number * 3) on the face and \(number + 6) on the back.",
            ], y: 596)
        page.paragraph(
            [
                "The impression was clearer on the second sheet.",
                "The cloth picked up the last of the ink.",
            ], y: 492)
        page.line(String(number), y: 31, x: 303, size: 10)
        pages.append(page)
        labels.append(
            .text([
                Mark("Entry \(number)", 684, kind: .title),
                Mark("Today I took out plate \(number)", 596), Mark("The cloth picked up", 471),
            ]))
        text += """
            Entry \(number) Today I took out plate \(number) and counted the narrow lines.
            There were \(3 * number) on the face and \(6 + number) on the back.
            The impression was clearer on the second sheet. The cloth picked up the last of the ink.

            """
    }
    return DocumentProof("D05", SyntheticPDF.render(pages, title: "The workshop journal"), labels, text: text)
}
