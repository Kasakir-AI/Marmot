import XCTest
import Darwin
@testable import Marmot

/// Safety, uninstall, and executor fixes: home Applications, purge roots,
/// remnant matching, retries, cancellation, hardlinks, and AppleScript argv.
final class EngineSafetyFixTests: XCTestCase {

    private var directory: URL!
    private var root: String { directory.path }
    private var savedWhitelist: [String] = []
    private var savedLogURL: URL!
    private let home = SafetyRules.home

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("marmot-safety-fix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        savedWhitelist = SafetyRules.whitelist
        SafetyRules.whitelist = []
        savedLogURL = OperationLog.shared.fileURL
        OperationLog.shared.fileURL = directory.appendingPathComponent("test-log.jsonl")
    }

    override func tearDownWithError() throws {
        SafetyRules.whitelist = savedWhitelist
        OperationLog.shared.fileURL = savedLogURL
        try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                               ofItemAtPath: root + "/locked")
        try? FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func makeDir(_ rel: String) throws -> String {
        let path = root + "/" + rel
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    @discardableResult
    private func makeFile(_ rel: String, _ data: Data = Data([1, 2, 3])) throws -> String {
        let path = root + "/" + rel
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    // MARK: - ~/Applications

    func testHomeApplicationsAllowsOnlyAppBundles() {
        XCTAssertTrue(SafetyRules.appLocations.contains(home + "/Applications"))
        XCTAssertTrue(SafetyRules.allowedRoots.contains(home + "/Applications"))
        XCTAssertFalse(SafetyRules.isSafeToRemove(home + "/Applications"))
        XCTAssertTrue(SafetyRules.isSafeToRemove(home + "/Applications/Tool.app"))
        XCTAssertTrue(SafetyRules.isSafeToRemove(home + "/Applications/Vendor/Tool.app"))
        XCTAssertFalse(SafetyRules.isSafeToRemove(home + "/Applications/readme.txt"))
        XCTAssertFalse(SafetyRules.isSafeToRemove(home + "/Applications/Vendor"))
        XCTAssertFalse(SafetyRules.isSafeToRemove(home + "/Applications/Vendor/notes.txt"))
    }

    // MARK: - Roots and purge validation

    func testSymlinkedRootIsRefused() throws {
        let real = try makeDir("real-root")
        try makeFile("real-root/file.txt")
        let link = root + "/linked-root"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real)
        XCTAssertFalse(SafetyRules.isAcceptableExtraRoot(link))
        XCTAssertFalse(SafetyRules.isSafeToRemove(link + "/file.txt", extraRoots: [link]))
        XCTAssertTrue(SafetyRules.isSafeToRemove(real + "/file.txt", extraRoots: [real]))
    }

    func testLstatFailureFailsClosed() throws {
        let locked = try makeDir("locked")
        try makeFile("locked/inner/file.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        XCTAssertTrue(SafetyRules.traversesSymlink(locked + "/inner/file.txt", below: root),
                      "an lstat error other than a missing component must refuse the path")
        XCTAssertFalse(SafetyRules.isSafeToRemove(locked + "/inner/file.txt", extraRoots: [root]))
    }

    func testPurgeRootValidation() {
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot("/"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot("~"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot(home))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot(home + "/Library"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot("/Applications"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot("/Library"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot("/private"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot("/Users/Shared"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot("/System/Library"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot(home + "/Projects/./x"))
        XCTAssertFalse(SafetyRules.isAcceptablePurgeRoot(""))
        XCTAssertTrue(SafetyRules.isAcceptablePurgeRoot(home + "/Projects"))
        XCTAssertTrue(SafetyRules.isAcceptablePurgeRoot(home + "/Documents/GitHub"))
    }

    func testDirectoryContainingPhotoLibraryIsRefused() throws {
        let folder = try makeDir("album")
        try makeDir("album/Photos Library.photoslibrary")
        XCTAssertFalse(SafetyRules.isSafeToRemove(folder, extraRoots: [root]))
        XCTAssertTrue(SafetyRules.isSafeToRemove(try makeFile("plain.txt"), extraRoots: [root]))
    }

    func testNestedPhotoLibraryTwoLevelsDownIsRefused() throws {
        let folder = try makeDir("Backups")
        try makeDir("Backups/2025/Photos Library.photoslibrary")
        XCTAssertFalse(SafetyRules.isSafeToRemove(folder, extraRoots: [root]))
        XCTAssertTrue(SafetyRules.isSafeToRemove(try makeDir("BackupsEmpty"), extraRoots: [root]))
    }

    func testDeepJunkFolderStaysCleanableButDeepUserFolderFailsClosed() throws {
        _ = try makeDir("node_modules/" + String(repeating: "d/", count: 15) + "x")
        // Temp lives under /private/var/folders, an allowed cleanup root.
        let real = root.hasPrefix("/var/") ? "/private" + root : root
        let folder = real + "/node_modules"
        XCTAssertTrue(SafetyRules.isSafeToRemove(folder))
        XCTAssertFalse(SafetyRules.isSafeToRemove(folder, extraRoots: [real]))
    }

    // MARK: - Remnant matching

    func testRemnantMatchingBoundaries() {
        let id = "com.vendor.app"
        XCTAssertNotNil(UninstallEngine.remnantMatch(name: "com.vendor.app", bundleID: id,
                                                     appName: "Vendor", group: "Preferences"))
        XCTAssertNotNil(UninstallEngine.remnantMatch(name: "TEAM.com.vendor.app", bundleID: id,
                                                     appName: "Vendor", group: "Group Containers"))
        XCTAssertNil(UninstallEngine.remnantMatch(name: "Vendor", bundleID: id,
                                                  appName: "Vendor", group: "Preferences"))
        XCTAssertEqual(UninstallEngine.remnantMatch(name: "Vendor", bundleID: id,
                                                    appName: "Vendor", group: "Application Support")?.nameOnly, true)
        XCTAssertEqual(UninstallEngine.remnantMatch(name: "Vendor", bundleID: id,
                                                    appName: "Vendor", group: "Caches")?.nameOnly, true)
        XCTAssertNil(UninstallEngine.remnantMatch(name: "VendorHelper", bundleID: id,
                                                  appName: "Vendor", group: "Application Support"))

        XCTAssertFalse(UninstallEngine.launchItemMatches(name: "com.vendor.app", bundleID: id))
        XCTAssertTrue(UninstallEngine.launchItemMatches(name: "com.vendor.app.plist", bundleID: id))
        XCTAssertTrue(UninstallEngine.launchItemMatches(name: "com.vendor.app.helper.plist", bundleID: id))
        XCTAssertTrue(UninstallEngine.launchItemMatches(name: "com.other.com.vendor.app.agent.plist", bundleID: id))
        XCTAssertFalse(UninstallEngine.launchItemMatches(name: "com.vendor.application.plist", bundleID: id))
        XCTAssertFalse(UninstallEngine.launchItemMatches(name: "notcom.vendor.app.plist", bundleID: id))
        XCTAssertFalse(UninstallEngine.launchItemMatches(name: "com.vendor.appstore.plist", bundleID: id))
        XCTAssertFalse(UninstallEngine.launchItemMatches(
            name: "com.vendor.app.x;fi;id>/tmp/pwned;if true;then :", bundleID: id))
    }

    func testSystemItemRemovalCommandQuotesExtensionAndDoesNotFollowSymlinks() {
        let path = "/Library/LaunchDaemons/com.example.daemon.plist"
        let command = StartupEngine.systemItemRemovalCommand(for: path)
        let quotedPath = Shell.quoted(path)
        XCTAssertTrue(command.contains("[ -e \"$dest\" ] || [ -L \"$dest\" ]"))
        XCTAssertTrue(command.contains("[ ! -e \(quotedPath) ] && [ ! -L \(quotedPath) ]"))
        XCTAssertTrue(command.contains("chown -h \(getuid()):\(getgid()) \"$dest\""))
        XCTAssertTrue(command.contains(Shell.quoted(".plist")))
        XCTAssertFalse(command.contains("chown \(getuid()):\(getgid()) \"$dest\""))

        let hostile = "/Library/LaunchAgents/com.vendor.app.plist;id"
        let hostileCommand = StartupEngine.systemItemRemovalCommand(for: hostile)
        XCTAssertTrue(hostileCommand.contains(Shell.quoted(".plist;id")))
        XCTAssertFalse(hostileCommand.contains(".plist;id; fi"))
    }

    // MARK: - Executor

    func testPermanentDeleteRefusedWhenUserFilesAllowed() async throws {
        let file = try makeFile("dup.bin")
        let item = ChangeItem(target: file, action: .deletePermanently)
        let plan = ChangePlan(title: "t", source: "Test", items: [item])
        let result = await PlanExecutor.execute(plan, dryRun: false, allowUserFiles: true, extraRoots: [root])
        XCTAssertEqual(result.results.first?.outcome, .skippedUnsafe)
        XCTAssertTrue(SafetyRules.itemExists(file))
    }

    func testBrokenSymlinkCanBeRemoved() async throws {
        let link = root + "/broken"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: root + "/missing-target")
        XCTAssertFalse(FileManager.default.fileExists(atPath: link))
        XCTAssertTrue(SafetyRules.itemExists(link))
        let plan = ChangePlan(title: "t", source: "Test",
                              items: [ChangeItem(target: link, action: .moveToTrash)])
        let result = await PlanExecutor.execute(plan, dryRun: false, extraRoots: [root])
        XCTAssertEqual(result.results.first?.outcome, .done)
        XCTAssertFalse(SafetyRules.itemExists(link))
    }

    func testCancellationMarksRemainingItems() async throws {
        let first = try makeFile("a.txt")
        let second = try makeFile("b.txt")
        let plan = ChangePlan(title: "t", source: "Test", items: [
            ChangeItem(target: first, action: .moveToTrash),
            ChangeItem(target: second, action: .moveToTrash)
        ])
        let result = await PlanExecutor.execute(plan, dryRun: true, extraRoots: [root],
                                                isCancelled: { true })
        XCTAssertEqual(result.results.map(\.outcome), [.cancelled, .cancelled])
        XCTAssertEqual(ItemOutcome.cancelled.rawValue, "Cancelled")
    }

    func testFailedItemsPlanKeepsOnlyFailures() {
        let failed = ChangeItem(target: "/tmp/a", action: .moveToTrash, risk: .high)
        let done = ChangeItem(target: "/tmp/b", action: .moveToTrash)
        let result = ExecutionResult(planTitle: "Uninstall", dryRun: false, results: [
            ItemResult(item: failed, outcome: .failed),
            ItemResult(item: done, outcome: .done)
        ])
        let retry = result.failedItemsPlan()
        XCTAssertEqual(retry.items.map(\.target), ["/tmp/a"])
        XCTAssertTrue(retry.items[0].isSelected)
    }

    func testContainerRetryDecision() {
        let container = home + "/Library/Containers/com.vendor.app"
        let group = home + "/Library/Group Containers/TEAM.com.vendor.app"
        XCTAssertTrue(PlanExecutor.shouldRetryContainerFailure(
            path: container, permissionError: true, removedAppBundle: true))
        XCTAssertTrue(PlanExecutor.shouldRetryContainerFailure(
            path: group, permissionError: true, removedAppBundle: true))
        XCTAssertFalse(PlanExecutor.shouldRetryContainerFailure(
            path: container, permissionError: true, removedAppBundle: false))
        XCTAssertFalse(PlanExecutor.shouldRetryContainerFailure(
            path: container, permissionError: false, removedAppBundle: true))
        XCTAssertFalse(PlanExecutor.shouldRetryContainerFailure(
            path: home + "/Library/Caches/com.vendor.app", permissionError: true, removedAppBundle: true))
        XCTAssertEqual(PlanExecutor.containerRetryDelays, [1, 2, 3])
    }

    // MARK: - Duplicates and AppleScript argv

    func testHardlinkedFilesAreNotTreatedAsDuplicates() throws {
        let original = try makeFile("orig.bin", Data(repeating: 7, count: 2048))
        let linked = root + "/link.bin"
        XCTAssertEqual(link(original, linked), 0)
        XCTAssertFalse(DuplicateEngine.filesAreIdentical(original, linked))
        let copy = try makeFile("copy.bin", Data(repeating: 7, count: 2048))
        XCTAssertTrue(DuplicateEngine.filesAreIdentical(original, copy))
    }

    func testSymlinkIsNotADuplicate() throws {
        let original = try makeFile("orig.bin", Data([9, 9, 9]))
        let symlink = root + "/sym.bin"
        try FileManager.default.createSymbolicLink(atPath: symlink, withDestinationPath: original)
        XCTAssertFalse(DuplicateEngine.filesAreIdentical(original, symlink))
    }

    func testAppleScriptArgumentsStayOutOfTheSource() {
        let bundleID = "com.evil.app\" to quit\n do shell script \"id"
        let quit = Shell.osascriptArguments(script: Shell.quitAppScript, arguments: [bundleID])
        XCTAssertEqual(quit.first, "-e")
        XCTAssertEqual(quit.last, bundleID)
        XCTAssertFalse(Shell.quitAppScript.contains(bundleID))
        XCTAssertTrue(Shell.quitAppScript.contains("item 1 of argv"))

        let path = "/tmp/file\" as alias\n do shell script \"id"
        let finder = PlanExecutor.finderTrashArguments(for: path)
        XCTAssertEqual(finder, ["-e", Shell.finderTrashScript, path])
        XCTAssertFalse(Shell.finderTrashScript.contains(path))

        let command = "mv /Library/LaunchDaemons/x.plist /tmp"
        let admin = Shell.osascriptArguments(script: Shell.adminScript, arguments: [command])
        XCTAssertEqual(admin.last, command)
        XCTAssertTrue(Shell.adminScript.contains("item 1 of argv"))
        XCTAssertFalse(Shell.adminScript.contains(command))

        let login = Shell.osascriptCommand(script: Shell.deleteLoginItemScript, arguments: ["App Name"])
        XCTAssertTrue(login.contains(Shell.quoted("App Name")))
        XCTAssertFalse(Shell.deleteLoginItemScript.contains("App Name"))
    }

    func testTimeCapsuleCommandReplacesDestination() {
        let command = UninstallEngine.timeCapsuleCommand(
            destination: "/tmp/Cap.zip", paths: ["/Applications/Tool.app"])
        XCTAssertTrue(command.contains("rm -f "))
        XCTAssertTrue(command.contains("/usr/bin/ditto -c -k --sequesterRsrc --keepParent"))
        XCTAssertFalse(command.contains("zip -qry"))

        let multi = UninstallEngine.timeCapsuleCommand(
            destination: "/tmp/Cap.zip",
            paths: ["/Applications/Tool.app", "/tmp/data"])
        XCTAssertTrue(multi.contains("STAGE_ROOT=$(mktemp -d)"))
        XCTAssertTrue(multi.contains("trap 'rm -rf \"$STAGE_ROOT\"' EXIT"))
        XCTAssertTrue(multi.contains("STAGE=\"$STAGE_ROOT/Capsule\""))
        XCTAssertFalse(multi.contains("rm -rf \"$(dirname \"$STAGE\")\""))
    }

    func testSystemDiagnosticReportsTrashCommandIsQuotedAndBatched() {
        let paths = [
            "/Library/Logs/DiagnosticReports/a.crash",
            "/Library/Logs/DiagnosticReports/b.diag"
        ]
        let command = MaintenanceCatalog.systemDiagnosticReportsTrashCommand(
            paths: paths, uid: 501, gid: 20)
        XCTAssertTrue(command.contains("dest=\(Shell.quoted(SafetyRules.home + "/.Trash/Diagnostic Reports "))$(date +%s).$$"))
        XCTAssertTrue(command.contains("mkdir \"$dest\""))
        XCTAssertTrue(command.contains("mv -n \(Shell.quoted(paths[0])) \"$dest\"/"))
        XCTAssertTrue(command.contains("mv -n \(Shell.quoted(paths[1])) \"$dest\"/"))
        XCTAssertTrue(command.contains("trap 'chown -h -R 501:20 \"$dest\"' EXIT"))
        XCTAssertFalse(command.contains("$HOME"))
        XCTAssertEqual(command.components(separatedBy: "mv -n").count - 1, 2)
    }

    func testBatteryNormalIsHealthy() {
        let report = HealthReport.compute(cpuUsage: 10, memoryUsedPercent: 40, diskUsedPercent: 50,
                                          thermal: .nominal, batteryHealth: "Normal", batteryPresent: true)
        XCTAssertEqual(report.score, 100)
    }
}
