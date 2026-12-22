import Foundation
import Darwin

/// Written from exactly one drain thread, read only after the group waits.
private final class DataBox: @unchecked Sendable {
    var data = Data()
}

enum Shell {
    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
        var succeeded: Bool { status == 0 }
    }

    /// AppleScript that quits an app by bundle ID. The ID is argv item 1.
    static let quitAppScript = """
        on run argv
        tell application id (item 1 of argv) to quit
        end run
        """

    /// AppleScript that deletes a login item. The name is argv item 1.
    static let deleteLoginItemScript = """
        on run argv
        tell application "System Events" to delete login item (item 1 of argv)
        end run
        """

    /// AppleScript that asks Finder to trash a POSIX path. The path is argv item 1.
    static let finderTrashScript = """
        on run argv
        tell application "Finder"
        set trashedItem to delete (POSIX file (item 1 of argv) as alias)
        return POSIX path of (trashedItem as alias)
        end tell
        end run
        """

    /// AppleScript that runs a shell command as admin. The command is argv item 1.
    static let adminScript = """
        on run argv
        do shell script (item 1 of argv) with administrator privileges
        end run
        """

    /// argv passed to osascript: `-e` script, then the dynamic values.
    static func osascriptArguments(script: String, arguments: [String]) -> [String] {
        ["-e", script] + arguments
    }

    /// A zsh one-liner that runs osascript with argv, never interpolating
    /// the values into the AppleScript source.
    static func osascriptCommand(script: String, arguments: [String]) -> String {
        let args = osascriptArguments(script: script, arguments: arguments).map(quoted).joined(separator: " ")
        return "/usr/bin/osascript " + args
    }

    /// Run a command without a shell (argv form) — used for known binaries.
    /// Output is drained concurrently so large output cannot deadlock the pipe.
    @discardableResult
    static func run(_ launchPath: String, _ arguments: [String], timeout: TimeInterval = 120) -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let outBox = DataBox()
        let errBox = DataBox()
        let drainGroup = DispatchGroup()
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        do {
            try process.run()
        } catch {
            return Output(status: -1, stdout: "", stderr: error.localizedDescription)
        }

        // Parent must drop its write ends or the drain threads never see EOF.
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()

        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = (try? out.fileHandleForReading.readToEnd()) ?? Data()
            drainGroup.leave()
        }
        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = (try? err.fileHandleForReading.readToEnd()) ?? Data()
            drainGroup.leave()
        }

        var timedOut = false
        // Event-driven wait (no polling); escalate to terminate on timeout.
        // Never close a read handle while a drain thread is blocked in read().
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 2)
            }
        }
        if timedOut {
            // A grandchild can keep the pipe open after the child exits.
            let drained = drainGroup.wait(timeout: .now() + 2) == .success
            return Output(status: -1,
                          stdout: drained ? (String(data: outBox.data, encoding: .utf8) ?? "") : "",
                          stderr: "Timed out: \(launchPath)")
        }
        drainGroup.wait()
        return Output(status: process.terminationStatus,
                      stdout: String(data: outBox.data, encoding: .utf8) ?? "",
                      stderr: String(data: errBox.data, encoding: .utf8) ?? "")
    }

    /// Run a shell one-liner via /bin/zsh -c.
    @discardableResult
    static func runLine(_ command: String, timeout: TimeInterval = 120) -> Output {
        run("/bin/zsh", ["-c", command], timeout: timeout)
    }

    /// POSIX single-quote escaping — the ONLY safe way to splice a filename
    /// into a shell line. Inside single quotes nothing expands; embedded
    /// single quotes become '\'' (close, escaped quote, reopen).
    static func quoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// An AppleScript string literal with backslashes and quotes escaped.
    /// Prefer `osascriptArguments` so dynamic values never enter the source.
    static func appleScriptString(_ s: String) -> String {
        "\"" + s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Run with administrator privileges. macOS shows the standard auth prompt.
    /// The command is passed as argv, not spliced into the AppleScript source.
    @discardableResult
    static func runAdmin(_ command: String) -> Output {
        run("/usr/bin/osascript", osascriptArguments(script: adminScript, arguments: [command]), timeout: 300)
    }

    static func exists(_ path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: path)
    }

    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: exists)
    }
}
