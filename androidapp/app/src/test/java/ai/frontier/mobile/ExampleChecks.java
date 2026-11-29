package ai.frontier.mobile;

import java.time.LocalDate;

final class ExampleChecks {
    static int run() {
        LocalDate today=LocalDate.of(2026,11,29);
        check(ResearchExample.FED.prompt(today).contains("2026年11月29日 至 2027年5月29日"), "future period crosses year");
        check(ResearchExample.EU_POLICY.prompt(today).contains("2025年11月29日 至 2026年11月29日"), "explicit past period");
        check(ResearchExample.FED.prompt(LocalDate.of(2026,8,31)).contains("2027年2月28日"), "month end");
        check(ResearchExample.EU_POLICY.prompt(LocalDate.of(2024,2,29)).contains("2023年2月28日"), "leap day");
        return 4;
    }
    private static void check(boolean value,String message) { if(!value)throw new AssertionError(message); }
}
