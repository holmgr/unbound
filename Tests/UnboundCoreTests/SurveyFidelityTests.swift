import PDFKit
import Testing
import UnboundCore

@testable import UnboundFixtures

// Characterizations for issue 12, outside the scored corpus. The observed orders
// and joins are evidence of current limitations, not desired reading behavior.
@MainActor
struct SurveyFidelityTests {
    private func extract(
        _ data: Data, at index: Int = 0, expecting lines: [String]
    ) async throws -> ReadingPage {
        let pdf = try #require(PDFDocument(data: data))
        let page = try #require(pdf.page(at: index))
        let raw = try #require(page.string)
        #expect(raw == lines.joined(separator: "\n"))

        let owner = WindowSession(scope: .ordinary)
        defer { owner.close() }
        let source = try SourcePDF(data: data, permit: owner.permit())
        let positioned = try await source.page(at: index)
        #expect(positioned.lines.map(\.text) == lines)
        let reading = try await source.readingPage(at: index)
        let flow = ReadingFlow(pages: [reading])
        for line in positioned.lines {
            let start = SourcePosition(page: index, offset: line.range.location)
            let offset = try #require(flow.offset(for: start))
            #expect(flow.position(at: offset) == start)
            #expect((flow.text as NSString).substring(from: offset).hasPrefix(line.text))
        }
        return reading
    }

    @Test func sideInstructionFollowsTheNextHeadingInPDFKit() async throws {
        var page = ProofPage()
        page.line("Open the inlet.", y: 680)
        page.line("Before draining, stop the pump.", y: 655, x: 330, size: 11)
        page.line("Drain the tank", y: 615, size: 19, face: .heading)

        // The instruction precedes the heading both on paper and in the content stream.
        let order = ["Open the inlet.", "Drain the tank", "Before draining, stop the pump."]
        let reading = try await extract(SyntheticPDF.render([page]), expecting: order)
        try #require(reading.blocks.map(\.text) == order)
        let heading = try #require(reading.blocks[1].fragments.first)
        let instruction = try #require(reading.blocks[2].fragments.first)
        #expect(instruction.bounds.minY > heading.bounds.maxY)
        #expect(reading.warning == .complexLayout)
    }

    @Test func identicalRowsLoseLabelValuePairsInColumnOrder() async throws {
        // Only the drawing order differs. The two values belong to the labels on their left.
        func table(byRow: Bool) -> ProofPage {
            var page = ProofPage()
            page.line("Amber", y: 650)
            if byRow { page.line("47 m", y: 650, x: 300) }
            page.line("Indigo", y: 630)
            if !byRow { page.line("47 m", y: 650, x: 300) }
            page.line("18 m", y: 630, x: 300)
            return page
        }
        let data = SyntheticPDF.render([table(byRow: true), table(byRow: false)])
        let rows = try await extract(data, expecting: ["Amber 47 m", "Indigo 18 m"])
        #expect(rows.blocks.map(\.text) == ["Amber 47 m Indigo 18 m"])
        let columns = try await extract(data, at: 1, expecting: ["Amber", "Indigo", "47 m", "18 m"])
        #expect(columns.blocks.map(\.text) == ["Amber Indigo", "47 m 18 m"])
        #expect(columns.warning == .complexLayout)
        let prompt = try #require(ReadingFlow(pages: [columns]).items.first)
        #expect(prompt.warning == .complexLayout && prompt.page == 1)
    }

    @Test func identicalScanPixelsCanYieldConflictingQuantities() async throws {
        func canvas() throws -> CGContext {
            let surface = try #require(
                CGContext(
                    data: nil, width: 400, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            surface.setFillColor(gray: 1, alpha: 1)
            surface.fill(CGRect(x: 0, y: 0, width: 400, height: 80))
            surface.setFillColor(gray: 0, alpha: 1)
            return surface
        }

        // Simulate an existing transcription layer. No recognition runs in this test.
        let bitmap = try canvas()
        QuartzPages.draw("Cut 7 1/2 cm", on: bitmap, x: 20, y: 25, size: 30)
        let image = try #require(bitmap.makeImage())
        let layers = ["Cut 7 1/2 cm", "Cut T cm"]
        let data = try QuartzPages.render(count: layers.count) { context, index in
            context.draw(image, in: CGRect(x: 72, y: 500, width: 400, height: 80))
            context.setTextDrawingMode(.invisible)
            QuartzPages.draw(layers[index], on: context, x: 92, y: 525, size: 30)
        }

        let pdf = try #require(PDFDocument(data: data))
        func pixels(_ index: Int) throws -> Data {
            let page = try #require(pdf.page(at: index)?.pageRef)
            let surface = try canvas()
            surface.translateBy(x: -72, y: -500)
            surface.drawPDFPage(page)
            return try Data(bytes: #require(surface.data), count: surface.bytesPerRow * surface.height)
        }
        let ink = try pixels(0)
        #expect(ink.contains { $0 < 128 })
        #expect(try pixels(1) == ink)
        for (index, layer) in layers.enumerated() {
            let reading = try await extract(data, at: index, expecting: [layer])
            #expect(reading.blocks.map(\.text) == [layer])
            #expect(reading.warning == .graphics)
        }
    }

    @Test func codeAndExerciseBoundariesDisappearDuringParagraphAssembly() async throws {
        let lines = ["> add(3, 5)", "8", "Try subtracting instead."]
        func lesson(face: ProofPage.Face) -> ProofPage {
            var page = ProofPage()
            // The frame ends between the output and the next exercise.
            page.content += "66 649 240 47 re S\n"
            page.line(lines[0], y: 680, face: face)
            page.line(lines[1], y: 659, face: face)
            page.line(lines[2], y: 638)
            return page
        }
        let data = SyntheticPDF.render([lesson(face: .code), lesson(face: .serif)])
        let fixed = try await extract(data, expecting: lines)
        #expect(fixed.blocks.map(\.kind) == [.code, .body])
        #expect(fixed.blocks.map(\.text) == ["> add(3, 5)\n8", "Try subtracting instead."])
        let proportional = try await extract(data, at: 1, expecting: lines)
        #expect(proportional.blocks.map(\.kind) == [.body])
        #expect(proportional.blocks.map(\.text) == ["> add(3, 5) 8 Try subtracting instead."])
        #expect(fixed.warning == .graphics && proportional.warning == .graphics)
    }
}
