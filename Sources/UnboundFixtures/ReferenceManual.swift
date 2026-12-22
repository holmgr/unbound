import Foundation

public enum ReferenceManual: String, Sendable {
    case original, inserted, duplicated, deleted

    public static func pdf(_ revision: Self, sentinel: UUID? = nil) -> Data {
        var pages = [introduction]
        if revision == .inserted { pages.append(newChapter) }
        if revision != .deleted { pages.append(readings) }
        if revision == .duplicated { pages.append(readings) }
        pages += [gauge, notebook]
        if let sentinel {
            pages[0].line(sentinel.uuidString, y: 120, size: 10, face: .code)
        }
        for index in pages.indices {
            pages[index].line("THE HARBOR SERIES", y: 750, size: 9, face: .heading)
            pages[index].line("\(index + 1)", y: 40, x: 300, size: 10)
        }
        return SyntheticPDF.render(
            pages, title: sentinel?.uuidString ?? "A Field Guide to Tides", sentinel: sentinel)
    }

    private static var introduction: ProofPage {
        var page = ProofPage()
        page.line("A Field Guide to Tides", y: 674, size: 29, face: .heading)
        page.line("Notes from the east harbor", y: 638, size: 18, face: .italic)
        page.paragraph(
            [
                "At dawn, the water beneath the footbridge is still. By the time the first",
                "ferry leaves, a narrow ribbon of foam has formed along the stone wall.",
                "A small change in height can redraw an entire stretch of shore.",
            ], y: 570)
        page.paragraph(
            [
                "This guide follows a day of observations at a fictional harbor. It pairs a",
                "weather-worn gauge with a pencil, a watch and an ordinary notebook.",
                "All the measurements in these pages are invented.",
            ], y: 476)
        page.line("Before you begin", y: 365, size: 19, face: .heading)
        page.line("1. Find the same mark on the wall for each reading.", y: 321)
        page.line("2. Keep the date, local time and units together.", y: 295)
        page.line("3. Write down any changes in wind or weather.", y: 269)
        return page
    }

    private static var newChapter: ProofPage {
        var page = ProofPage()
        page.line("Choosing a reference point", y: 674, size: 25, face: .heading)
        page.paragraph(
            [
                "A copper nail sits just above the top of the scale. In the revised edition",
                "we measure from this fixed point, even when the path is flooded.",
            ], y: 608)
        return page
    }

    private static var readings: ProofPage {
        var page = ProofPage()
        page.line("Reading the water", y: 674, size: 25, face: .heading)
        page.paragraph(
            [
                "The painted numbers run up the harbor wall. From the bench, the zero",
                "mark is easy to miss. Step back until you can see the whole scale.",
            ], y: 610)
        page.line("A second observation", y: 535, size: 18, face: .heading)
        page.paragraph(
            [
                "Wait until the wash from the ferry has settled. Use the same mark and",
                "record the time again. The space between readings matters.",
            ], y: 497)
        page.line("Compare the two readings before you leave.", y: 446, face: .bold)
        page.paragraph(
            [
                "If the second mark is higher, draw an upward arrow in your notebook.",
                "Keep both values, even if they look nearly identical.",
            ], y: 397)
        page.line("A single observation gives a height. Two begin to tell a story.", y: 312, face: .italic)
        return page
    }

    private static var gauge: ProofPage {
        var page = ProofPage()
        page.line("At the harbor wall", y: 674, size: 25, face: .heading)
        page.paragraph(["Follow the painted scale down to the edge of the water."], y: 610)
        page.content += """
            q 0.18 0.36 0.62 rg 72 310 420 125 re f
            0.98 0.89 0.62 rg 200 310 48 235 re f
            0 0 0 RG 2 w 200 520 m 235 520 l 200 480 m 225 480 l 200 440 m 235 440 l S
            1 1 1 RG 72 435 m 492 435 l S Q

            """
        page.line("Figure 1. The harbor gauge", y: 276, size: 13, face: .italic)
        return page
    }

    private static var notebook: ProofPage {
        var page = ProofPage()
        page.line("Keeping a notebook", y: 674, size: 25, face: .heading)
        page.paragraph(["The station log uses a short command for a new entry."], y: 605)
        page.line("tide --station east", y: 550, size: 13, face: .code)
        page.line("    --time 08:15 --height 1.20", y: 530, size: 13, face: .code)
        page.paragraph(
            [
                "In the evening the path reappears. The next reader will know where",
                "you stood, what you saw and when the tide began to turn.",
            ], y: 445)
        return page
    }
}
