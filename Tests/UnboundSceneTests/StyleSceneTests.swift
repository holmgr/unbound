import AppKit
import PDFKit
import Testing
import UnboundCore
import UnboundFixtures
import UnboundRendering

@Test(.hostedScene) @MainActor
func readerPaletteOverridesSurviveReflowAndDimmingLeavesOriginalBytesAndPageIntact() async throws {
    let scene = OrdinaryScene(dark: true)
    defer { scene.close() }
    let reader = scene.reader
    let bytes = ReferenceManual.pdf(.original)
    let opened = try await reader.session.open(OpenPDF(data: bytes))
    try await reader.display.presentCurrent()
    let hit = try #require(try await reader.session.find("Compare the two readings"))
    try await reader.display.visit(hit)
    try await scene.settle { scene.child(NativeReader.self)?.selectionStart == hit.position }
    let native = try #require(scene.child(NativeReader.self))
    let text = try #require(scene.child(NSTextView.self))
    let selection = text.selectedRange()
    var style = ReaderStyle()
    style.pointSize = 23
    style.measure = 520
    style.face = .sans
    style.lineHeight = 1.8
    for palette in ReaderStyle.Palette.allCases {
        style.palette = palette
        try reader.setStyle(style)
        let canvas = NSColor(readerRGB: palette.colors(system: .dark, increasedContrast: false).canvas)
        try await scene.settle { native.backgroundColor == canvas && text.textContainerInset.width >= 145 }
        #expect(text.selectedRange() == selection)
        #expect(reader.display.reading?.anchor == hit.position)
        #expect(native.selectionStart == hit.position)
        #expect(native.isUsingTextKit2)
    }
    try await reader.display.go(to: 2, mode: .original)
    try await scene.settle { scene.child(OriginalReader.self)?.pageIndex == 2 }
    let original = try #require(scene.child(OriginalReader.self))
    #expect(!original.isDimmed)
    let document = try #require(scene.child(PDFView.self)?.document)
    try reader.setDimming(true)
    try await scene.settle { original.isDimmed }
    #expect(original.pageIndex == 2)
    #expect(scene.child(PDFView.self)?.document === document)
    #expect(try reader.session.originalBytes(for: opened.revision) == bytes)
    try reader.setDimming(false)
    try await scene.settle { !original.isDimmed }
    #expect(reader.problem == nil)
}

@Test(.hostedScene) @MainActor
func manualOriginalScaleSurvivesModeAndRevisionChangesOnlyForTheSameDocument() async throws {
    let scene = OrdinaryScene(dark: false)
    defer { scene.close() }
    let reader = scene.reader
    let bytes = ReferenceManual.pdf(.original)
    let opened = try await reader.session.open(OpenPDF(data: bytes, mode: .original))
    try await reader.display.presentCurrent()
    try await scene.settle { scene.child(PDFView.self)?.document != nil }
    let pdf = try #require(scene.child(PDFView.self))
    pdf.autoScales = false
    pdf.scaleFactor = 2
    try await reader.display.setMode(.reader)
    try await scene.settle { scene.child(PDFView.self) == nil }
    try await reader.display.setMode(.original)
    try await scene.settle { scene.child(PDFView.self)?.document != nil }
    #expect(scene.child(PDFView.self)?.scaleFactor == 2)
    for document in [opened.document, UUID()] {
        try await reader.session.open(OpenPDF(data: bytes, document: document, mode: .original))
        try await reader.display.presentCurrent()
        try await scene.settle { scene.child(PDFView.self)?.document != nil }
        if document == opened.document {
            #expect(scene.child(PDFView.self)?.scaleFactor == 2)
        } else {
            #expect(scene.child(PDFView.self)?.autoScales == true)
        }
    }
}
