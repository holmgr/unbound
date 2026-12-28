import AppKit
import Testing
import UnboundCore
import UnboundRendering

@Test(.hostedScene) @MainActor
func ordinarySceneCollectionLayoutInBothDirectionsAndIncreasedContrast() async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        for rtl in [false, true] {
            let style = rtl ? "rtl" : "increased"
            let scene = OrdinaryScene(
                dark: dark, width: 480, height: 420, client: fixture.client, increased: !rtl,
                rightToLeft: rtl)
            defer { scene.close() }
            for (width, height) in [(480, 420), (880, 720)] {
                let size = NSSize(width: width, height: height)
                scene.window.setContentSize(size)
                try await scene.settle { scene.view.bounds.size == size }
                try await scene.waitForRecentCovers()
                try scene.checkVisibleButtons([
                    "welcome.open", "welcome.link", "resume.all", "resume.link.0",
                    "resume.file.1", "resume.link.2", "resume.link.3",
                ])
                let resume = try scene.snapshot("continue-\(style)-\(width)")
                for id in ["resume.title", "resume.all"] {
                    let frame = try #require(scene.element(id)?.accessibilityFrame?())
                    try scene.checkInk(in: frame, against: resume, excludingLeading: 0, trailing: 0)
                }
                scene.reader.showLibrary()
                try await scene.settle {
                    scene.libraryValue("library.pinned.0")?.contains("Page 412 of 700") == true
                        && scene.libraryValue("library.link.0")?.contains("Page 3 of 4") == true
                }
                if width == 880 { try await scene.waitForLibraryCollection() }
                try scene.checkLibraryControls()
                let library = try scene.snapshot("library-\(style)-\(width)")
                let available = scene.window.convertToScreen(scene.view.convert(scene.view.bounds, to: nil))
                let search = try #require(scene.element("library.search")?.accessibilityFrame?())
                // Exclude the magnifier, cancel button and native bezel.
                try scene.checkInk(
                    in: search.insetBy(dx: 0, dy: 5), against: library, excludingLeading: 30,
                    trailing: 30, minimum: rtl ? 4.5 : 9)
                for id in ["library.title", "library.results", "library.filter.linked"] {
                    let frame = try #require(scene.element(id)?.accessibilityFrame?())
                    #expect(available.contains(frame))
                    try scene.checkInk(in: frame, against: library, excludingLeading: 0, trailing: 0)
                }
                let leading = try #require(scene.element("library.filter.all")?.accessibilityFrame?())
                let other = try #require(scene.element("library.sort")?.accessibilityFrame?())
                #expect(rtl ? leading.midX > other.midX : leading.midX < other.midX)
                for id in ["library.pinned.0", "library.open.0", "library.pinned.1", "library.link.0"] {
                    let button = try #require(scene.libraryRow(id)?.accessibilityFrame?())
                    let action = id == "library.open.0" ? "library.forget.0" : id + ".manage"
                    let manage = try #require(scene.libraryRow(action)?.accessibilityFrame?())
                    #expect(available.contains(button) && available.contains(manage))
                    #expect(rtl ? button.minX >= manage.maxX : button.maxX <= manage.minX)
                    #expect(manage.width >= 22 && manage.height >= 22)
                    let margin = button.width - 126
                    try scene.checkInk(
                        in: button, against: library, excludingLeading: rtl ? 0 : margin,
                        trailing: rtl ? margin : 0, minimum: rtl ? 4.5 : 9)
                }
                try #require(scene.element("library.done")?.accessibilityPerformPress?() == true)
                try await scene.settle { scene.element("resume.all") != nil }
            }
            #expect(fixture.server.requests.count == 4)
        }
    }
}

@Test(.hostedScene) @MainActor
func ordinarySceneLibraryShowsTheAuthorizedScanWithoutInventingASection() async throws {
    let fixture = try await PublisherScene.libraryCollection()
    defer { fixture.close() }
    for dark in [false, true] {
        let scene = OrdinaryScene(dark: dark, width: 880, height: 720, client: fixture.client)
        defer { scene.close() }
        try await scene.waitForRecentCovers()
        let reader = scene.reader
        let scan = try #require(reader.localItems.first { $0.name == "Pier Log.pdf" })
        #expect(scan.position?.page == 2 && scan.position?.section == nil)
        await reader.reopenLocal(scan.id).value
        #expect(reader.display.reading?.anchor.page == 1 && reader.display.reading?.mode == .original)
        reader.showLibrary()
        try await scene.waitForLibraryCollection()
        try await scene.settle { scene.libraryValue("library.open.1")?.contains("Page 2 of 2") == true }
        let status = try #require(scene.libraryValue("library.open.1"))
        #expect(!status.contains("%") && !status.localizedCaseInsensitiveContains("complete"))
        #expect(scene.libraryValue("library.open.0")?.contains(" of ") == false)
        try scene.snapshot("library-scan-880")
        #expect(fixture.server.requests.count == 4)
    }
}
