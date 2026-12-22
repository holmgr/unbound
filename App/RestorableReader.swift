import SwiftUI
import UnboundCore
import UnboundRendering

struct RestorableReader: View {
    let store: LibraryStore
    let events: FileEvents
    let windows: ReaderWindows
    let request: UUID?

    // Keep file locations, document identity and all reading state inside
    // the library. macOS only needs the ID of an opted-in window.
    @SceneStorage("reader.window") private var saved: String?

    var body: some View {
        let id = saved.flatMap(UUID.init(uuidString:)) ?? request ?? UUID()
        ReaderScene(
            reader: ReaderWindow(
                session: WindowSession(scope: .ordinary, id: id),
                defaults: .standard, store: store),
            restoration: $saved, windows: windows, events: events, request: request)
    }
}

enum RestorationUpdate: Equatable {
    case preserve, clear
    case remember(UUID)
}

extension ReaderWindow {
    var restorationUpdate: RestorationUpdate {
        guard !session.isLocked, !session.isClosed else { return .preserve }
        guard let reading = display.reading else { return removedDestination ? .clear : .preserve }
        guard reading.document == display.progress.document else { return .clear }
        return display.progress.status == .saved ? .remember(session.id) : .preserve
    }
}
