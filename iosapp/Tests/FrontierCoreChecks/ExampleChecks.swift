import Foundation
import FrontierCore

@MainActor func exampleChecks(_ t: Checks) throws {
    let zone = TimeZone(secondsFromGMT: 8 * 3600)!
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
    func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }
    let november = date(2026, 11, 29)
    try t.expect(ResearchExample.fed.prompt(asOf: november, timeZone: zone).contains("2026年11月29日 至 2027年5月29日"), "未来六个月跨年且不保留过期季度")
    try t.expect(ResearchExample.euPolicy.prompt(asOf: november, timeZone: zone).contains("2025年11月29日 至 2026年11月29日"), "监管示例给出完整回溯区间")
    try t.expect(ResearchExample.fed.prompt(asOf: date(2026, 8, 31), timeZone: zone).contains("2027年2月28日"), "未来区间正确处理月末")
    try t.expect(ResearchExample.euPolicy.prompt(asOf: date(2024, 2, 29), timeZone: zone).contains("2023年2月28日"), "回溯区间正确处理闰日")
    let utcBoundary = ISO8601DateFormatter().date(from: "2026-12-31T18:00:00Z")!
    try t.expect(ResearchExample.glp1.prompt(asOf: utcBoundary, timeZone: zone).contains("2027年1月1日"), "使用设备当地日期而非 UTC")
}
