import Foundation

/// History deduplicates content, but “last N copies” counts events. Only the
/// current session participates. Never fill a gap with an older history row.
struct CopyTrail {
    private struct Event {
        let id: UUID
        let hash: String
    }
    private var events: [Event] = []

    mutating func record(_ item: ClipItem) {
        events.append(Event(id: item.id, hash: item.hash))
        if events.count > 9 { events.removeFirst() }
    }

    mutating func reset() { events.removeAll() }

    mutating func reconcile(_ items: [ClipItem]) {
        if let gap = events.lastIndex(where: { event in
            !items.contains { $0.id == event.id && $0.hash == event.hash }
        }) {
            events.removeFirst(gap + 1)
        }
    }

    func last(_ count: Int, in items: [ClipItem]) -> [ClipItem]? {
        guard count > 0, count <= events.count else { return nil }
        let resolved = events.suffix(count).compactMap { event in
            items.first { $0.id == event.id && $0.hash == event.hash }
        }
        return resolved.count == count ? resolved : nil
    }
}
