import XCTest
@testable import Marmot

final class FullDiskAccessProbeTests: XCTestCase {

    func testAnyReadableProbeMeansGranted() {
        let probes = ["/a", "/b", "/c"]
        XCTAssertTrue(Permissions.hasFullDiskAccess(probes: probes) { $0 == "/c" })
        XCTAssertFalse(Permissions.hasFullDiskAccess(probes: probes) { _ in false })
    }

    func testPerUserTCCDatabaseIsNotTheOnlyProbe() {
        // macOS 27 refuses ~/Library/.../TCC.db even with Full Disk Access.
        let userTCC = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        XCTAssertFalse(Permissions.fullDiskAccessProbes.contains(userTCC))
        XCTAssertGreaterThan(Permissions.fullDiskAccessProbes.count, 1)
    }

    func testCanReadSeesFilesAndFolders() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("marmot-fda-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("f.txt")
        try Data("x".utf8).write(to: file)
        XCTAssertTrue(Permissions.canRead(dir.path))
        XCTAssertTrue(Permissions.canRead(file.path))
        XCTAssertFalse(Permissions.canRead(dir.appendingPathComponent("missing").path))
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: dir.path)
        XCTAssertFalse(Permissions.canRead(link.path))
    }
}
