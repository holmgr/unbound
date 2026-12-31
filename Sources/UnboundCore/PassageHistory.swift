import Foundation

public enum HistoryDirection: Sendable {
    case back, forward
}

/// Only coordinates in one installed opening. The active passage belongs
/// to the viewport, so a return includes scrolling since the last jump.
struct PassageHistory {
    private var past: [SourcePosition] = []
    private var future: [SourcePosition] = []
    private var excursion: UUID?

    func destination(_ direction: HistoryDirection, from current: SourcePosition) -> SourcePosition? {
        // Scrolling can put the reader back on the top entry.
        (direction == .back ? past : future).last { $0 != current }
    }

    mutating func record(from origin: SourcePosition?, to target: SourcePosition, find: UUID? = nil) {
        guard let origin, origin != target else { return }
        future.removeAll()
        if find == nil || excursion != find {
            if past.last != origin { past.append(origin) }
            if past.count > 100 { past.removeFirst() }
        }
        excursion = find
    }

    mutating func traverse(_ direction: HistoryDirection, from current: SourcePosition) -> SourcePosition? {
        guard let target = destination(direction, from: current) else { return nil }
        excursion = nil
        switch direction {
        case .back:
            while past.last == current { past.removeLast() }
            past.removeLast()
            future.append(current)
        case .forward:
            while future.last == current { future.removeLast() }
            future.removeLast()
            past.append(current)
        }
        return target
    }
}
