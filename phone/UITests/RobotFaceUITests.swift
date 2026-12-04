import XCTest

final class RobotFaceUITests: XCTestCase {
    @MainActor
    func testLandscapeStageAndConnectionSettings() {
        let app = launchPet()
        let stage = element("pet.stage", in: app)
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        XCTAssertEqual(stage.label, "VPet 桌宠")
        assertStageFillsScreen(in: app)
        XCTAssertFalse(app.buttons["pet.settings"].exists)

        openInteractionMenu(in: app)
        scrollToButton("pet.settings", in: app).tap()
        XCTAssertTrue(app.navigationBars["连接设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["WebSocket 地址"].exists)
        XCTAssertTrue(app.secureTextFields["配对令牌"].exists)
        app.buttons["关闭"].tap()
        if app.buttons["pet.dismiss"].exists { app.buttons["pet.dismiss"].tap() }

        XCTAssertTrue(stage.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        attachScreenshot("vpet-landscape-stage")
    }

    @MainActor
    func testChooseSleepThenRespondToTouch() {
        let app = launchPet()
        chooseAction("sleep", in: app)
        expectActivity("睡觉", in: app)
        attachScreenshot("vpet-sleep")

        openInteractionMenu(in: app)
        scrollToButton("pet.touch", in: app).tap()
        expectActivity("摸头", in: app)
        XCTAssertTrue(element("pet.stage", in: app).exists)
        attachScreenshot("vpet-touch")
    }

    @MainActor
    func testPauseAndResumeActivity() {
        let app = launchPet()
        chooseAction("sleep", in: app)
        expectActivity("睡觉", in: app)

        openInteractionMenu(in: app)
        let pause = scrollToButton("pet.pause", in: app)
        XCTAssertEqual(pause.label, "暂停活动")
        pause.tap()
        expectActivity("已暂停", in: app)
        XCTAssertTrue(element("pet.stage", in: app).exists)
        attachScreenshot("vpet-paused")

        openInteractionMenu(in: app)
        _ = scrollToButton("pet.pause", in: app)
        XCTAssertEqual(pause.label, "继续活动")
        pause.tap()
        expectActivity("睡觉", in: app)
        XCTAssertTrue(element("pet.stage", in: app).exists)
    }

    @MainActor
    func testStageSurvivesBackgroundAndForeground() {
        let app = launchPet()
        chooseAction("sleep", in: app)
        expectActivity("睡觉", in: app)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
        app.activate()

        XCTAssertTrue(element("pet.stage", in: app).waitForExistence(timeout: 8))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        expectActivity("睡觉", in: app)
        chooseAction("idle", in: app)
        expectActivity("待机", in: app)
        attachScreenshot("vpet-after-background")
    }

    @MainActor
    func testClimbAndPortraitHoldKeepStageFullScreen() {
        let app = launchPet()
        openInteractionMenu(in: app)
        scrollToButton("pet.performance.climb-left", in: app).tap()
        expectActivity("左侧爬墙", in: app)
        // Allow the actual walking and climbing choreography to reach the wall.
        let reachedWall = expectation(description: "Climb presentation reaches the wall")
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { reachedWall.fulfill() }
        wait(for: [reachedWall], timeout: 8)
        expectActivity("左侧爬墙", in: app)
        attachScreenshot("vpet-climb")

        XCUIDevice.shared.orientation = .portrait
        assertStageFillsScreen(in: app)
        attachScreenshot("vpet-portrait-held")
        openInteractionMenu(in: app)
        scrollToButton("pet.dismiss", in: app).tap()
        assertStageFillsScreen(in: app)
    }

    @MainActor
    func testInteractionMenuControlsRemainUsable() {
        let app = launchPet()
        openInteractionMenu(in: app)
        attachScreenshot("vpet-interaction-menu")
        assertPrimaryControlsVisible(in: app)
        app.buttons["pet.dismiss"].tap()
        assertStageFillsScreen(in: app)
        attachScreenshot("vpet-layout")
    }

    @MainActor
    func testCompletePerformanceMenuAndDrag() {
        let app = launchPet()
        openInteractionMenu(in: app)
        XCTAssertTrue(app.buttons["pet.stop"].exists)
        for id in ["all", "boundary-tour", "climb-top-right", "walk-fast-left", "hide-right", "water", "bubbles", "touch-body", "lift", "music"] {
            XCTAssertTrue(scrollToButton("pet.performance." + id, in: app).isHittable)
        }
        app.buttons["pet.dismiss"].tap()
        openInteractionMenu(in: app)
        scrollToButton("pet.performance.bubbles", in: app).tap()
        expectActivity("吹泡泡", in: app)
        attachScreenshot("vpet-bubbles")
        openInteractionMenu(in: app)
        app.buttons["pet.stop"].tap()
        expectActivity("待机", in: app)
        let stage = element("pet.stage", in: app)
        stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.6, thenDragTo: stage.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.3)))
        expectActivity("放下", in: app)
        attachScreenshot("vpet-drop")
    }

    @MainActor
    func testHeadAndBodyRegions() {
        let app = launchPet()
        let stage = element("pet.stage", in: app)
        stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        expectActivity("摸身体", in: app)
        openInteractionMenu(in: app)
        app.buttons["pet.stop"].tap()
        expectActivity("待机", in: app)
        stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        expectActivity("摸头", in: app)
    }

    @MainActor
    func testFullNativeSuiteCompletesEveryAction() {
        let app = launchPet()
        openInteractionMenu(in: app)
        scrollToButton("pet.performance.all", in: app).tap()
        expectActivity("左侧爬墙", in: app)
        let expected: Set<String> = ["左侧爬墙", "顶部向左", "左侧下落", "向左走路", "向左快走", "左侧躲藏探出",
            "右侧爬墙", "顶部向右", "右侧下落", "向右走路", "向右快走", "右侧躲藏探出",
            "跳绳", "蹲坐与起身", "擦玻璃", "玩水", "吹泡泡", "摸头", "摸身体", "提起与放下", "开心", "随音乐摆动"]
        var seen = Set<String>()
        let stage = element("pet.stage", in: app)
        let completed = NSPredicate { _, _ in
            let label = stage.value as? String ?? ""
            if expected.contains(label), seen.insert(label).inserted {
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "native-suite-" + label; shot.lifetime = .keepAlways; self.add(shot)
            }
            return label == "待机"
        }
        wait(for: [XCTNSPredicateExpectation(predicate: completed, object: stage)], timeout: 200)
        XCTAssertEqual(seen, expected, "Every actual native performance must render before the suite completes")
        XCTAssertFalse(element("pet.resourceError", in: app).exists)
    }

    @MainActor
    func testLongDragStaysHeldUntilFingerReleases() {
        let app = launchPet()
        let stage = element("pet.stage", in: app)
        // Longer than the first 22.25-second raised loop. The pet must remain
        // held and still execute the actual drop when the finger releases.
        stage.coordinate(withNormalizedOffset: CGVector(dx:0.5,dy:0.4))
            .press(forDuration:25,thenDragTo:stage.coordinate(withNormalizedOffset:CGVector(dx:0.65,dy:0.3)))
        expectActivity("放下",in:app)
        attachScreenshot("vpet-long-hold-release")
    }

    @MainActor
    private func launchPet() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        // Never use the saved pairing or send a state event to a real Brain.
        app.launchEnvironment["ROBOT_URL"] = "ws://127.0.0.1:1/face"
        app.launchEnvironment["ROBOT_TOKEN"] = "vpet-isolated-ui-test"
        app.launchEnvironment["ROBOT_SAVE_PAIRING"] = "0"
        app.launchEnvironment["ROBOT_TRACKING"] = "0"
        app.launchEnvironment["ROBOT_OFFLINE"] = "1"
        app.launchEnvironment["ROBOT_PET_AUTONOMY"] = "0"
        app.launch()
        XCTAssertTrue(element("pet.stage", in: app).waitForExistence(timeout: 10))
        expectActivity("待机", in: app)
        return app
    }

    @MainActor
    private func chooseAction(_ action: String, in app: XCUIApplication) {
        openInteractionMenu(in: app)
        let choice = scrollToButton("pet.action." + action, in: app)
        choice.tap()
        XCTAssertTrue(element("pet.stage", in: app).exists)
    }

    @MainActor
    private func expectActivity(_ text: String, in app: XCUIApplication) {
        let stage = element("pet.stage", in: app)
        // Reading an existing element immediately matters for short reactions:
        // waitForExistence + predicate polling can outlast the whole animation.
        if stage.exists && (stage.value as? String)?.contains(text) == true { return }
        let expected = NSPredicate(format: "value CONTAINS %@", text)
        let change = XCTNSPredicateExpectation(predicate: expected, object: stage)
        wait(for: [change], timeout: 5)
    }

    @MainActor
    private func openInteractionMenu(in app: XCUIApplication) {
        let stage = element("pet.stage", in: app)
        XCTAssertTrue(stage.exists)
        stage.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.15)).tap()
        XCTAssertTrue(app.buttons["pet.dismiss"].waitForExistence(timeout: 5))
        let hierarchy = app.debugDescription
        print("VPET_MENU_AX_BEGIN\n" + hierarchy + "\nVPET_MENU_AX_END")
        let attachment = XCTAttachment(string: hierarchy)
        attachment.name = "vpet-interaction-accessibility"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func assertPrimaryControlsVisible(in app: XCUIApplication) {
        let bounds = app.frame.insetBy(dx: -1, dy: -1)
        let controls = ["pet.touch", "pet.walk", "pet.pause", "pet.settings", "pet.dismiss"]
        for identifier in controls {
            let button = scrollToButton(identifier, in: app)
            XCTAssertTrue(button.exists, identifier)
            XCTAssertTrue(button.isHittable, identifier)
            if identifier != "pet.dismiss" {
                let visibleTarget = bounds.intersection(button.frame)
                XCTAssertGreaterThanOrEqual(visibleTarget.width, 44, identifier)
                XCTAssertGreaterThanOrEqual(visibleTarget.height, 44, identifier)
            }
        }
    }

    @MainActor
    private func scrollToButton(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let button = element(identifier, in: app)
        let scrollable: XCUIElement
        if app.collectionViews.firstMatch.exists {
            scrollable = app.collectionViews.firstMatch
        } else if app.tables.firstMatch.exists {
            scrollable = app.tables.firstMatch
        } else if app.scrollViews.firstMatch.exists {
            scrollable = app.scrollViews.firstMatch
        } else {
            scrollable = app
        }
        for _ in 0..<40 {
            if button.exists && button.isHittable { return button }
            if button.exists && !button.frame.isEmpty && button.frame.midY < scrollable.frame.minY {
                scrollable.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                    .press(forDuration: 0.1, thenDragTo: scrollable.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
            } else {
                scrollable.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                    .press(forDuration: 0.1, thenDragTo: scrollable.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            }
        }
        XCTFail("Could not scroll to menu control: " + identifier)
        return button
    }

    @MainActor
    private func assertStageFillsScreen(in app: XCUIApplication) {
        let stageElement = element("pet.stage", in: app)
        let settled = NSPredicate { _, _ in
            let frame = stageElement.frame, window = app.frame
            return abs(frame.minX-window.minX)<1 && abs(frame.minY-window.minY)<1 &&
                   abs(frame.width-window.width)<1 && abs(frame.height-window.height)<1
        }
        wait(for: [XCTNSPredicateExpectation(predicate: settled, object: stageElement)], timeout: 5)
        let stage = stageElement.frame
        XCTAssertEqual(stage.minX, app.frame.minX, accuracy: 1)
        XCTAssertEqual(stage.minY, app.frame.minY, accuracy: 1)
        XCTAssertEqual(stage.width, app.frame.width, accuracy: 1)
        XCTAssertEqual(stage.height, app.frame.height, accuracy: 1)
    }

    @MainActor
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
