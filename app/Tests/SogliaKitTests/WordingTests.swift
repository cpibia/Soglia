import Foundation
import SogliaKit
import Testing

@Suite("Wording")
struct WordingTests {
    @Test(arguments: [
        (50, "al", "al 50%"),
        (80, "al", "all'80%"),
        (86, "al", "all'86%"),
        (8, "il", "l'8%"),
        (11, "del", "dell'11%"),
        (1, "al", "all'1%"),
        (18, "al", "al 18%"),
        (100, "al", "al 100%"),
    ])
    func elidesTheArticleBeforeVowelNumbers(value: Int, preposition: String, expected: String) {
        #expect(Wording.percent(value, after: preposition) == expected)
    }
}

@Suite("Last cycle")
struct LastCycleTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }

    private static func snapshot(_ day: String, _ cycles: Int) -> HealthSnapshot {
        HealthSnapshot(day: day, cycleCount: cycles, nominalCapacity: 4000, designCapacity: 4500)
    }

    @Test func findsTheFirstDayOfTheCurrentCount() {
        let history = [Self.snapshot("2026-11-24", 216), Self.snapshot("2026-11-25", 217), Self.snapshot("2026-11-26", 218), Self.snapshot("2026-11-27", 218)]
        #expect(history.lastCycleDay == "2026-11-26")
    }

    @Test func isUnknownWhenTheCountNeverChanged() {
        let history = [Self.snapshot("2026-11-25", 218), Self.snapshot("2026-11-26", 218)]
        #expect(history.lastCycleDay == nil)
        #expect([HealthSnapshot]().lastCycleDay == nil)
    }

    @Test(arguments: [
        ("2026-11-29", "Ultimo ciclo 29 nov · oggi"),
        ("2026-11-28", "Ultimo ciclo 28 nov · ieri"),
        ("2026-11-26", "Ultimo ciclo 26 nov · 3 giorni fa"),
    ])
    func describesTheDay(day: String, expected: String) {
        let now = Self.calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15))!
        #expect(Wording.lastCycle(day: day, now: now, calendar: Self.calendar) == expected)
    }

    @Test func describesAnUnchangedCount() {
        #expect(Wording.noCycleSince(day: "2026-11-28", calendar: Self.calendar) == "Nessun ciclo dal 28 nov")
    }
}
