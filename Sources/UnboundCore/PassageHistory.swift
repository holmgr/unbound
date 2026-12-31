import Foundation

public enum HistoryDirection: Sendable {
    case back, forward
}

/// Only coordinates in one installed opening. The active passage belongs
/// to the viewport, so a return includes scrolling since the last jump.
struct PassageHistory {
    struct Entry {
        let position: SourcePosition
        // At offset zero a match can be far below the top of the page.
        // SearchHit holds only range and opening metadata, never text.
        let match: SearchHit?

        init(_ position: SourcePosition, match: SearchHit? = nil) {
            self.position = position
            self.match = match?.position == position ? match : nil
        }

        func sameDestination(as other: Entry) -> Bool {
            position == other.position && (position.offset != 0 || (match == nil) == (other.match == nil))
        }
    }

    private var past: [Entry] = []
    private var future: [Entry] = []
    private var excursion: UUID?

    func destination(_ direction: HistoryDirection, from current: Entry) -> Entry? {
        // Scrolling can put the reader back on the top entry.
        (direction == .back ? past : future).last { !$0.sameDestination(as: current) }
    }

    mutating func record(from origin: Entry?, to target: Entry, find: UUID? = nil) {
        guard let origin, !origin.sameDestination(as: target) else { return }
        future.removeAll()
        if find == nil || excursion != find {
            if past.last?.sameDestination(as: origin) == true { past.removeLast() }
            past.append(origin)
            if past.count > 100 { past.removeFirst() }
        }
        excursion = find
    }

    mutating func traverse(_ direction: HistoryDirection, from current: Entry) -> Entry? {
        guard let target = destination(direction, from: current) else { return nil }
        excursion = nil
        switch direction {
        case .back:
            while past.last?.sameDestination(as: current) == true { past.removeLast() }
            past.removeLast()
            future.append(current)
        case .forward:
            while future.last?.sameDestination(as: current) == true { future.removeLast() }
            future.removeLast()
            past.append(current)
        }
        return target
    }
}
