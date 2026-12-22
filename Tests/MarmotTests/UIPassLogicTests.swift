import XCTest
@testable import Marmot

/// Pure logic added for the 1.1 UI pass: category selection, history runs,
/// launchctl command strings, label contrast, and palette selection.
final class UIPassLogicTests: XCTestCase {

    // MARK: - Cleanup selection

    private func category(_ id: String, items: Int) -> CleanupCategory {
        var cat = CleanupCategory(id: id, name: id, icon: "circle", explanation: "")
        cat.items = (0..<items).map { index in
            ChangeItem(target: "/tmp/\(id)-\(index)", action: .moveToTrash)
        }
        return cat
    }

    func testTrashIsNotPreselected() {
        let selected = CleanupSelection.defaults(for: [
            category("usercache", items: 2),
            category("trash", items: 4)
        ])
        XCTAssertEqual(selected, ["usercache"])
    }

    func testRescanKeepsTouchedChoices() {
        let categories = [
            category("usercache", items: 2),
            category("logs", items: 1),
            category("trash", items: 3)
        ]
        let next = CleanupSelection.afterScan(
            previous: ["logs", "trash"],
            touched: ["usercache", "trash"],
            categories: categories)
        XCTAssertEqual(next, ["logs", "trash"])
    }

    func testUntouchedEmptyCategoryStaysOff() {
        let next = CleanupSelection.afterScan(
            previous: [],
            touched: [],
            categories: [category("usercache", items: 0), category("logs", items: 1)])
        XCTAssertEqual(next, ["logs"])
    }

    func testTouchedEmptyCategoryIsDroppedAfterRescan() {
        let next = CleanupSelection.afterScan(
            previous: ["trash", "logs"],
            touched: ["trash"],
            categories: [category("trash", items: 0), category("logs", items: 1)])
        XCTAssertEqual(next, ["logs"])
    }

    // MARK: - History grouping

    func testGroupsByRunID() {
        let run = "run-1"
        let a = LogEntry(date: Date(timeIntervalSince1970: 10), source: "Cleanup",
                         dryRun: false, action: "Move to Trash", target: "/a",
                         sizeBytes: 1, outcome: "Done", runID: run)
        let b = LogEntry(date: Date(timeIntervalSince1970: 11), source: "Cleanup",
                         dryRun: false, action: "Move to Trash", target: "/b",
                         sizeBytes: 1, outcome: "Done", runID: run)
        let c = LogEntry(date: Date(timeIntervalSince1970: 20), source: "Cleanup",
                         dryRun: false, action: "Move to Trash", target: "/c",
                         sizeBytes: 1, outcome: "Done", runID: "run-2")
        let runs = HistoryGrouping.runs(from: [c, b, a])
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs[0].entries.map(\.target), ["/c"])
        XCTAssertEqual(runs[1].entries.map(\.target), ["/a", "/b"])
    }

    func testLegacyLinesWithoutRunIDStillDecodeAndGroup() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","date":"2026-01-02T03:04:05Z",\
        "source":"Cleanup","dryRun":false,"action":"Move to Trash","target":"/tmp/a",\
        "sizeBytes":12,"outcome":"Done"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(LogEntry.self, from: Data(json.utf8))
        XCTAssertNil(entry.runID)
        let runs = HistoryGrouping.runs(from: [entry])
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].source, "Cleanup")
    }

    func testSearchMatchesPathOrSource() {
        let entry = LogEntry(date: Date(), source: "Disk Map", dryRun: false,
                             action: "Move to Trash", target: "/Users/me/Documents/a.txt",
                             sizeBytes: 1, outcome: "Done")
        XCTAssertTrue(HistoryGrouping.matches(entry, query: "Documents"))
        XCTAssertTrue(HistoryGrouping.matches(entry, query: "disk"))
        XCTAssertFalse(HistoryGrouping.matches(entry, query: "Caches"))
    }

    // MARK: - launchctl commands

    func testDisableAndEnableCommandsForUserAgent() {
        let item = StartupItem(id: "/tmp/agent.plist", kind: .userAgent, name: "com.example.agent",
                               detail: "", plistPath: "/tmp/agent.plist",
                               runAtLoad: true, keepAlive: false)
        XCTAssertEqual(StartupEngine.disableCommands(for: item, uid: 501), [
            "launchctl bootout gui/501 '/tmp/agent.plist' 2>/dev/null; true",
            "launchctl disable 'gui/501/com.example.agent'"
        ])
        XCTAssertEqual(StartupEngine.enableCommands(for: item, uid: 501), [
            "launchctl enable 'gui/501/com.example.agent'",
            "launchctl bootstrap gui/501 '/tmp/agent.plist'"
        ])
    }

    func testHostileLabelIsQuoted() {
        let item = StartupItem(id: "/tmp/x.plist", kind: .userAgent, name: "x; touch /tmp/pwned",
                               detail: "", plistPath: "/tmp/x.plist", runAtLoad: true, keepAlive: false)
        XCTAssertEqual(StartupEngine.disableCommands(for: item, uid: 501).last,
                       "launchctl disable 'gui/501/x; touch /tmp/pwned'")
    }

    func testDaemonUsesSystemDomain() {
        let item = StartupItem(id: "/Library/LaunchDaemons/com.example.daemon.plist",
                               kind: .systemDaemon, name: "com.example.daemon",
                               detail: "", plistPath: "/Library/LaunchDaemons/com.example.daemon.plist",
                               runAtLoad: true, keepAlive: false)
        XCTAssertEqual(StartupEngine.launchDomain(for: .systemDaemon, uid: 501), "system")
        XCTAssertEqual(StartupEngine.disableCommands(for: item, uid: 501).first,
                       "launchctl bootout system '/Library/LaunchDaemons/com.example.daemon.plist' 2>/dev/null; true")
        let plan = StartupEngine.disablePlan(for: item)
        XCTAssertTrue(plan.items.allSatisfy { $0.action == .runAdminCommand })
    }

    func testLoginItemsHaveNoLaunchctlCommands() {
        let item = StartupItem(id: "login:Foo", kind: .loginItem, name: "Foo",
                               detail: "", plistPath: nil, runAtLoad: true, keepAlive: false)
        XCTAssertTrue(StartupEngine.disableCommands(for: item).isEmpty)
    }

    func testParseDisabledLabels() {
        let text = """
        disabled services = {
            "com.example.off" => true
            "com.example.on" => false
            "com.example.also" => disabled
        }
        """
        XCTAssertEqual(StartupEngine.parseDisabledLabels(text),
                       ["com.example.off", "com.example.also"])
    }

    // MARK: - Label color

    func testDarkTextOnLightFill() {
        let yellow = Contrast.RGB(r: 1, g: 0.92, b: 0.23)
        XCTAssertTrue(Contrast.prefersDarkLabel(on: yellow))
    }

    func testLightTextOnDarkFill() {
        let navy = Contrast.RGB(r: 0.05, g: 0.08, b: 0.25)
        XCTAssertFalse(Contrast.prefersDarkLabel(on: navy))
    }

    func testTreemapPinkKeepsReadableLabelInDarkMode() {
        // Matches the system pink used by treemap file cells.
        let pink = Contrast.RGB(r: 1, g: 0.216, b: 0.373)
        let shown = Contrast.composite(fill: pink, opacity: 0.94, over: Contrast.darkBackground)
        let label = Contrast.prefersDarkLabel(on: shown) ? Contrast.darkLabel : Contrast.lightLabel
        XCTAssertGreaterThanOrEqual(Contrast.contrastRatio(label, shown), 4.5)
    }

    // MARK: - Palette selection

    func testPaletteMoveStaysInRange() {
        XCTAssertEqual(PaletteSelection.move(0, delta: -1, count: 5), 0)
        XCTAssertEqual(PaletteSelection.move(0, delta: 1, count: 5), 1)
        XCTAssertEqual(PaletteSelection.move(4, delta: 1, count: 5), 4)
        XCTAssertEqual(PaletteSelection.clamp(9, count: 3), 2)
        XCTAssertEqual(PaletteSelection.clamp(0, count: 0), 0)
    }
}
