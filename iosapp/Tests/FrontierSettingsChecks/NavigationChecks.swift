import Foundation
import FrontierCore
import FrontierUI

func checkConversationReadingPosition() throws {
    let ids = (0..<8).map { _ in UUID() }
    let questions = [ids[0], ids[3], ids[6]]
    var count = 0
    func check(_ frames: [Int: CGRect], expected: UUID?, previous: UUID? = nil, _ label: String) throws {
        let measured = Dictionary(uniqueKeysWithValues: frames.map { (ids[$0.key], $0.value) })
        let actual = ConversationReadingPosition.anchor(orderedIDs: ids, anchorIDs: questions,
            frames: measured, readingLine: 40, previous: previous)
        guard actual == expected else { throw FAError("导航验证失败：" + label) }; count += 1
    }
    func row(_ top: CGFloat, _ height: CGFloat = 100) -> CGRect { CGRect(x: 0, y: top, width: 300, height: height) }
    try check([0: row(24)], expected: ids[0], "first question")
    try check([1: row(-120, 900)], expected: ids[0], "long reply with recycled question")
    try check([2: row(-150, 300), 3: row(174)], expected: ids[0], "research steps remain in first round")
    try check([2: row(-150, 170), 3: row(44)], expected: ids[0], "gap before next question")
    try check([3: row(40)], expected: ids[3], "next question crosses reading line")
    try check([4: row(-600, 2000)], expected: ids[3], "middle of very long answer")
    try check([5: row(-300, 320), 6: row(44)], expected: ids[3], "gap before third question")
    try check([6: row(30)], expected: ids[6], "scroll forward to third round")
    try check([3: row(-10), 4: row(114)], expected: ids[3], previous: ids[6], "scroll backward changes selected round")
    try check([1: row(-70, 300)], expected: ids[0], previous: ids[3], "scroll backward to first reply")
    try check([6: row(0)], expected: ids[6], previous: ids[0], "jump directly to third question")
    try check([7: row(-300, 900)], expected: ids[6], "latest reply")
    try check([6: row(100)], expected: ids[3], previous: ids[0], "sparse lazy rows choose preceding round")
    try check([:], expected: ids[3], previous: ids[3], "layout gap retains current round")
    try check([:], expected: ids[0], previous: UUID(), "new session discards old selection")
    guard ConversationReadingPosition.anchor(orderedIDs: [], anchorIDs: [], frames: [:], readingLine: 40, previous: ids[0]) == nil else { throw FAError("空会话导航没有清空") }
    count += 1
    print("PASS: \(count) conversation reading-position checks.")
}
