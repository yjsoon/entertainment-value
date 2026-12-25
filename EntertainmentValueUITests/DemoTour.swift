import XCTest

/// A scripted walk through the app for the recorded demo video. It runs on
/// sample data in memory and never fails on a missing element, so the video
/// always gets made.
@MainActor
final class DemoTour: XCTestCase {
    private var app: XCUIApplication!

    func testTour() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-inMemoryStore", "-demoData"]
        app.launch()
        // The workflow trims the video to start here.
        print("DEMO_START \(Date().timeIntervalSince1970)")
        pause(3)

        // The Log: tap covers to log them once. Two episodes of Andor, 5%
        // more of Piranesi, and a session of Hades II.
        tap(element("quick.Andor"))
        pause(1)
        tap(element("quick.Andor"))
        pause(1.5)
        tap(element("quick.Piranesi"))
        pause(1.5)
        tap(element("quick.Hades II"))
        pause(2)

        // Hold a cover for more: a third episode, then how long a game lasted.
        hold(element("quick.Andor"))
        pause(1.5)
        tap(element("hold.plus"))
        pause(1.5)
        tap(element("hold.done"))
        pause(1.5)
        hold(element("quick.Hades II"))
        pause(1.5)
        tap(element("hold.session.120"))
        pause(1.5)
        tap(element("hold.done"))
        pause(1.5)

        // Watch a film, rate it on the dial and leave a note.
        tap(element("quick.Sinners"))
        pause(1.5)
        let dial = app.descendants(matching: .any)["ratingDial"]
        if dial.waitForExistence(timeout: 4) {
            let start = dial.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.95))
            let end = dial.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.25))
            start.press(forDuration: 0.15, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.6)
        }
        pause(1)
        let note = app.descendants(matching: .any)["noteField"]
        if note.waitForExistence(timeout: 3) {
            note.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
            app.typeText("Loud, joyful, and that juke joint scene.")
        }
        pause(1)
        tap(app.buttons["Save"])
        pause(2.5)
        relaunchIfNeeded()

        // The first day logged on something nobody has placed asks where
        // it's from. Netflix was only a guess.
        pause(1.5)
        tap(element("source.Netflix"))
        pause(2)

        // The edit screen for a book, from today's covers in the feed. Each
        // day shows how long it took, "~" for a guess; tap one to set it.
        tap(element("thumb.Piranesi"))
        pause(2.5)
        app.swipeUp()
        pause(2)
        tap(element("historyDay"))
        pause(2)
        let stepper = app.steppers["timeStepper"].firstMatch
        if stepper.waitForExistence(timeout: 3) {
            for _ in 0..<3 {
                stepper.buttons.element(boundBy: 1).tap()
                pause(0.6)
            }
        }
        pause(1)
        tap(element("ratingSave"))
        pause(2)
        app.swipeDown()
        pause(1)
        tap(app.buttons["Cancel"])
        pause(1.5)

        // Down the feed, then fill in an earlier day.
        app.swipeUp()
        pause(2.5)
        let change = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'change.'")).firstMatch
        if !change.waitForExistence(timeout: 2) {
            // On the 1st, the earlier days are in last month.
            tap(app.buttons["Month"].firstMatch)
            pause(1)
            tap(app.buttons[previousMonthTitle].firstMatch)
            pause(1.5)
        }
        tap(change)
        pause(2)
        tap(element("fill.Saga, Vol. 1"))
        pause(2)
        tap(app.buttons["Done"].firstMatch)
        pause(1.5)
        app.swipeDown()
        pause(1)

        // The month's recap, from the month card.
        tap(element("monthCard"))
        pause(3)
        app.swipeUp()
        pause(2.5)
        app.swipeUp()
        pause(2.5)
        app.swipeDown()
        app.swipeDown()
        pause(1)
        tap(element("recap.done"))
        pause(1.5)

        // Value: what each service cost per hour this month, and the hours
        // linked to nothing, which can be sorted out from here.
        tap(tab("Value"))
        pause(4)
        app.swipeUp()
        pause(2.5)
        tap(element("unlinkedLine"))
        pause(2)
        tap(element("unlinked.The Bee Sting"))
        pause(2)
        tap(element("source.library"))
        pause(2)
        tap(app.buttons["Done"].firstMatch)
        pause(1.5)
        app.swipeDown()
        pause(1)

        // Library: the shelf.
        tap(tab("Library"))
        pause(3)
        app.swipeUp()
        pause(2)
        app.swipeDown()
        pause(1)

        // Add anything.
        tap(app.buttons["Add something"].firstMatch)
        pause(1.5)
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 3) {
            search.tap()
            search.typeText("Klara and the Sun")
        }
        pause(5)
        tap(app.buttons["Close"])
        pause(1)

        tap(tab("Log"))
        pause(3)
    }

    /// "November", or "December 2026" across a new year, as the month menu
    /// writes it.
    private var previousMonthTitle: String {
        let calendar = Calendar.current
        let now = Date()
        let last = calendar.date(byAdding: .month, value: -1, to: now) ?? now
        let sameYear = calendar.component(.year, from: last) == calendar.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "MMMM" : "MMMMyyyy")
        return formatter.string(from: last)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tab(_ name: String) -> XCUIElement {
        let bar = app.tabBars.buttons[name]
        return bar.exists ? bar : app.buttons[name].firstMatch
    }

    private func relaunchIfNeeded() {
        if app.state != .runningForeground {
            print("DEMO_APP_DIED state=\(app.state.rawValue)")
            app.launch()
            pause(2)
        }
    }

    private func tap(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 5) {
            element.tap()
        } else {
            XCTContext.runActivity(named: "Missing element: \(element)") { _ in }
        }
    }

    private func hold(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 5) {
            element.press(forDuration: 0.9)
        } else {
            XCTContext.runActivity(named: "Missing element: \(element)") { _ in }
        }
    }

    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }
}
