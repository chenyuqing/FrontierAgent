import Foundation

package enum ConversationReadingPosition {
    /// Select the round crossing the reading line. The lazy stack need only provide
    /// the reply/step currently on screen; its original user row may be off screen.
    package static func anchor(orderedIDs: [UUID], anchorIDs: [UUID], frames: [UUID: CGRect],
                               readingLine: CGFloat, previous: UUID?) -> UUID? {
        let anchors = Set(anchorIDs)
        let measured = orderedIDs.enumerated().compactMap { index, id -> (Int, CGRect)? in
            guard let frame = frames[id], frame.height > 0, frame.minY.isFinite else { return nil }
            return (index, frame)
        }
        let position: Int
        if let crossing = measured.last(where: { $0.1.minY <= readingLine && $0.1.maxY > readingLine }) {
            position = crossing.0
        } else if let next = measured.first(where: { $0.1.minY > readingLine }) {
            // In the gap above a question, keep the preceding round until it reaches the reading line.
            position = next.0 - 1
        } else if let above = measured.last(where: { $0.1.minY <= readingLine }) {
            position = above.0
        } else {
            return previous.flatMap { anchors.contains($0) ? $0 : nil } ?? anchorIDs.first
        }
        return orderedIDs.prefix(max(0, position + 1)).last(where: { anchors.contains($0) }) ?? anchorIDs.first
    }
}
