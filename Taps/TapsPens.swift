import XCTest

/// Pens, their settings, thicknesses and colours, and the squeeze palette.
final class TapsPens: TapCase {
    private struct Seen {
        let label: String
        let frame: CGRect
        let isSelected: Bool
        var middle: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }

    // MARK: Pens and settings

    func testEveryPenDrawsWithItsOwnChoices() throws {
        startInNotebook()
        let pens: [(title: String, name: String, width: Double)] = [
            ("Ball pen", "ballPen", 1.2), ("Brush pen", "brushPen", 4), ("Pencil", "pencil", 1.8),
            ("Highlighter", "highlighter", 14), ("Tape", "tape", 20), ("Shape pen", "ballPen", 1.2),
            ("Fountain pen", "fountainPen", 1.6),
        ]
        for (row, pen) in pens.enumerated() {
            tap(pen.title)
            expect("\(pen.title) is in hand with its middle thickness") {
                $0.pen == pen.name && abs($0.width - pen.width) < 0.01
            }
            let button = app.buttons[pen.title].firstMatch
            XCTAssertTrue(button.isSelected, "\(pen.title) is marked")
            let y = 0.3 + Double(row) * 0.07
            draw(from: (0.2, y), to: (0.75, y))
            expect("\(pen.title) draws one stroke") { $0.strokes == row + 1 }
        }
        shoot("every-pen")
    }

    func testSettingsShowOnlyWhatFits() throws {
        startInNotebook()
        let nib = ["Tip sharpness", "Pressure sensitivity", "Tip flatness", "Stabilisation"]
        let plain = ["Pressure sensitivity", "Stabilisation"]
        let broad = ["Stabilisation"]
        let pens: [(title: String, sliders: [String], hasRoll: Bool, isBroad: Bool)] = [
            ("Fountain pen", nib, true, false), ("Ball pen", plain, false, false), ("Brush pen", nib, true, false),
            ("Pencil", plain, false, false), ("Highlighter", broad, true, true), ("Tape", broad, false, true),
        ]
        for pen in pens {
            openSettings(of: pen.title)
            let shown = app.sliders.allElementsBoundByIndex.map { $0.label }
            XCTAssertEqual(shown, pen.sliders, "sliders of \(pen.title)")
            XCTAssertEqual(app.switches["React to pen rotation"].exists, pen.hasRoll, pen.title)
            XCTAssertEqual(app.switches["Thickness follows speed"].exists, !pen.isBroad, pen.title)
            XCTAssertEqual(app.switches["Draw and hold for shapes"].exists, !pen.isBroad, pen.title)
            XCTAssertEqual(app.switches["Always draw straight"].exists, pen.isBroad, pen.title)
            if pen.title == "Fountain pen" {
                XCTAssertFalse(app.switches["React to pen rotation"].isEnabled,
                               "rotation does nothing while the tip is round, so its switch is off limits")
            }
            if pen.title == "Tape" {
                shoot("tape-settings")
                for title in ["Reveal all", "Hide all", "Remove all"] {
                    XCTAssertFalse(app.buttons[title].firstMatch.isEnabled, "\(title) without any tape")
                }
            }
            closePopover(showing: app.sliders["Stabilisation"])
        }
    }

    func testSettingsStayWithTheirPen() throws {
        startInNotebook()
        openSettings(of: "Fountain pen")
        let sliders: [(title: String, place: CGFloat)] = [
            ("Tip sharpness", 0.9), ("Pressure sensitivity", 0.1), ("Tip flatness", 0.8), ("Stabilisation", 0.7),
        ]
        for slider in sliders { app.sliders[slider.title].adjust(toNormalizedSliderPosition: slider.place) }
        tap("Dashed")
        let switches = ["React to pen rotation", "Thickness follows speed", "Draw and hold for shapes",
                        "Scribble to erase", "Circle to select"]
        let before = switches.map { isOn($0) }
        XCTAssertEqual(before, [false, false, true, true, true], "how the switches start")
        for title in switches { flip(title) }
        XCTAssertEqual(switches.map { isOn($0) }, before.map { !$0 }, "every switch turned over")
        shoot("fountain-settings")
        closePopover(showing: app.sliders["Stabilisation"])

        openSettings(of: "Ball pen")
        XCTAssertTrue(app.buttons["Solid"].isSelected, "the ball pen keeps its own line")
        XCTAssertFalse(isOn("Thickness follows speed"), "the ball pen keeps its own switches")
        XCTAssertFalse(isOn("Scribble to erase"), "but this one is for all pens")
        tap("Dotted")
        XCTAssertTrue(app.buttons["Dotted"].isSelected)
        closePopover(showing: app.sliders["Stabilisation"])

        restart()
        waitForEditor()
        expect("the pen in hand is remembered") { $0.pen == "ballPen" }
        openSettings(of: "Ball pen")
        XCTAssertTrue(app.buttons["Dotted"].isSelected, "remembered")
        closePopover(showing: app.sliders["Stabilisation"])
        openSettings(of: "Fountain pen")
        XCTAssertTrue(app.buttons["Dashed"].isSelected, "remembered")
        XCTAssertEqual(switches.map { isOn($0) }, before.map { !$0 }, "the switches are remembered")
        for slider in sliders {
            XCTAssertEqual(app.sliders[slider.title].normalizedSliderPosition, slider.place, accuracy: 0.12,
                           "\(slider.title) is remembered")
        }
    }

    // MARK: Thickness

    func testThicknesses() throws {
        startInNotebook()
        for (slot, width) in [1, 1.6, 2.6].enumerated() where slot != 1 {
            thickness(slot + 1).tap()
            expect("thickness \(slot + 1) is used") { abs($0.width - width) < 0.01 }
            XCTAssertTrue(thickness(slot + 1).isSelected)
        }
        thickness(3).tap()
        let slider = app.sliders["Thickness"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "a second tap opens the slider")
        slider.adjust(toNormalizedSliderPosition: 0)
        expect("the thinnest is 0.1 mm") { $0.width < 0.5 }
        shoot("thickness")
        closePopover(showing: slider)
        thickness(1).tap()
        expect("the first thickness is untouched") { abs($0.width - 1) < 0.01 }
        tap("Ball pen")
        thickness(3).tap()
        expect("the ball pen has its own") { abs($0.width - 2) < 0.01 }
        restart()
        waitForEditor()
        tap("Fountain pen")
        expect("the chosen thickness is remembered") { abs($0.width - 1) < 0.01 }
        thickness(3).tap()
        expect("the changed thickness is remembered") { $0.width < 0.5 }

        // The widest brush starts above the usual 2 mm. The scale of its slider must not follow the thumb.
        tap("Brush pen")
        thickness(3).tap()
        expect("the widest brush is used") { abs($0.width - 7) < 0.01 }
        thickness(3).tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        slider.adjust(toNormalizedSliderPosition: 0.5)
        expect("it got thinner") { $0.width < 6.9 }
        XCTAssertEqual(slider.normalizedSliderPosition, 0.5, accuracy: 0.15, "the thumb stays where it was put")
        shoot("brush-thickness")
    }

    // MARK: Colours

    func testQuickColoursAndPresets() throws {
        startInNotebook()
        // The row slides in.
        pause()
        // The first is in use already, and another tap on it would open the colours.
        var used: Set<String> = [try state.color]
        for color in pillColors().dropFirst() {
            press(color)
            pause()
            used.insert(try state.color)
        }
        XCTAssertEqual(used.count, 4, "each of the four dots gives another colour")
        tap("Highlighter")
        XCTAssertFalse(used.contains(try state.color), "the highlighter has its own colours")
        tap("Fountain pen")

        tap("More colours")
        XCTAssertTrue(app.staticTexts["Quick colours"].waitForExistence(timeout: 5))
        let presets = presetColors()
        XCTAssertEqual(presets.count, 18, "presets for pens")
        shoot("presets")
        guard presets.count == 18 else { return }
        press(presets[2])
        pause()
        XCTAssertEqual(quickColors().count, 4, "this blue is in the row already, so it is not added again")
        press(presets[7])
        pause()
        let count = quickColors().count
        let orange = try state.color
        XCTAssertTrue(quickColors().last?.isSelected == true, "the new colour is added at the end and used")
        // The row of tools moved, and the colours with it.
        press(presetColors()[7])
        pause()
        XCTAssertEqual(quickColors().count, count, "the same colour twice is added once")
        tap("History")
        XCTAssertFalse(app.staticTexts["Colours you pick appear here."].exists)
        shoot("history")
        closeColours()
        restart()
        waitForEditor()
        XCTAssertEqual(pillColors().count, count, "the row is remembered")
        XCTAssertEqual(try state.color, orange, "the colour is remembered")
    }

    func testRowIsFullAndNeverEmpty() throws {
        startInNotebook()
        tap("More colours")
        XCTAssertTrue(app.staticTexts["Quick colours"].waitForExistence(timeout: 5))
        for slot in [1, 3, 5, 7, 8, 9, 10, 11, 12, 13] where quickColors().count < 12 {
            let presets = presetColors()
            guard presets.indices.contains(slot) else { return XCTFail("preset \(slot) is missing") }
            press(presets[slot])
            pause()
        }
        XCTAssertEqual(quickColors().count, 12, "the row holds twelve")
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'The row is full'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "the popover says that the row is full")
        // A colour that is not in the row yet.
        let row = quickColors().map(\.label)
        guard let new = presetColors().last(where: { !row.contains($0.label) }) else {
            return XCTFail("every preset is in the row")
        }
        press(new)
        pause()
        XCTAssertEqual(quickColors().map(\.label), row, "a full row loses no colour")
        XCTAssertFalse(quickColors().contains { $0.isSelected }, "the new colour is used all the same")
        shoot("full-row")
        for left in (1...11).reversed() {
            guard let badge = badges().first else { return XCTFail("no badge to remove a colour") }
            press(badge)
            pause()
            XCTAssertEqual(quickColors().count, left, "one colour less")
        }
        XCTAssertTrue(badges().isEmpty, "the last colour cannot be removed")
        closeColours()
        XCTAssertEqual(pillColors().count, 1)
    }

    /// Choosing a colour that is in the row already moves on to that one. The first stays as it was.
    func testReplacingWithAColourOfTheRow() throws {
        startInNotebook()
        // The row slides in.
        pause()
        guard let second = pillColors().dropFirst().first else { return XCTFail("no second colour") }
        press(second)
        pause()
        press(second)
        XCTAssertTrue(app.staticTexts["Quick colours"].waitForExistence(timeout: 5))
        let old = quickColors()
        guard let known = presetColors().first(where: { $0.label == old.first?.label }) else {
            return XCTFail("the first colour is not one of the presets")
        }
        press(known)
        pause()
        XCTAssertTrue(quickColors().first?.isSelected == true, "it is used from its own place")
        press(presetColors()[7])
        pause()
        let new = quickColors()
        XCTAssertEqual(new.dropFirst().map(\.label), old.dropFirst().map(\.label), "the others are untouched")
        XCTAssertNotEqual(new.first?.label, old.first?.label, "the one in use was replaced")
    }

    func testReplaceReorderAndRemove() throws {
        startInNotebook()
        // The row slides in.
        pause()
        guard let second = pillColors().dropFirst().first else { return XCTFail("no second colour") }
        press(second)
        pause()
        press(second)
        XCTAssertTrue(app.staticTexts["Quick colours"].waitForExistence(timeout: 5), "a second tap opens the colours")
        let presets = presetColors()
        guard presets.count == 18 else { return XCTFail("\(presets.count) presets") }
        press(presets[7])
        pause()
        var row = quickColors()
        XCTAssertEqual(row.count, 4, "the colour is replaced, not added")
        guard row.count == 4 else { return }
        XCTAssertTrue(row[1].isSelected, "in the same place")
        let orange = row[1].label

        point(row[1].middle).press(forDuration: 0.1, thenDragTo: point(row[3].middle))
        pause()
        row = quickColors()
        XCTAssertEqual(row.last?.label, orange, "dragged to the end")
        XCTAssertEqual(row.count, 4)
        shoot("reordered")

        if let first = row.first {
            point(first.middle).press(forDuration: 1)
            tap("Remove colour")
            pause()
            XCTAssertEqual(quickColors().count, 3, "removed with the menu")
        }
        closeColours()
        XCTAssertEqual(pillColors().count, 3)
        XCTAssertEqual(pillColors().last?.label, orange, "the pill has the same order")

        // The dot that holds the popover goes away when the row gets shorter. The popover must not.
        guard let last = pillColors().last else { return XCTFail("no colours") }
        if !last.isSelected {
            press(last)
            pause()
        }
        press(last)
        XCTAssertTrue(app.staticTexts["Quick colours"].waitForExistence(timeout: 5))
        guard let badge = badges().first else { return XCTFail("no badge to remove a colour") }
        press(badge)
        pause()
        pause()
        XCTAssertTrue(app.staticTexts["Quick colours"].exists, "the colours stay open")
        XCTAssertEqual(quickColors().count, 2)
        closeColours()
        XCTAssertEqual(pillColors().count, 2)
    }

    func testOwnColour() throws {
        startInNotebook()
        openCustom()
        enterHex("12")
        tap("Use")
        XCTAssertTrue(app.staticTexts["Enter six digits from 0 to F."].waitForExistence(timeout: 3))
        shoot("wrong-hex")
        enterHex("#FF0000")
        tap("Use")
        expect("red is used") { self.isColor($0, 1, 0, 0) }
        XCTAssertFalse(app.staticTexts["Enter six digits from 0 to F."].exists)
        XCTAssertEqual(quickColors().count, 4, "nothing is added without asking")

        pause()
        guard let black = quickColors().first else { return XCTFail("no quick colours") }
        press(black)
        pause()
        shoot("black")
        print("BLACK \(black) \(quickColors())")
        expect("black is used") { self.isColor($0, 0, 0, 0) }
        tap("Use")
        expect("Use works again with the same value") { self.isColor($0, 1, 0, 0) }

        tap("History")
        XCTAssertFalse(app.staticTexts["Colours you pick appear here."].waitForExistence(timeout: 1),
                       "an own colour that was used is in the history")
    }

    func testQuickColourInThePopover() throws {
        startInNotebook()
        tap("More colours")
        XCTAssertTrue(app.staticTexts["Quick colours"].waitForExistence(timeout: 5))
        let first = try state.color
        for index in [1, 2, 0] {
            let row = quickColors()
            guard row.count == 4 else { return XCTFail("\(row.count) quick colours") }
            press(row[index])
            pause()
            pause()
            XCTAssertTrue(quickColors()[index].isSelected, "number \(index + 1) is used")
        }
        XCTAssertEqual(try state.color, first)
    }

    func testAddingATypedColour() throws {
        startInNotebook()
        openCustom()
        enterHex("0F0")
        tap("Add to quick colours")
        expect("the typed colour is added and used") { self.isColor($0, 0, 1, 0) }
        XCTAssertEqual(quickColors().count, 5)
        let wheel = app.descendants(matching: .any)["Wheel, sliders and eyedropper"].firstMatch
        XCTAssertTrue(wheel.exists, "the system picker has a name")
        guard wheel.exists else { return }
        wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        if !app.buttons["Spectrum"].waitForExistence(timeout: 25) {
            wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.buttons["Spectrum"].waitForExistence(timeout: 25), "the system picker opens")
        shoot("system-picker")
    }

    // MARK: The pill and the palette

    func testPillMovesAndSurvivesTurning() throws {
        startInNotebook()
        let pen = app.buttons["Ball pen"].firstMatch
        let home = pen.frame
        point(CGPoint(x: home.midX, y: home.midY))
            .press(forDuration: 0.05, thenDragTo: point(CGPoint(x: home.midX, y: home.midY + 400)))
        pause()
        XCTAssertGreaterThan(pen.frame.minY, home.minY + 300, "the pill follows the finger")
        expect("dragging it chooses and draws nothing") { $0.pen == "fountainPen" && $0.strokes == 0 }
        openSettings(of: "Fountain pen")
        XCUIDevice.shared.orientation = .landscapeLeft
        pause()
        pause()
        shoot("turned")
        if app.sliders["Stabilisation"].exists { closePopover(showing: app.sliders["Stabilisation"]) }
        XCTAssertTrue(app.windows.firstMatch.frame.contains(pen.frame), "the pill is still in view")
        // Pressed for real, because the simulator can call a button out of reach after turning.
        point(CGPoint(x: pen.frame.midX, y: pen.frame.midY)).tap()
        expect("the pill still works after turning") { $0.pen == "ballPen" }
        tap("More")
        tap("Put tool options back")
        pause()
        XCTAssertLessThan(pen.frame.minY, 260, "back at the top")
    }

    func testPaletteChoices() throws {
        openPalette()
        shoot("palette")
        XCTAssertEqual(palette().filter { $0.label.hasPrefix("Thickness") }.count, 3)
        pressInPalette { $0 == "Eraser" }
        expect("the eraser is chosen") { $0.tool == "eraser" }
        XCTAssertFalse(app.buttons["Close"].exists, "a choice closes the palette")

        openPalette()
        pressInPalette { $0.hasPrefix("Thickness 1") }
        expect("the pen is in hand with that thickness") { $0.tool == "pen" && abs($0.width - 1) < 0.01 }

        openPalette()
        pressInPalette { $0 == "dark red" }
        expect("the pen is in hand with that colour") { $0.tool == "pen" && $0.color.contains("red: 0.85") }

        openPalette()
        tap("Close")
        expect("closing changes nothing") { $0.tool == "shapes" }
        XCTAssertFalse(app.buttons["Close"].waitForExistence(timeout: 1))
    }

    func testWorkingBesideThePaletteClosesIt() throws {
        openPalette()
        let items = try state.items
        draw(from: (0.6, 0.85), to: (0.8, 0.93))
        expect("a shape is drawn") { $0.items == items + 1 }
        XCTAssertFalse(app.buttons["Close"].exists, "the palette makes way, as it does for the pen")
        shoot("beside-palette")
    }

    // MARK: Helpers

    private func pause() { RunLoop.current.run(until: Date().addingTimeInterval(0.7)) }

    private func point(_ place: CGPoint) -> XCUICoordinate {
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: place.x, dy: place.y))
    }

    private func press(_ seen: Seen) { point(seen.middle).tap() }

    /// All buttons on screen in one look, from the top left to the bottom right.
    private func buttons() -> [Seen] {
        guard let root = try? app.snapshot() else { return [] }
        var found: [Seen] = []
        var rest: [any XCUIElementSnapshot] = [root]
        while let next = rest.popLast() {
            if next.elementType == .button, next.frame.width > 0 {
                found.append(Seen(label: next.label, frame: next.frame, isSelected: next.isSelected))
            }
            rest += next.children
        }
        return found.sorted {
            abs($0.frame.midY - $1.frame.midY) > 10 ? $0.frame.midY < $1.frame.midY : $0.frame.midX < $1.frame.midX
        }
    }

    /// The colour dots in the option pill.
    private func pillColors() -> [Seen] {
        let all = buttons()
        guard let last = all.first(where: { $0.label.hasPrefix("Thickness 3") }),
              let more = all.first(where: { $0.label == "More colours" }) else { return [] }
        return all.filter {
            abs($0.middle.y - more.middle.y) < 10 && $0.middle.x > last.frame.maxX && $0.middle.x < more.frame.minX
        }
    }

    /// Where the title of the quick colours is. They are below it, the presets above.
    private var quickTitle: CGRect {
        let title = app.staticTexts["Quick colours"].firstMatch
        return title.exists ? title.frame : .zero
    }

    private func belowTitle() -> [Seen] {
        let title = quickTitle
        guard title != .zero else { return [] }
        return buttons().filter {
            $0.middle.y > title.maxY && $0.middle.y < title.maxY + 110
                && $0.middle.x > title.minX - 10 && $0.middle.x < title.minX + 290
        }
    }

    private func quickColors() -> [Seen] { belowTitle().filter { !$0.label.hasPrefix("Remove ") } }
    private func badges() -> [Seen] { belowTitle().filter { $0.label.hasPrefix("Remove ") } }

    private func presetColors() -> [Seen] {
        let title = quickTitle
        let tabs = app.buttons["Presets"].firstMatch
        guard title != .zero, tabs.exists else { return [] }
        let top = tabs.frame.maxY
        return buttons().filter {
            $0.middle.y > top && $0.middle.y < title.minY
                && $0.middle.x > title.minX - 10 && $0.middle.x < title.minX + 290
        }
    }

    private func thickness(_ number: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Thickness \(number)")).firstMatch
    }

    private func openSettings(of pen: String) {
        let button = app.buttons[pen].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "there is no \(pen)")
        if !button.isSelected {
            button.tap()
            pause()
        }
        button.tap()
        XCTAssertTrue(app.sliders["Stabilisation"].waitForExistence(timeout: 5), "settings of \(pen) open")
    }

    /// Taps beside a popover, high up, where no keyboard can be.
    private func closePopover(showing content: XCUIElement) {
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.04)).tap()
        XCTAssertTrue(content.waitForNonExistence(timeout: 5), "the popover closes")
        pause()
    }

    private func closeColours() { closePopover(showing: app.staticTexts["Quick colours"]) }

    private func isOn(_ title: String) -> Bool { app.switches[title].firstMatch.value as? String == "1" }

    /// The switch itself sits at the end of its row.
    private func flip(_ title: String) {
        app.switches[title].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        pause()
    }

    private func openCustom() {
        tap("More colours")
        tap("Custom")
        XCTAssertTrue(app.textFields["Hex value"].waitForExistence(timeout: 5))
    }

    private func enterHex(_ text: String) {
        let field = app.textFields["Hex value"]
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + text)
    }

    private func isColor(_ state: AppState, _ red: Int, _ green: Int, _ blue: Int) -> Bool {
        state.color.contains("red: \(red).0, green: \(green).0, blue: \(blue).0")
    }

    /// The simulator cannot squeeze. This sample starts with the palette open and the shape tool in hand.
    private func openPalette() {
        app.terminate()
        startDemo("dark", ["-reset", "YES"])
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5), "the palette is open")
        pause()
    }

    private func palette() -> [Seen] {
        let all = buttons()
        guard let middle = all.first(where: { $0.label == "Close" })?.middle else { return [] }
        return all.filter { hypot($0.middle.x - middle.x, $0.middle.y - middle.y) < 130 }
    }

    private func pressInPalette(_ isWanted: (String) -> Bool) {
        guard let button = palette().first(where: { isWanted($0.label) }) else {
            return XCTFail("the palette lacks it: \(palette().map(\.label))")
        }
        press(button)
        pause()
    }
}
