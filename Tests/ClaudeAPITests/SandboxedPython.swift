import Foundation
import Testing

/// Runs Python that Claude wrote, where a mistake in it can do no harm: it can't write a
/// file, reach the network, open another app or see this process's environment, and is
/// stopped after 20 seconds. macOS has a sandbox of its own; Linux needs bubblewrap.
enum SandboxedPython {
    #if os(macOS)
        static let sandbox = "/usr/bin/sandbox-exec"
        private static let limits = [
            "-p",
            "(version 1)(allow default)(deny network*)(deny file-write*)(deny lsopen)(deny appleevent-send)",
        ]
    #else
        static let sandbox = "/usr/bin/bwrap"
        private static let limits = ["--ro-bind", "/", "/", "--dev", "/dev", "--unshare-all", "--die-with-parent"]
    #endif

    static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: sandbox) }

    /// Whether `script` ran to its end, and what it wrote to standard error.
    static func run(_ script: String) throws -> (succeeded: Bool, errors: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sandbox)
        let python = ["/usr/bin/env", "python3", "-I", "-c", "import signal, sys; signal.alarm(20); exec(sys.argv[1])"]
        process.arguments = limits + python + [script]
        process.environment = ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus == 0, output)
    }
}

@Suite(.enabled(if: SandboxedPython.isAvailable))
struct SandboxedPythonTests {
    @Test func reportsWhetherTheScriptRanToItsEnd() throws {
        let passed = try SandboxedPython.run("from __future__ import annotations\nassert sorted([2, 1]) == [1, 2]")
        #expect(passed.succeeded, "\(passed.errors)")
        let failed = try SandboxedPython.run("assert 1 == 2, 'not the same'")
        #expect(!failed.succeeded && failed.errors.contains("not the same"))
    }

    @Test func keepsTheScriptFromDoingHarm() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = try SandboxedPython.run(
            """
            import os, socket

            def refused(action):
                try:
                    action()
                except OSError:
                    return True
                return False

            assert "HOME" not in os.environ, "sees the environment"
            assert refused(lambda: open("\(file.path)", "w")), "writes files"
            # Without a sandbox this succeeds at once: it only picks a route.
            route = lambda: socket.socket(socket.AF_INET, socket.SOCK_DGRAM).connect(("192.0.2.1", 9))
            assert refused(route), "reaches the network"
            """)
        #expect(result.succeeded, "\(result.errors)")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
