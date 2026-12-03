import XCTest
@testable import Search

/// What an agent did, as a Playwright test (AgentRecorder): how an element
/// is found, keys as Playwright names them, where a dialog's handler goes,
/// and that a secret field's text is never kept.
final class AgentRecorderTests: XCTestCase {
    func testAnElementIsFoundTheWayPlaywrightFindsOne() {
        XCTAssertEqual(AgentRecorder.locator(["testId": "save", "role": "button", "name": "Save"]), #"page.getByTestId("save")"#)
        XCTAssertEqual(AgentRecorder.locator(["role": "button", "name": "Add", "count": 1, "nth": 0]),
                       #"page.getByRole("button", { name: "Add", exact: true })"#)
        XCTAssertEqual(AgentRecorder.locator(["role": "link", "name": "More", "count": 3, "nth": 2]),
                       #"page.getByRole("link", { name: "More", exact: true }).nth(2)"#)
        XCTAssertEqual(AgentRecorder.locator(["role": "heading", "name": String(repeating: "a", count: 160), "cut": true])?
            .contains("exact"), false, "a name cut short matches what it starts with")
        XCTAssertEqual(AgentRecorder.locator(["role": "password", "name": "", "label": "Password"]),
                       #"page.getByLabel("Password", { exact: true })"#)
        XCTAssertEqual(AgentRecorder.locator(["role": "generic", "name": "", "placeholder": "Search"]),
                       #"page.getByPlaceholder("Search", { exact: true })"#)
        XCTAssertEqual(AgentRecorder.locator(["role": "generic", "name": "", "css": "#menu"]), ##"page.locator("#menu")"##)
        XCTAssertNil(AgentRecorder.locator(["role": "generic", "name": ""]))
    }

    func testKeysAsPlaywrightNamesThem() {
        XCTAssertEqual(AgentRecorder.key("enter"), "Enter")
        XCTAssertEqual(AgentRecorder.key("shift+tab"), "Shift+Tab")
        XCTAssertEqual(AgentRecorder.key("ctrl+a"), "Control+a")
        XCTAssertEqual(AgentRecorder.key("alt+arrowleft"), "Alt+ArrowLeft")
        XCTAssertEqual(AgentRecorder.key("shift++"), "Shift++")
    }

    func testASecretFieldsTextIsNeverKept() {
        let step = AgentRecorder.step("type", ["text": "hunter2"], at: ["role": "password", "label": "Password", "secret": true])
        XCTAssertNil(step["text"])
        let code = AgentRecorder.playwright([step], name: "sign in")
        XCTAssertFalse(code.contains("hunter2"))
        XCTAssertTrue(code.contains(#"await page.getByLabel("Password", { exact: true }).fill(process.env.LUN_SECRET_1 ?? '');"#), code)
    }

    func testADialogsHandlerIsSetBeforeTheStepThatOpenedIt() {
        let code = AgentRecorder.playwright([
            ["do": "goto", "url": "http://localhost:3000/"],
            ["do": "click", "at": ["testId": "clear"]],
            ["do": "dialog", "accept": true],
            ["do": "expect", "text": "cleared"],
        ], name: "clears")
        let lines = code.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let handler = lines.firstIndex { $0.hasPrefix("page.once('dialog'") }
        let click = lines.firstIndex { $0.contains("getByTestId(\"clear\").click()") }
        XCTAssertNotNil(handler)
        XCTAssertEqual(handler.map { $0 + 1 }, click, code)
        XCTAssertTrue(code.contains(#"await expect(page.getByText("cleared").first()).toBeVisible();"#), code)
        XCTAssertTrue(code.hasPrefix("// Recorded by Lun"))
        XCTAssertTrue(code.contains(#"test("clears", async ({ page }) => {"#))
    }

    func testDragsAsPlaywrightSays() {
        let onto = AgentRecorder.playwright([["do": "drag", "at": ["testId": "card"], "toAt": ["role": "region", "name": "Done"]]],
                                            name: "moves")
        XCTAssertTrue(onto.contains(#"await page.getByTestId("card").dragTo(page.getByRole("region", { name: "Done", exact: true }));"#), onto)
        let by = AgentRecorder.playwright([["do": "drag", "at": ["role": "slider", "name": "Volume"], "dx": 190.0, "dy": 0.0]],
                                          name: "slides")
        XCTAssertTrue(by.contains("await page.mouse.move(box.x + box.width / 2 + 190.0, box.y + box.height / 2 + 0.0, { steps: 12 });"), by)
        XCTAssertTrue(by.contains("await page.mouse.up();"))
    }

    func testASetupThatChangesNothingSaysNothing() {
        let code = AgentRecorder.playwright([
            ["do": "viewport", "width": 375, "height": 800],
            ["do": "goto", "url": "http://localhost:3000/"],
            ["do": "media", "width": 375, "height": 800, "color_scheme": "dark"],
            ["do": "media", "width": 375, "height": 800, "color_scheme": "dark"],
            ["do": "media", "color_scheme": "dark", "reduced_motion": "reduce"],
            ["do": "media", "width": 1280, "height": 800, "color_scheme": "none"],
        ], name: "set up once")
        XCTAssertEqual(code.components(separatedBy: "setViewportSize({ width: 375").count - 1, 1, code)
        XCTAssertEqual(code.components(separatedBy: "colorScheme: \"dark\"").count - 1, 1, code)
        XCTAssertTrue(code.contains("await page.emulateMedia({ reducedMotion: \"reduce\" });"), "only what changed")
        XCTAssertTrue(code.contains("await page.setViewportSize({ width: 1280, height: 800 });"))
        XCTAssertTrue(code.contains("await page.emulateMedia({ colorScheme: null });"), "put back is a change")
    }

    func testWaitsMocksAndMediaAsPlaywrightSays() {
        XCTAssertEqual(AgentRecorder.expectations(["url": "done?x=1", "gone": true]),
                       [#"await expect(page).not.toHaveURL(new RegExp("done\\?x=1"));"#])
        XCTAssertEqual(AgentRecorder.expectations(["role": "button", "name": "Pay"]),
                       [#"await expect(page.getByRole("button", { name: "Pay" }).first()).toBeVisible();"#])
        // Part of an address, as the page's inspector matches it: "/api/items" isn't /a pattern/flags.
        let failing = AgentRecorder.route(["url": "/api/items", "fail": "Timeout", "times": 1, "method": "POST"])
        XCTAssertEqual(failing.first, #"await page.route((url) => url.href.includes("/api/items"), async (route) => {"#)
        XCTAssertTrue(failing.contains(#"  await route.abort("timedout");"#), "\(failing)")
        XCTAssertTrue(failing.contains(#"  if (route.request().method() !== "POST") return route.fallback();"#))
        XCTAssertEqual(failing.last, "}, { times: 1 });")
        let answered = AgentRecorder.route(["url": "/items\\d+/", "status": 201, "mimeType": "application/json", "body": #"{"ok":true}"#])
        XCTAssertEqual(answered.first, #"await page.route(new RegExp("items\\d+"), async (route) => {"#)
        XCTAssertEqual(AgentRecorder.route(["url": "/API/gi"]).first, #"await page.route(new RegExp("API", "i"), async (route) => {"#)
        XCTAssertTrue(answered.contains(#"  await route.fulfill({ status: 201, contentType: "application/json", body: "{\"ok\":true}" });"#),
                      "\(answered)")
        XCTAssertEqual(AgentRecorder.media(["color_scheme": "dark", "reduced_motion": "none", "width": 375, "height": 800]),
                       ["await page.setViewportSize({ width: 375, height: 800 });",
                        #"await page.emulateMedia({ colorScheme: "dark", reducedMotion: null });"#])
    }
}
