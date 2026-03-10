import Foundation
import Darwin

enum HostCodexSupervisorError: LocalizedError, Equatable {
    case executableNotFound
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .executableNotFound:
            return "Could not find `codex` or `codex-app-server` in PATH"
        case .launchFailed(let message):
            return "Failed to launch Codex app-server: \(message)"
        }
    }
}

struct HostCodexLaunchCommand: Equatable, Sendable {
    let executable: String
    let arguments: [String]

    var displayString: String {
        ([executable] + arguments).joined(separator: " ")
    }
}

struct HostCodexRuntimeState: Equatable, Sendable {
    let command: HostCodexLaunchCommand
    let listenURL: String
    let pid: Int32?
}

protocol ProcessLaunching: Sendable {
    var supportsPipeRedirection: Bool { get }
    var capturesProcessIdentifier: Bool { get }
    func makeProcess(executable: String, arguments: [String], environment: [String: String]?) -> Process
}

protocol FileManagerProtocol {
    func isExecutableFile(atPath path: String) -> Bool
}

extension FileManager: FileManagerProtocol {}

struct FoundationProcessLauncher: ProcessLaunching {
    let supportsPipeRedirection = true
    let capturesProcessIdentifier = true

    func makeProcess(executable: String, arguments: [String], environment: [String: String]?) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        return process
    }
}

struct HostCodexCommandResolver {
    let environment: [String: String]
    let fileManager: FileManagerProtocol

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManagerProtocol = FileManager.default
    ) {
        self.environment = environment
        self.fileManager = fileManager
    }

    func resolve(listenURL: String) -> HostCodexLaunchCommand? {
        if let codex = executablePath(named: "codex") {
            return HostCodexLaunchCommand(
                executable: codex,
                arguments: ["app-server", "--listen", listenURL]
            )
        }

        if let standalone = executablePath(named: "codex-app-server") {
            return HostCodexLaunchCommand(
                executable: standalone,
                arguments: ["--listen", listenURL]
            )
        }

        return nil
    }

    private func executablePath(named name: String) -> String? {
        let searchPaths = environment["PATH"]?
            .split(separator: ":")
            .map(String.init) ?? []
        let home = environment["HOME"] ?? NSHomeDirectory()
        let candidates = searchPaths + ["\(home)/.cargo/bin"]

        for directory in candidates {
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent(name).path
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}

actor HostCodexSupervisor {
    private static let managedPIDKey = "LitterHost.ManagedCodexPID"
    private static let managedListenURLKey = "LitterHost.ManagedCodexListenURL"

    private let resolver: HostCodexCommandResolver
    private let launcher: ProcessLaunching
    private let environment: [String: String]
    private var process: Process?
    private var state: HostCodexRuntimeState?
    private var logBuffer = ""

    init(
        resolver: HostCodexCommandResolver = HostCodexCommandResolver(),
        launcher: ProcessLaunching = FoundationProcessLauncher(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.resolver = resolver
        self.launcher = launcher
        self.environment = environment
    }

    func start(listenPort: UInt16) throws -> HostCodexRuntimeState {
        if let state, process?.isRunning == true {
            return state
        }

        let listenURL = "ws://127.0.0.1:\(listenPort)"
        cleanupManagedProcessIfNeeded(listenURL: listenURL)
        guard let command = resolver.resolve(listenURL: listenURL) else {
            throw HostCodexSupervisorError.executableNotFound
        }

        let process = launcher.makeProcess(
            executable: command.executable,
            arguments: command.arguments,
            environment: environment
        )
        if launcher.supportsPipeRedirection {
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output

            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                Task { await self?.appendLog(text) }
            }
        }

        do {
            try process.run()
        } catch {
            throw HostCodexSupervisorError.launchFailed(error.localizedDescription)
        }

        let runtime = HostCodexRuntimeState(
            command: command,
            listenURL: listenURL,
            pid: launcher.capturesProcessIdentifier ? process.processIdentifier : nil
        )
        self.process = process
        self.state = runtime
        storeManagedProcess(runtime)
        return runtime
    }

    func stop() {
        if let process {
            terminateManagedProcess(process.processIdentifier, listenURL: state?.listenURL)
        }
        process = nil
        state = nil
        clearManagedProcessRecord()
    }

    func runtimeState() -> HostCodexRuntimeState? {
        guard process?.isRunning == true else { return nil }
        return state
    }

    func logs() -> String {
        logBuffer
    }

    private func appendLog(_ value: String) {
        logBuffer.append(value)
        if logBuffer.count > 16_384 {
            logBuffer = String(logBuffer.suffix(16_384))
        }
    }

    private func waitForExit(of process: Process, timeoutNanoseconds: UInt64) -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while process.isRunning && DispatchTime.now().uptimeNanoseconds < deadline {
            usleep(50_000)
        }
        return !process.isRunning
    }

    private func storeManagedProcess(_ runtime: HostCodexRuntimeState) {
        guard let pid = runtime.pid, pid > 0 else { return }
        UserDefaults.standard.set(Int(pid), forKey: Self.managedPIDKey)
        UserDefaults.standard.set(runtime.listenURL, forKey: Self.managedListenURLKey)
    }

    private func clearManagedProcessRecord() {
        UserDefaults.standard.removeObject(forKey: Self.managedPIDKey)
        UserDefaults.standard.removeObject(forKey: Self.managedListenURLKey)
    }

    private func cleanupManagedProcessIfNeeded(listenURL: String) {
        let defaults = UserDefaults.standard
        let storedPID = defaults.integer(forKey: Self.managedPIDKey)
        let storedListenURL = defaults.string(forKey: Self.managedListenURLKey)
        guard storedPID > 0, storedListenURL == listenURL else {
            clearManagedProcessRecord()
            return
        }

        let pid = pid_t(storedPID)
        guard managedCommandLine(for: pid)?.contains(listenURL) == true else {
            clearManagedProcessRecord()
            return
        }

        terminateManagedProcess(pid, listenURL: listenURL)
        clearManagedProcessRecord()
    }

    private func terminateManagedProcess(_ pid: pid_t, listenURL: String?) {
        guard pid > 0 else { return }
        guard listenURL == nil || managedCommandLine(for: pid)?.contains(listenURL!) == true else {
            return
        }

        kill(pid, SIGTERM)
        var retries = 20
        while retries > 0 {
            if kill(pid, 0) != 0 {
                return
            }
            usleep(50_000)
            retries -= 1
        }

        kill(pid, SIGKILL)
    }

    private func managedCommandLine(for pid: pid_t) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p", String(pid), "-o", "command="]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
