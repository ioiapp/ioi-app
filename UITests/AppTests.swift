import XCTest

/// Runs on the in-memory demo backend with a fixed clock; see App/Screens/Demo.swift.
@MainActor
final class AppTests: XCTestCase {
    private var app = XCUIApplication()

    private func launch(_ state: String, _ arguments: [String] = []) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoState", state] + arguments
        app.launch()
    }

    private func see(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        // waitForExistence first looks after a second, even for what is already there.
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 30), "missing \(element)",
                      file: file, line: line)
    }

    private func text(_ label: String) -> XCUIElement { app.staticTexts[label].firstMatch }

    /// For elements that join several lines into one label.
    private func starting(_ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func containing(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    private var eveningSwitch: XCUIElement { app.switches["eveningRecap"].firstMatch }

    private var tonightButton: XCUIElement { app.buttons["Tell me tonight when it's ready"] }

    /// The "•••" on a friend's recap, not the one in the friend list.
    private func more(_ name: String) -> XCUIElement {
        app.buttons.matching(identifier: "recapMore")
            .matching(NSPredicate(format: "label == %@", "Report or block \(name)")).firstMatch
    }

    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons[label].firstMatch, file: file, line: line)
    }

    private func tap(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        // A lazy list builds a row only once it is scrolled near.
        // `while`, not `for ... where`, which asks again on every pass after the answer is yes.
        var swipes = 0
        if !button.exists && !button.waitForExistence(timeout: 5) {
            while swipes < 30 && !button.exists {
                app.swipeUp()
                swipes += 1
            }
        }
        see(button, file: file, line: line)
        // A second for a screen still arriving, or a button about to be enabled.
        let settled = Date.now + 1
        while !(reachable(button) && button.isEnabled) && Date.now < settled {
            RunLoop.current.run(until: .now + 0.1)
        }
        // Large text and long lists push buttons below the fold.
        swipes = 0
        while swipes < 30 && !reachable(button) {
            // A long list can leave it above the screen as well as below.
            if button.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
            swipes += 1
        }
        button.tap()
    }

    /// `isHittable` fails the test, rather than answer no, for a button with no place on the screen yet,
    /// or one still sliding in from beside it.
    private func reachable(_ element: XCUIElement) -> Bool {
        let frame = element.frame
        return frame.width > 0 && frame.height > 0
            && app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) && element.isHittable
    }

    /// A list row, whose label runs on into its detail line.
    private func open(_ row: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch, file: file, line: line)
    }

    /// The friend list is the last thing on Friends, and its rows exist only once they are scrolled near.
    private func scrollToFriendList(file: StaticString = #filePath, line: UInt = #line) {
        let last = app.buttons["Riley, Something to do this week"]
        var swipes = 0
        while swipes < 30 && !(last.exists && reachable(last)) {
            app.swipeUp()
            swipes += 1
        }
        see(last, file: file, line: line)
        // To the very end, so that the rows beside it are there too.
        app.swipeUp()
    }

    private func gone(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForNonExistence(timeout: 30), "still there: \(element)", file: file, line: line)
    }

    private func back() {
        app.navigationBars.buttons.firstMatch.tap()
        see(text("Only on your devices"))
    }

    /// Each wait keeps a tap from landing on the screen before, which also has a Skip button.
    private func skipSelfie() {
        see(text("Selfie for the recap?"))
        tap("Skip")
        tap("Done")
        see(app.buttons["entry"].firstMatch)
        let unfinished = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Finish entry'"))
        XCTAssertFalse(unfinished.firstMatch.exists, "a skipped selfie leaves nothing to finish")
    }

    private func saveContact(_ handle: String) {
        tap("Yes, I did")
        see(text("Did you get their contact?"))
        tap("Yes")
        // The keyboard's Done saves, so there is no button to press.
        type(handle + "\n", into: "contactField")
        skipSelfie()
    }

    /// Its buttons ignore touches for a moment, so that a double tap can't post the day.
    private func skipFilm() {
        app.tap()
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func type(_ value: String, into field: String) {
        let element = app.textFields[field]
        see(element)
        // A step coming in ignores touches for a moment, and typing needs the focus.
        Thread.sleep(forTimeInterval: 0.5)
        element.tap()
        element.typeText(value)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The top of a screen, then what large text pushed below it.
    private func shots(_ name: String) {
        shot(name)
        app.swipeUp()
        shot("\(name)-scrolled")
    }

    /// Waits until a screen that is sliding in has stopped, so a picture isn't taken halfway.
    private func settle(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        see(element, file: file, line: line)
        var last = CGRect.null
        var looks = 0
        while looks < 10 && element.frame != last {
            looks += 1
            last = element.frame
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private func choose(_ menu: String, _ option: String) {
        tap(menu)
        let item = app.buttons[option].firstMatch
        let list = app.collectionViews.firstMatch
        see(list)
        // A long menu only builds the rows in view, and may open at either end.
        var swipe = 0
        while swipe < 16 && !(item.exists && reachable(item)) {
            if swipe < 8 { list.swipeUp(velocity: .slow) } else { list.swipeDown(velocity: .slow) }
            swipe += 1
        }
        item.tap()
    }

    private func enterBirthDate(year: String) {
        choose("birthDay", "5")
        choose("birthMonth", "March")
        choose("birthYear", year)
        tap("Continue")
    }

    // MARK: - PRODUCT "Demo script"

    func testDemoScript() {
        launch("fresh")
        see(text("Nothing yet. What you log lands on this line."))
        shot("today-empty")

        tap("Log an IOI")
        // This one also runs on the smallest phone.
        seeAnswersWithoutScrolling()
        shot("logged")
        tap("Yes, I did")
        settle(text("Did you get their contact?"))
        shot("followup-contact-question")
        tap("Yes")
        see(starting("Stays on this iPhone"))
        type("sam.example", into: "contactField")
        shot("followup-contact")
        app.textFields["contactField"].typeText("\n")
        settle(text("Selfie for the recap?"))
        shot("followup-selfie")
        tap("Take selfie")
        see(text("It's on your day"))
        XCTAssertFalse(tonightButton.exists, "it is too late to ask for tonight's note")
        // The mark lands and the points climb once the screen is in.
        settle(text("It's on your day"))
        shot("followup-done")
        tap("Done")
        see(app.buttons["entry"])
        shot("today")

        tap("Play your day")
        // The film is made from what was just logged.
        see(starting("Recap: 1 IOI, 1 approach, 4 points."))
        shot("recap-playing")
        skipFilm()
        see(app.buttons["Post to friends"])
        shot("recap-end")
        tap("Post to friends")
        see(app.alerts["Posted to friends"])
        tap("OK")
        tap("Unpost")
        see(app.alerts[
            "Friends can't see this day's times now. Someone may have seen them already. Your counts still show."])
        tap("OK")
        XCTAssertFalse(app.buttons["Unpost"].exists)
        tap("Share")
        see(app.buttons["Cancel"])
        shot("recap-exporting")
        tap("Cancel")
        gone(app.buttons["Cancel"])
        tap("Close")

        tap("Board")
        let mine = app.descendants(matching: .any).matching(identifier: "myRow").firstMatch
        see(mine)
        for part in ["1 IOI", "1 approach", "4"] {
            XCTAssertTrue(mine.label.contains(part), "board row \(mine.label) lacks \(part)")
        }
        shot("board-after-log")

        tap("You")
        open("Selfies")
        see(app.images["Your selfie"].firstMatch)
        shot("you-selfies-one")
        back()

        tap("Today")
        tap(app.buttons["entry"].firstMatch)
        tap("Edit contact")
        settle(text("Save it for yourself"))
        shot("contact-edit")
        tap("Save on this iPhone")
        skipSelfie()
        tap(app.buttons["entry"].firstMatch)
        tap("Change approach answer")
        see(text("Did you approach?"))
        tap("Not this time")
        see(app.buttons["Erase contact"])
        shot("contact-erase-confirm")
        tap("Erase contact")
        // No approach, so no selfie is asked.
        see(text("It's on your day"))
        tap("Done")
        see(app.buttons["entry"].firstMatch)

        tap("Add an earlier one")
        tap("Add IOI")
        saveContact("alex.example")
        tap("You")
        open("Saved contacts")
        open("Show contact")
        see(text("alex.example"))
        shot("contacts-one")
        tap("Delete all contacts")
        tap("Delete all")
        see(text("None saved."))
        shot("contacts-deleted")
    }

    // MARK: - Every other screen

    func testOnboarding() {
        launch("signedOut", ["-demoFault", "sessionEnds"])
        see(app.buttons["Set up IOI"])
        shot("onboarding-intro")
        tap("I have an account")
        type("new@example.com", into: "emailField")
        shot("onboarding-email")
        tap("Send code")
        see(app.buttons["Set up a new account"])
        shot("onboarding-code-existing")
        tap("Change email")
        see(app.textFields["emailField"])
        tap("Send code")
        tap("Set up a new account")
        see(text("When were you born?"))
        tap("Back")
        tap("Set up IOI")
        shot("onboarding-birth")
        enterBirthDate(year: "2010")
        settle(text("Before you join"))
        XCTAssertFalse(app.buttons["Continue"].isEnabled, "consent must start unticked")
        shot("onboarding-consent")
        tap("Terms")
        see(app.buttons["Close"])
        shot("onboarding-terms")
        tap("Close")
        tap("agree")
        tap("Continue")
        // The address typed before is still there.
        see(app.textFields["emailField"])
        tap("Send code")
        see(app.textFields["codeField"])
        XCTAssertFalse(app.buttons["Set up a new account"].exists)
        type("000000", into: "codeField")
        tap("Verify")
        see(app.staticTexts["error"])
        shot("onboarding-code-error")
        // The sixth digit verifies by itself.
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "123456", into: "codeField")
        type("newname", into: "nameField")
        shot("onboarding-name")
        // The session has ended by now, so the name can't be saved: back to the start, not stuck.
        tap("Finish setup")
        tap("I have an account")
        tap("Send code")
        type("123456", into: "codeField")
        // The name typed before is still there, so typing it again would double it.
        see(app.textFields["nameField"])
        XCTAssertEqual(app.textFields["nameField"].value as? String, "newname")
        tap("Finish setup")
        see(app.buttons["Log an IOI"])
        tap("Friends")
        see(text("Recaps from friends land here"))
        shot("friends-empty")
        tap("Board")
        see(text("Add a friend to compare weeks."))
        shot("board-alone")
    }

    /// Going back from the terms unticked, then in through "I have an account", must ask again.
    func testConsentCannotBeSkippedByGoingBack() {
        launch("signedOut")
        tap("Set up IOI")
        enterBirthDate(year: "2010")
        see(text("Before you join"))
        tap("Back")
        // The date is still there.
        see(app.buttons["Year, 2010"])
        tap("Back")
        tap("I have an account")
        type("new@example.com", into: "emailField")
        tap("Send code")
        type("123456", into: "codeField")
        see(text("When were you born?"))
        tap("Continue")
        see(text("Before you join"))
        XCTAssertFalse(app.buttons["Continue"].isEnabled)
    }

    /// An account that didn't load must not let the next code through unchecked.
    func testNewCodeIsCheckedAfterAFailedLoad() {
        launch("signedOut", ["-demoFault", "profileFails"])
        tap("I have an account")
        type("new@example.com", into: "emailField")
        tap("Send code")
        type("123456", into: "codeField")
        see(starting("Couldn't load your account."))
        tap("Change email")
        tap("Send code")
        type("000000", into: "codeField")
        see(starting("That code didn't match."))
    }

    func testUnderFourteenIsStopped() {
        launch("signedOut", ["-demoFault", "inviteLink"])
        see(app.buttons["Set up IOI"])
        // The link arrives after 2 s. Signed out, nothing opens and nothing claims to have worked.
        see(starting("You opened an invite."))
        // The link is in by now: a sheet would be up within a moment.
        XCTAssertFalse(text("Add your friend?").waitForExistence(timeout: 2))
        XCTAssertFalse(text("Request sent. If you aren't friends yet, you will be once they accept.").exists)
        shot("invite-link-signed-out")
        tap("Set up IOI")
        enterBirthDate(year: "2020")
        see(text("Not yet."))
        XCTAssertFalse(app.buttons["Continue"].exists)
        shot("onboarding-under-14")
    }

    /// With an entry added since the post, the day can be posted again and still taken back.
    func testUnpostAfterAnotherEntry() {
        launch("friends")
        tap("Log an IOI")
        see(text("IOI logged, just now"))
        tap("Close")
        tap("Play your day")
        see(starting("Recap:"))
        skipFilm()
        see(app.buttons["Post to friends"])
        see(app.buttons["Unpost"])
        tap("Unpost")
        see(app.alerts[
            "Friends can't see this day's times now. Someone may have seen them already. Your counts still show."])
        tap("OK")
        XCTAssertFalse(app.buttons["Unpost"].exists)
    }

    func testRemovingASelfie() {
        launch("fresh")
        tap("Log an IOI")
        tap("Yes, I did")
        see(text("Did you get their contact?"))
        // Skipped for now: Finish on Today comes back to the same question.
        tap("Skip")
        see(text("Selfie for the recap?"))
        tap("Close")
        see(containing("Contact not finished"))
        tap("Finish entry from 21:14")
        see(text("Did you get their contact?"))
        tap("No")
        see(text("Selfie for the recap?"))
        tap("Take selfie")
        see(text("It's on your day"))
        tap("Done")
        tap(app.buttons["entry"].firstMatch)
        see(app.images["Your selfie"])
        tap("Remove selfie")
        shot("selfie-remove-confirm")
        tap("Remove")
        gone(app.images["Your selfie"])
        see(app.buttons["Add selfie"])
        XCTAssertTrue(app.buttons["Delete entry"].exists, "the entry stays")
    }

    func testEntries() {
        launch("friends", ["-demoFault", "reminder"])
        see(app.buttons["entry"].firstMatch)
        shot("today-with-entries")
        seeWithoutScrolling(app.buttons["Log an IOI"], "logging must not need a scroll")
        tap(app.buttons["entry"].firstMatch)
        see(app.buttons["Delete entry"])
        shot("entry-detail")
        tap("Delete entry")
        shot("entry-delete-confirm")
        tap("Delete")

        tap("Add an earlier one")
        see(text("Add an earlier one"))
        shot("backdate")
        // The second tap must not cover the new entry with "Already logged".
        see(app.buttons["Add IOI"])
        app.buttons["Add IOI"].doubleTap()
        settle(text("Did you approach?"))
        XCTAssertFalse(text("Already logged").exists)
        shot("followup-approach")
        tap("Skip")
        see(text("It's on your day"))
        tap("Done")
        see(app.buttons.matching(identifier: "entry")
            .matching(NSPredicate(format: "label CONTAINS 'added late'")).firstMatch)

        tap("Log an IOI")
        open("Undo")
        // Had the undone entry stayed, this would be refused as too soon.
        tap("Log an IOI")
        see(text("IOI logged, just now"))
        tap("Close")
        tap("Log an IOI")
        see(text("Already logged"))
        shot("already-logged")
        tap("OK")

        tap("Friends")
        tap("1 friend request")
        tap("Decline")
        gone(app.buttons["Decline"])
        shot("requests-declined")
        tap("Close")
        gone(app.buttons["1 friend request"])

        // Another entry's reminder is tapped, 3 s after "Yes", with a handle half typed.
        tap("Today")
        tap("Finish entry from 21:14")
        tap("Yes, I did")
        see(text("Did you get their contact?"))
        tap("Yes")
        type("half", into: "contactField")
        Thread.sleep(forTimeInterval: 4)
        XCTAssertEqual(app.textFields["contactField"].value as? String, "half")
    }

    func testFriendsBoardAndYou() {
        launch("friends")
        tap("Friends")
        see(app.buttons["Play Sam's recap"].firstMatch)
        shot("feed")
        tap("Fire")
        tap(more("Sam"))
        see(app.buttons["Block Sam"])
        shot("safety-sheet")
        tap("Cancel")
        tap("Play Sam's recap")
        see(starting("Recap: 1 IOI,"))
        skipFilm()
        see(app.buttons["Close"])
        XCTAssertFalse(app.buttons["Post to friends"].exists, "a friend's recap can't be posted")
        shot("friend-recap")
        tap("Close")
        // Back at the top, so no row is left above the screen.
        tap("Board")
        tap("Friends")
        tap(more("Sam"))
        tap("Report this recap")
        see(app.buttons["Harassment or bullying"])
        shot("report-reasons")
        tap("Harassment or bullying")
        gone(app.buttons["Harassment or bullying"])
        // Nothing asks the two to do something together after that, though Sam is still a friend.
        scrollToFriendList()
        gone(app.buttons["Sam, You both did it this week"])
        XCTAssertFalse(app.buttons["Sam, Something to do this week"].exists)
        tap("Board")
        tap("Friends")
        // Sam's newest recap is now yesterday's.
        tap("Play Sam's recap")
        see(starting("Recap: 3 IOIs,"))
        skipFilm()
        tap("Close")
        // Leaving and coming back starts the list at the top again.
        tap("Board")
        tap("Friends")

        tap("1 friend request")
        see(app.buttons["Accept"])
        shot("requests")
        app.buttons["Accept"].firstMatch.doubleTap()
        gone(app.buttons["Accept"])
        XCTAssertFalse(app.staticTexts["error"].exists, "a second tap must not look like a failure")
        tap("Close")
        // Casey has posted nothing, so this is the friend list's button and the report is about the person.
        tap("Report or block Casey")
        tap("Report Casey")
        tap("Spam")
        gone(app.buttons["Spam"])
        gone(app.buttons["Report or block Casey"])
        shot("person-reported")
        tap("You")
        open("Blocked people")
        see(app.buttons["Unblock Casey"])
        shot("you-blocked-one")
        tap("Unblock Casey")
        see(text("Nobody is blocked."))
        back()

        tap("Friends")
        scrollToFriendList()
        XCTAssertFalse(app.buttons["Report or block Casey"].exists, "unblocking must not restore the friendship")
        tap("Invite")
        see(app.staticTexts["inviteCode"])
        let code = app.staticTexts["inviteCode"].frame
        XCTAssertGreaterThan(code.width, code.height * 1.5, "the code is on one line")
        shot("invite")
        tap("Enter a friend's code")
        type("ABC", into: "codeField")
        tap("Add friend")
        see(text("A code is 10 letters and numbers. Check it and try again."))
        shot("invite-mistyped")
        type(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "ZZZZZZZZZZ", into: "codeField")
        tap("Add friend")
        see(text("This invite can't be used."))
        see(starting("A code works once"))
        XCTAssertFalse(text("Request sent. If you aren't friends yet, you will be once they accept.").exists)
        shot("invite-refused")
        tap("Cancel")

        tap("Board")
        see(app.buttons["This week"])
        shot("board-week")
        tap("All time")
        shot("board-all-time")

        tap("You")
        see(text("Only on your devices"))
        see(eveningSwitch)
        XCTAssertEqual(eveningSwitch.value as? String, "0")
        // The row's middle is its label: the switch is at the end.
        eveningSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: eveningSwitch)
        waitForExpectations(timeout: 5)
        shot("you")
        tap("Sign out other devices")
        tap("Sign them out")
        see(text("Other devices are signed out. One already open can last up to an hour."))
        for (row, name) in [("Saved contacts", "contacts"), ("Selfies", "selfies"), ("Your entries", "entries"),
                            ("Blocked people", "blocked")] {
            open(row)
            see(text(row))
            shot("you-\(name)")
            back()
        }
        for (row, name) in [("Privacy policy", "policy"), ("Terms", "terms"), ("Community rules", "rules"),
                            ("Contact", "contact"), ("Acknowledgements", "licences")] {
            open(row)
            see(app.buttons["Close"])
            shot("you-\(name)")
            tap("Close")
        }
        // Last, so the pictures above keep all the friends.
        tap("Friends")
        tap("Report or block Jordan")
        tap("Block Jordan")
        gone(app.buttons["Report or block Jordan"].firstMatch)
        XCTAssertFalse(app.buttons["Play Jordan's recap"].exists, "a blocked person's recap is gone")
        tap("Report or block Riley")
        tap("Remove friend")
        gone(app.buttons["Report or block Riley"].firstMatch)
        XCTAssertFalse(app.buttons["Play Riley's recap"].exists, "a removed friend's recap is gone")
        tap("You")
        open("Delete account")
        see(app.buttons["Delete everything"])
        shot("delete-account")
        tap("Keep my account")
        gone(app.buttons["Delete everything"])
        open("Delete account")
        tap("Delete everything")
        see(app.buttons["Set up IOI"])
    }

    /// Checked where they are, without the scrolling `tap` would do.
    private func seeAnswersWithoutScrolling(file: StaticString = #filePath, line: UInt = #line) {
        see(text("IOI logged, just now"), file: file, line: line)
        for element in [text("Did you approach?"), app.buttons["Yes, I did"], app.buttons["Not this time"],
                        app.buttons["Skip"]] {
            seeWithoutScrolling(element, "needs a scroll", file: file, line: line)
        }
    }

    private func seeWithoutScrolling(_ element: XCUIElement, _ message: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        see(element, file: file, line: line)
        // The screen may still be on its way in.
        let settled = Date.now + 5
        while !(reachable(element) && app.frame.contains(element.frame)) && Date.now < settled {
            RunLoop.current.run(until: .now + 0.1)
        }
        XCTAssertTrue(reachable(element) && app.frame.contains(element.frame),
                      "\(message): \(element)", file: file, line: line)
    }

    func testAnswersNeedNoScrollAfterLogging() {
        for answer in ["Yes, I did", "Not this time"] {
            launch("fresh")
            see(app.buttons["Log an IOI"])
            // The second tap must not cover the new entry with "Already logged".
            app.buttons["Log an IOI"].doubleTap()
            seeAnswersWithoutScrolling()
            XCTAssertFalse(text("Already logged").exists)
            shot("logged-answers")
            app.buttons[answer].tap()
            see(text(answer == "Yes, I did" ? "Did you get their contact?" : "It's on your day"))
            if answer == "Not this time" {
                tap("Done")
                tap(app.buttons["entry"].firstMatch)
                see(app.buttons["Change approach answer"])
                XCTAssertFalse(app.buttons["Add selfie"].exists, "a selfie is only for an approach")
            }
        }
    }

    func testExpectedOnAFreshAccount() {
        launch("fresh")
        tap("Log an IOI")
        see(text("IOI logged, just now"))
        XCTAssertFalse(app.buttons["expected4"].exists, "the logged screen asks one thing")
        tap("Close")
        tap(app.buttons["entry"].firstMatch)
        see(app.buttons["expected4"])
        shot("awkward-expected")
        tap("expected4")
        see(starting("Saved. If you do go over"))
        shot("awkward-expected-saved")
        tap("Back")
        tap("Finish entry from 21:14")
        tap("Yes, I did")
        see(app.buttons["was2"])
        tap("was2")
        XCTAssertTrue(app.buttons["was2"].isSelected, "the rating must show as chosen")
        shot("awkward-was")
        tap("No")
        skipSelfie()
        tap(app.buttons["entry"].firstMatch)
        tap("Change approach answer")
        tap("Yes, I did")
        see(app.buttons["was2"])
        XCTAssertTrue(app.buttons["was2"].isSelected, "the rating is lost on reopening")
        tap("Close")
        // One answer says nothing yet.
        tap("You")
        see(text("Only on your devices"))
        XCTAssertFalse(containing("Average awkwardness").exists)
        shot("awkward-none-yet")
    }

    func testExpectedAgainstActual() {
        launch("guessed")
        tap("You")
        see(containing("Expected 3.8, was 2.4"))
        app.swipeUp()
        shot("awkward-result")
        // Six days old: why its answer has no button.
        open("Your entries")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fri 18 Dec")).firstMatch)
        see(text("Answers lock after 48 hours."))
        shot("entry-locked")
    }

    func testWeekCard() {
        launch("friends", ["-demoFault", "friendGone"])
        tap("Friends")
        scrollToFriendList()
        // Done with Sam by both. Jordan has done theirs, which doesn't show until mine.
        see(app.buttons["Sam, You both did it this week"])
        see(app.buttons["Jordan, Something to do this week"])
        tap("Jordan, Something to do this week")
        see(app.buttons["I did this"])
        shot("card")
        tap("I did this")
        see(text("You both did it."))
        shot("card-both")
        tap("Close")
        see(app.buttons["Jordan, You both did it this week"])
        tap("Riley, Something to do this week")
        tap("I did this")
        see(text("You did it. If Riley does too, you'll both see that here."))
        shot("card-mine")
        tap("Undo")
        see(app.buttons["I did this"])
        // The friendship ends while the card is open: ticking again finds that out.
        tap("I did this")
        see(text("This card isn't available any more."))
        shot("card-gone")
        tap("Close")
        gone(app.buttons["Riley, Something to do this week"])
        shot("card-rows")
    }

    func testLastWeek() {
        launch("lastWeek")
        tap("Friends")
        see(app.buttons["Play last week"])
        shot("week-offer")
        tap("Play last week")
        see(starting("Last week, 14 Dec"))
        shot("week-playing")
        skipFilm()
        see(app.buttons["Share my week"])
        XCTAssertFalse(app.buttons["Post to friends"].exists, "a week can't be posted")
        shot("week-end")
        tap("Close")
        see(app.buttons["Play last week"])
    }

    /// Nothing today or yesterday, after a week with something: yesterday plays as a still card.
    func testQuietDay() {
        launch("friends", ["-demoFault", "quietYesterday"])
        tap("Play yesterday")
        see(starting("Recap: a quiet one."))
        skipFilm()
        see(app.buttons["Close"])
        XCTAssertFalse(app.buttons["Post to friends"].exists, "a quiet day can't be posted")
        XCTAssertFalse(app.buttons["Share"].exists, "a quiet day can't be shared")
        shot("quiet-day")
        tap("Close")
        see(app.buttons["Play yesterday"])
    }

    /// Ends with the system's sheet still up: taps and pictures wait for the app to be idle, which a sheet that
    /// isn't the app's own may hold up. The next test's launch ends the app, and the sheet with it.
    func testShareOpensTheSystemSheet() {
        launch("friends")
        tap("Play your day")
        see(starting("Recap:"))
        skipFilm()
        // Its names differ between versions of iOS, so any one of these will do.
        let sheet = app.descendants(matching: .any).matching(NSPredicate(format: """
            identifier IN {'ActivityListView', 'UIActivityContentView', 'header.closeButton'} OR label == 'Copy'
            """)).firstMatch
        XCTAssertFalse(sheet.exists, "none of these may be on the recap itself")
        tap("Share")
        // The video alone takes about 15 s on GitHub's machines, and the system then loads the sheet.
        XCTAssertTrue(sheet.waitForExistence(timeout: 120), "no share sheet after making the recap")
    }

    func testDeniedCamera() {
        launch("fresh", ["-camera", "denied", "-demoFault", "beforeEvening"])
        tap("Log an IOI")
        tap("Yes, I did")
        see(text("Did you get their contact?"))
        tap("No")
        see(text("Camera is off"))
        shot("camera-off")
        tap("Finish without one")
        see(text("It's on your day"))
        tap("Tell me tonight when it's ready")
        see(text("We'll tell you at 20:30. Turn it off under You."))
        XCTAssertFalse(tonightButton.exists, "asked once")
        shot("evening-asked")
        tap("Done")
        tap("You")
        see(eveningSwitch)
        XCTAssertEqual(eveningSwitch.value as? String, "1")
        tap("Sign out")
        tap("Yes, sign out")
        see(app.buttons["Set up IOI"])
    }

    func testDayFull() {
        launch("fullDay")
        let ten = NSPredicate(format: "identifier == 'todayCount' AND label BEGINSWITH '10'")
        see(app.descendants(matching: .any).matching(ten).firstMatch)
        shot("today-full")
        tap("Log an IOI")
        see(text("That's plenty for today"))
        see(text("10 entries is the most a day holds."))
        shot("day-full")
        tap("OK")
        app.swipeUp()
        shot("today-full-end")
    }

    #if WALK_BY
    // The practice person stands in for the second iPhone.
    func testWalkBy() {
        launch("fresh")
        tap("Open walk-by")
        see(app.buttons["adult"])
        XCTAssertFalse(app.buttons["Switch on"].exists, "walk-by stays shut until they say they are 18")
        XCTAssertFalse(app.buttons["Continue"].isEnabled, "the box must start unticked")
        shot("walkby-age")
        tap("adult")
        tap("Continue")
        tap("practice")
        tap("Switch on")
        see(app.buttons["I like them"])
        shot("walkby-on")
        tap("I like them")
        settle(text("You both pressed"))
        see(starting("Practice person."))
        XCTAssertFalse(app.buttons["Log it as an IOI"].exists, "the practice person is not an IOI")
        shot("walkby-match")
        tap("Done")
        see(app.buttons["Switch off"])
        tap("Close")
        see(text("Nothing yet. What you log lands on this line."))
    }

    // Here the practice person counts as a real one, which it never does otherwise.
    func testMutual() {
        launch("fresh", ["-demoFault", "walkByPartner"])
        tap("Log an IOI")
        // The extra button must not push Skip off the screen.
        seeAnswersWithoutScrolling()
        shot("mutual-logged")
        tap("Was it mutual?")
        tap("adult")
        tap("Continue")
        see(starting("Only if you both want to."))
        see(starting("A press isn't aimed."))
        XCTAssertFalse(app.buttons["Switch off"].exists, "opening it switches nothing on")
        shot("mutual-ask")
        tap("practice")
        // Switches on and presses in one.
        tap("I like them")
        settle(text("You both pressed"))
        see(app.buttons["Don't mark it"])
        shot("mutual-compare")
        tap("Same on both")
        see(text("Marked as Mutual, on this iPhone only."))
        shot("mutual-marked")
        tap("Not yet")
        see(app.buttons["entry"].firstMatch)
        see(containing("Mutual"))
        shot("mutual-today")
        tap(app.buttons["entry"].firstMatch)
        see(starting("Mutual"))
        shot("mutual-detail")
        tap("Remove mutual")
        gone(app.buttons["Remove mutual"])
    }

    func testATeenIsNeverOfferedWalkBy() {
        launch("teen")
        see(text("Nothing yet. What you log lands on this line."))
        XCTAssertFalse(app.buttons["Open walk-by"].waitForExistence(timeout: 2))
        tap("Log an IOI")
        see(text("Did you approach?"))
        XCTAssertFalse(app.buttons["Was it mutual?"].exists)
    }
    #endif

    // MARK: - When things go wrong

    func testOffline() {
        launch("friends", ["-demoFault", "offline,noExport"])
        see(starting("You're offline"))
        see(containing("upload when you're back online"))
        shot("offline-today")
        tap("Log an IOI")
        see(text("IOI logged, just now"))
        tap("Close")
        see(containing("Waiting to upload"))
        shot("offline-entry-waiting")

        tap("Play your day")
        see(starting("Recap:"))
        skipFilm()
        tap("Post to friends")
        see(app.alerts["Not posted yet. It will post once it can connect."])
        XCTAssertFalse(app.alerts["Posted to friends"].exists)
        shot("offline-post")
        tap("OK")
        tap("Share")
        see(app.alerts["Couldn't make the file. Try again."])
        shot("recap-export-failed")
        tap("OK")
        tap("Close")

        tap("Friends")
        see(app.buttons["Play Sam's recap"].firstMatch)
        tap("Fire")
        see(text("That didn't go through. Try again."))
        XCTAssertFalse(app.buttons["Fire"].firstMatch.isSelected, "a refused reaction must not look sent")
        shot("offline-reaction")
        tap("Invite")
        see(text("Couldn't make a code. Check your connection and try again."))
        XCTAssertFalse(app.staticTexts["inviteCode"].exists)
        see(app.buttons["Try again"])
        shot("offline-invite")
        tap("Enter a friend's code")
        type("ABCDEFGHJK", into: "codeField")
        tap("Add friend")
        see(text("Couldn't connect. Check your connection and try again."))
        XCTAssertFalse(text("Request sent. If you aren't friends yet, you will be once they accept.").exists)
        shot("offline-add-friend")
        tap("Cancel")

        tap("Board")
        see(text("Last updated 21:14. You're offline."))
        shot("offline-board")
    }

    func testFriendsNeverLoaded() {
        launch("friends", ["-demoFault", "friendsNeverLoaded"])
        see(starting("You're offline"))
        tap("Friends")
        see(text("Couldn't load your friends"))
        see(text("Check your connection. Your own entries are safe on this iPhone."))
        XCTAssertFalse(text("Recaps from friends land here").exists)
        shot("friends-failed")
        tap("Try again")
        see(text("Couldn't load your friends"))
        tap("Board")
        see(text("You're offline."))
        see(app.buttons["Try again"])
        see(text("Scores show here when you're back online."))
        shot("board-never-loaded")
        tap("You")
        see(text("Only on your devices"))

        // Scores still on their way are not an empty board.
        launch("friends", ["-demoFault", "slowScores"])
        tap("Board")
        see(containing("Loading the board"))
        XCTAssertFalse(text("Add a friend to compare weeks.").exists)
        XCTAssertFalse(app.descendants(matching: .any)["myRow"].exists)
    }

    func testStorageFull() {
        launch("friends", ["-demoFault", "diskFull"])
        tap("Log an IOI")
        see(containing("Free some space on this iPhone"))
        shot("full-logged")
        tap("Yes, I did")
        see(text("Did you get their contact?"))
        tap("Yes")
        type("sam.example\n", into: "contactField")
        tap("Save on this iPhone")
        see(text("Couldn't save it. Try again."))
        shot("full-contact")
        tap("Skip")
        see(text("Selfie for the recap?"))
        tap("Take selfie")
        see(text("That selfie didn't save. Try again."))
        shot("full-selfie")
        tap("Skip")
        see(containing("Free some space"))
        shot("full-done")
        tap("Done")
        see(containing("Free some space on this iPhone"))
        shot("full-today")
    }

    func testRefusedUploadWithoutCamera() {
        launch("friends", ["-demoFault", "refused", "-camera", "unavailable"])
        tap("Log an IOI")
        tap("Yes, I did")
        see(text("Did you get their contact?"))
        tap("No")
        see(text("Camera isn't available"))
        see(text("Your entry is saved either way."))
        XCTAssertFalse(app.buttons["Open Settings"].exists)
        shot("camera-unavailable")
        tap("Finish without one")
        see(text("It's on your day"))
        tap("Done")
        see(containing("Couldn't upload. It stays on this iPhone"))
        shot("upload-refused")
    }

    func testInviteLink() {
        launch("fresh", ["-demoFault", "inviteLink"])
        see(text("Add your friend?"))
        XCTAssertFalse(text("Request sent. If you aren't friends yet, you will be once they accept.").exists, "a link alone sends nothing")
        shot("invite-link")
        tap("Add friend")
        see(text("Request sent. If you aren't friends yet, you will be once they accept."))
        shot("invite-link-sent")
        tap("Done")
        see(app.buttons["Log an IOI"])
    }

    /// From the link, through sign-up, to a request that waits for the other person.
    func testSignUpFromAnInviteLink() {
        launch("signedOut", ["-demoFault", "inviteLink"])
        see(starting("You opened an invite."))
        shot("invite-signup-intro")
        tap("Set up IOI")
        enterBirthDate(year: "2000")
        tap("agree")
        tap("Continue")
        type("new@example.com", into: "emailField")
        tap("Send code")
        type("123456", into: "codeField")
        type("newname", into: "nameField")
        tap("Finish setup")
        see(text("Add your friend?"))
        XCTAssertFalse(text("Request sent. If you aren't friends yet, you will be once they accept.").exists, "signing up sends nothing")
        shot("invite-signup-offered")
        tap("Add friend")
        see(text("Request sent. If you aren't friends yet, you will be once they accept."))
        tap("Done")
        tap("Friends")
        see(text("Request sent. Friends appear here once they accept."))
        see(app.buttons["I have a code"])
        shot("invite-signup-waiting")
        tap("Board")
        see(text("Request sent. Friends appear here once they accept."))
    }

    func testUnderFourteenWithSignInIsStopped() {
        launch("signedOut", ["-demoFault", "underAgeKept"])
        see(text("Not yet."))
        see(containing("We'll keep trying to delete it."))
        XCTAssertFalse(containing("We didn't keep what you just entered").exists)
        XCTAssertFalse(app.buttons["Log an IOI"].exists)
        shot("under-14-kept")
        tap("Contact")
        tap("Close")
        see(text("Not yet."))
    }

    func testSystemAgeUnderFourteenStopsAnExistingAccount() {
        launch("friends", ["-demoFault", "ageHeld"])
        see(text("Not yet."))
        see(containing("Your entries are still on this iPhone."))
        XCTAssertFalse(app.buttons["Log an IOI"].exists)
        shot("age-held")
        tap("Delete account")
        tap("Delete everything")
        // The hold is about whoever has this iPhone, so deleting the account doesn't lift it.
        gone(app.buttons["Delete account"])
        see(text("Not yet."))
        XCTAssertFalse(containing("Your entries are still on this iPhone.").exists)
        XCTAssertFalse(app.buttons["Set up IOI"].exists)
    }

    func testSystemAgeDisagreeingTurnsFriendsOff() {
        launch("friends", ["-demoFault", "ageDisputed"])
        tap("Friends")
        see(containing("Friends are off"))
        XCTAssertFalse(app.buttons["Invite a friend"].exists)
        XCTAssertFalse(app.buttons["Invite"].exists)
        shot("age-disputed")
        tap("Board")
        see(containing("Friends are off"))
        XCTAssertFalse(app.buttons["Invite a friend"].exists)
    }

    // MARK: - Accessibility

    func testMainFlowWithLargeText() {
        launch("fresh", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        see(app.buttons["Log an IOI"])
        shot("large-today")
        tap("Log an IOI")
        settle(text("IOI logged, just now"))
        shot("large-logged")
        tap("Yes, I did")
        settle(text("Did you get their contact?"))
        shot("large-contact-question")
        tap("Yes")
        settle(text("Save it for yourself"))
        shots("large-contact")
        tap("Skip")
        settle(text("Selfie for the recap?"))
        shot("large-selfie")
        tap("Skip")
        settle(text("It's on your day"))
        shot("large-done")
        tap("Done")
        tap("Play your day")
        see(starting("Recap:"))
        skipFilm()
        see(app.buttons["Post to friends"])
        shot("large-recap-end")
        tap("Close")
        tap("Add an earlier one")
        settle(text("Add an earlier one"))
        shots("large-backdate")
        tap("Cancel")
        // The board's heading reads the same as its tab, so its own control marks it.
        for (tab, landmark) in [("Friends", text("Your friends")), ("Board", app.buttons["This week"]),
                                ("You", text("You"))] {
            tap(tab)
            // The tabs cross-fade.
            settle(landmark)
            shots("large-\(tab.lowercased())")
        }
        open("Delete account")
        settle(text("Delete your account?"))
        shots("large-delete-account")

        // A new account has no requests or cards, so those are pictured on the seeded one.
        launch("friends", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        tap("Friends")
        tap("1 friend request")
        settle(text("Friend requests"))
        shots("large-requests")
        tap("Close")
        gone(text("Friend requests"))
        tap("Invite")
        settle(app.staticTexts["inviteCode"])
        shots("large-invite")
        tap("Close")
        gone(app.staticTexts["inviteCode"])
        tap(more("Sam"))
        settle(app.buttons["Block Sam"])
        shots("large-safety-sheet")
        tap("Cancel")
        gone(app.buttons["Block Sam"])
        tap("Riley, Something to do this week")
        settle(app.buttons["I did this"])
        shots("large-card")

        launch("signedOut", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        settle(app.buttons["Set up IOI"])
        shots("large-onboarding-intro")
        tap("Set up IOI")
        settle(text("When were you born?"))
        shot("large-onboarding-birth")
        // The latest year that is old enough on the demo's clock: the menu is long at this size.
        enterBirthDate(year: "2012")
        settle(text("Before you join"))
        shots("large-onboarding-consent")
        tap("agree")
        tap("Continue")
        settle(app.textFields["emailField"])
        shot("large-onboarding-email")
    }

    /// Capped on purpose: figures and 44 pt headings that are already far larger than any other text,
    /// and the tab bar, which shows the large content viewer instead.
    private func audit(_ screen: String) throws {
        // List every issue, not only the first. A screen that never comes still stops the test.
        continueAfterFailure = true
        defer { continueAfterFailure = false }
        let tabs = ["Today", "Friends", "Board", "You"]
        // The 44 pt headings, which `Heading` stops at the second accessibility size. Named one by one,
        // because on a single line they are under the 60 pt below, and two are longer than its 24 letters.
        let headings = ["Did you approach?", "Did you get their contact?", "Save it for yourself",
                        "Selfie for the recap?", "Said hello", "When were you born?", "Before you join",
                        "What's your email?", "What should friends call you?", "Friend requests", "Delete your account?"]
        // These do grow (see large-recap-end), but by swapping a row for a column, which the audit
        // reads as text that doesn't scale.
        let swapped = ["Recap end": ["Replay", "Close"],
                       "Consent": ["Privacy policy", "Terms", "Community rules", "Contact"]][screen] ?? []
        // A row under the tab bar is measured against the bar, not its own background.
        let bar = app.buttons["Today"]
        let edge = bar.exists ? bar.frame.minY : .infinity
        // A cross-fade still running is read as low contrast.
        Thread.sleep(forTimeInterval: 1)
        try app.performAccessibilityAudit { issue in
            // The failure itself doesn't say which element it is about.
            print("error: audit on \(screen): \(issue.compactDescription): \(issue.element.map { "\($0.label) \($0.frame)" } ?? "unknown")")
            if issue.auditType == .contrast, let element = issue.element,
               element.frame.maxY > edge && !tabs.contains(element.label) { return true }
            // The step bar is only read out, never tapped. On the contact question the audit doesn't name it.
            if issue.auditType == .hitRegion {
                return issue.element.map { $0.label.hasPrefix("Step ") } ?? (screen == "Contact question")
            }
            guard issue.auditType == .dynamicType, let element = issue.element else { return false }
            // Big figures and headings. A tall paragraph is not one of them.
            return element.frame.height >= 60 && element.label.count <= 24
                || Int(element.label) != nil || (tabs + headings + swapped).contains(element.label)
        }
    }

    func testAccessibilityAudit() throws {
        launch("friends")
        see(app.buttons["Log an IOI"])
        try audit("Today")
        // Wait for each tab's own content, so the audit never reads the cross-fade from the one before.
        let landmarks = [("Friends", app.buttons["Play Sam's recap"]), ("Board", app.buttons["This week"]),
                         ("You", text("Only on your devices"))]
        for (tab, landmark) in landmarks {
            tap(tab)
            see(landmark.firstMatch)
            try audit(tab)
        }
        open("Delete account")
        see(app.buttons["Delete everything"])
        try audit("Delete account")
        tap("Keep my account")
        gone(app.buttons["Delete everything"])
        tap("Friends")
        tap("1 friend request")
        see(app.buttons["Accept"])
        try audit("Requests")
        tap("Close")
        gone(app.buttons["Accept"])
        tap(more("Sam"))
        see(app.buttons["Block Sam"])
        // To full height, for the same reason as the card below.
        app.swipeUp()
        try audit("Safety sheet")
        tap("Cancel")
        gone(app.buttons["Block Sam"])
        tap("Riley, Something to do this week")
        see(app.buttons["I did this"])
        // The system draws a half-height sheet slightly smaller, and the audit reads that as clipped text.
        app.swipeUp()
        try audit("Card")
        tap("Close")
        tap("Today")
        tap("Log an IOI")
        see(text("IOI logged, just now"))
        try audit("Logged")
    }

    /// The first day of a new account, in one launch. Fields are looked at empty, where the grey prompt shows.
    /// The code step is left out: its number pad has no key that puts it away, so the audit would read that too.
    func testAccessibilityAuditOfTheFirstDay() throws {
        launch("signedOut")
        see(app.buttons["Set up IOI"])
        try audit("Intro")
        tap("Set up IOI")
        see(text("When were you born?"))
        try audit("Birth date")
        enterBirthDate(year: "2010")
        see(text("Before you join"))
        try audit("Consent")
        tap("agree")
        tap("Continue")
        // Return in an empty field only puts the keyboard away.
        type("\n", into: "emailField")
        try audit("Email")
        type("new@example.com", into: "emailField")
        tap("Send code")
        type("123456", into: "codeField")
        type("\n", into: "nameField")
        try audit("Name")
        type("newname", into: "nameField")
        tap("Finish setup")

        tap("Log an IOI")
        tap("Yes, I did")
        see(text("Did you get their contact?"))
        try audit("Contact question")
        tap("Yes")
        see(text("Save it for yourself"))
        try audit("Contact")
        tap("Skip")
        see(text("Selfie for the recap?"))
        try audit("Selfie")
        tap("Skip")
        see(text("It's on your day"))
        try audit("Done")
        tap("Done")
        tap(app.buttons["entry"].firstMatch)
        see(app.buttons["Delete entry"])
        try audit("Entry detail")
        tap("Change approach answer")
        see(app.buttons["Not this time"])
        try audit("Approach question")
        tap("Close")
        tap("Play your day")
        see(starting("Recap:"))
        skipFilm()
        // Nobody to post to yet, so Share is the main button.
        see(app.buttons["Replay"])
        try audit("Recap end")
    }
}
