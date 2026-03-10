import XCTest
@testable import LitterHost

final class HostCodexSupervisorTests: XCTestCase {
    func testResolverPrefersCodexExecutable() {
        let fileManager = MockExecutableFileManager(executablePaths: [
            "/tmp/bin/codex",
            "/tmp/bin/codex-app-server"
        ])
        let resolver = HostCodexCommandResolver(
            environment: ["PATH": "/tmp/bin", "HOME": "/Users/test"],
            fileManager: fileManager
        )

        let command = resolver.resolve(listenURL: "ws://127.0.0.1:4223")

        XCTAssertEqual(command?.executable, "/tmp/bin/codex")
        XCTAssertEqual(command?.arguments, ["app-server", "--listen", "ws://127.0.0.1:4223"])
    }

    func testResolverFallsBackToStandaloneBinary() {
        let fileManager = MockExecutableFileManager(executablePaths: [
            "/Users/test/.cargo/bin/codex-app-server"
        ])
        let resolver = HostCodexCommandResolver(
            environment: ["PATH": "/tmp/bin", "HOME": "/Users/test"],
            fileManager: fileManager
        )

        let command = resolver.resolve(listenURL: "ws://127.0.0.1:4223")

        XCTAssertEqual(command?.executable, "/Users/test/.cargo/bin/codex-app-server")
        XCTAssertEqual(command?.arguments, ["--listen", "ws://127.0.0.1:4223"])
    }

    func testSupervisorStartsProcessWithResolvedCommand() async throws {
        let launcher = MockProcessLauncher()
        let resolver = HostCodexCommandResolver(
            environment: ["PATH": "/tmp/bin", "HOME": "/Users/test"],
            fileManager: MockExecutableFileManager(executablePaths: ["/tmp/bin/codex"])
        )
        let supervisor = HostCodexSupervisor(
            resolver: resolver,
            launcher: launcher,
            environment: [:]
        )

        let state = try await supervisor.start(listenPort: 4223)

        XCTAssertEqual(state.command.executable, "/tmp/bin/codex")
        XCTAssertEqual(launcher.lastExecutable, "/tmp/bin/codex")
        XCTAssertEqual(launcher.lastArguments, ["app-server", "--listen", "ws://127.0.0.1:4223"])
    }
}

private struct MockExecutableFileManager: FileManagerProtocol {
    let executablePaths: Set<String>

    func isExecutableFile(atPath path: String) -> Bool {
        executablePaths.contains(path)
    }
}

private final class MockProcessLauncher: ProcessLaunching, @unchecked Sendable {
    let supportsPipeRedirection = false
    let capturesProcessIdentifier = false
    var lastExecutable: String?
    var lastArguments: [String] = []

    func makeProcess(executable: String, arguments: [String], environment: [String : String]?) -> Process {
        lastExecutable = executable
        lastArguments = arguments
        return MockProcess()
    }
}

private final class MockProcess: Process, @unchecked Sendable {
    private var mockRunning = false

    override var isRunning: Bool { mockRunning }

    override func run() throws {
        mockRunning = true
    }

    override func interrupt() {
        mockRunning = false
    }
}
