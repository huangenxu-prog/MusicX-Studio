import XCTest

final class StudioUITests: XCTestCase {
    @MainActor func testPublishedHomeSurvivesOfflineRelaunchInBothThemes() async throws {
        for theme in ["classic", "light"] {
            let app = XCUIApplication()
            let base = "https://127.0.0.1:18734/" + UUID().uuidString
            app.launchArguments = ["-studioServer", base, "-musicx.appearance", theme]
            app.launch()
            func section(_ revision: Int) -> XCUIElement {
                app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "StudioFixtureSection" + String(revision))).firstMatch
            }
            XCTAssertTrue(section(1).waitForExistence(timeout: 20), app.debugDescription)
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "StudioFixtureTrack")).firstMatch
            XCTAssertTrue(row.exists, app.debugDescription)
            let (_, publication) = try await URLSession.shared.data(from: URL(string: base + "/publish")!)
            XCTAssertEqual((publication as? HTTPURLResponse)?.statusCode, 204)
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(section(2).waitForExistence(timeout: 20), app.debugDescription)
            let (_, response) = try await URLSession.shared.data(from: URL(string: base + "/offline")!)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
            app.terminate()
            app.launch()
            XCTAssertTrue(section(2).waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(row.exists)
            app.terminate()
        }
    }
}
