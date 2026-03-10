import Foundation
import AppKit
import Darwin

@MainActor
final class HostRuntimeController: ObservableObject {
    enum HostStatus: String {
        case stopped
        case starting
        case running
        case error
    }

    @Published var isHostingEnabled = false
    @Published var status: HostStatus = .stopped
    @Published var statusMessage = "Hosting is off"
    @Published var pendingApprovals: [PendingDeviceApproval] = []
    @Published var allowedDevices: [TrustedDeviceRecord] = []
    @Published var blockedDevices: [TrustedDeviceRecord] = []
    @Published var localAddress = "ws://localhost:4222"
    @Published var tailscaleAddress = ""
    @Published var codexStatus = "Codex not running"
    @Published var codexCommand = ""

    private let approvalManager: HostApprovalManager
    private let controlServer: HostControlServer
    private let codexSupervisor: HostCodexSupervisor
    private var refreshTask: Task<Void, Never>?
    private var terminationSignalSource: DispatchSourceSignal?

    init(
        approvalManager: HostApprovalManager? = nil,
        codexSupervisor: HostCodexSupervisor? = nil
    ) {
        let resolvedApprovalManager = approvalManager ?? HostApprovalManager(trustStore: TrustStore())
        self.approvalManager = resolvedApprovalManager
        self.codexSupervisor = codexSupervisor ?? HostCodexSupervisor()
        let challengeStore = HostChallengeStore()
        let verifier = DeviceHandshakeVerifier(challengeStore: challengeStore)
        let handshakeService = HostHandshakeService(verifier: verifier, approvalManager: resolvedApprovalManager)
        self.controlServer = HostControlServer(handshakeService: handshakeService)
        installTerminationHandler()
        Task {
            await refreshDynamicState(port: 4222)
        }
    }

    func setHostingEnabled(_ enabled: Bool) {
        isHostingEnabled = enabled
        if enabled {
            status = .starting
            statusMessage = "Starting Codex host"
            refreshTask?.cancel()
            Task {
                do {
                    let codexState = try await codexSupervisor.start(listenPort: 4223)
                    let port = try await controlServer.start()
                    await MainActor.run {
                        self.codexStatus = codexState.listenURL
                        self.codexCommand = codexState.command.displayString
                        self.status = .running
                        self.statusMessage = "Ready for device connections"
                        self.startRefreshingDynamicState(port: port)
                    }
                } catch {
                    await codexSupervisor.stop()
                    await controlServer.stop()
                    await MainActor.run {
                        self.isHostingEnabled = false
                        self.status = .error
                        self.statusMessage = "Failed to start host server: \(error.localizedDescription)"
                        self.codexStatus = "Codex failed to start"
                        self.codexCommand = ""
                    }
                }
            }
        } else {
            refreshTask?.cancel()
            refreshTask = nil
            Task {
                await codexSupervisor.stop()
                await controlServer.stop()
            }
            status = .stopped
            statusMessage = "Hosting is off"
            codexStatus = "Codex not running"
            codexCommand = ""
            localAddress = "ws://localhost:4222"
            tailscaleAddress = ""
        }
    }

    func simulateIncomingDevice(_ identity: DeviceIdentity) {
        Task {
            let admission = await approvalManager.admissionState(for: identity)
            await MainActor.run {
                switch admission {
                case .allowed:
                    self.statusMessage = "Trusted device connected: \(identity.deviceName)"
                case .blocked:
                    self.statusMessage = "Blocked device rejected: \(identity.deviceName)"
                case .prompt(let request):
                    self.pendingApprovals = [request] + self.pendingApprovals.filter { $0.id != request.id }
                    self.statusMessage = "Approval required for \(identity.deviceName)"
                }
            }
        }
    }

    func allowPendingDevice(_ fingerprint: String) {
        Task {
            do {
                try await approvalManager.approve(fingerprint)
                await refreshTrustLists()
                await MainActor.run {
                    self.pendingApprovals.removeAll { $0.identity.publicKeyFingerprint == fingerprint }
                    self.statusMessage = "Device approved"
                }
            } catch {
                await MainActor.run {
                    self.status = .error
                    self.statusMessage = "Failed to approve device: \(error.localizedDescription)"
                }
            }
        }
    }

    func blockPendingDevice(_ fingerprint: String) {
        Task {
            do {
                try await approvalManager.block(fingerprint)
                await refreshTrustLists()
                await MainActor.run {
                    self.pendingApprovals.removeAll { $0.identity.publicKeyFingerprint == fingerprint }
                    self.statusMessage = "Device blocked"
                }
            } catch {
                await MainActor.run {
                    self.status = .error
                    self.statusMessage = "Failed to block device: \(error.localizedDescription)"
                }
            }
        }
    }

    func removeStoredDecision(_ fingerprint: String) {
        Task {
            do {
                try await approvalManager.removeStoredDecision(for: fingerprint)
                await refreshTrustLists()
            } catch {
                await MainActor.run {
                    self.status = .error
                    self.statusMessage = "Failed to remove device decision: \(error.localizedDescription)"
                }
            }
        }
    }

    func shutdownAndQuit() {
        refreshTask?.cancel()
        refreshTask = nil
        Task {
            await codexSupervisor.stop()
            await controlServer.stop()
            await MainActor.run {
                self.isHostingEnabled = false
                self.status = .stopped
                self.statusMessage = "Hosting is off"
                self.codexStatus = "Codex not running"
                self.codexCommand = ""
                self.pendingApprovals = []
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private func refreshTrustLists() async {
        let allowed = await approvalManager.allowedDevices()
        let blocked = await approvalManager.blockedDevices()
        let pending = await approvalManager.pendingRequests()
        await MainActor.run {
            self.allowedDevices = allowed
            self.blockedDevices = blocked
            self.pendingApprovals = pending
        }
    }

    private func startRefreshingDynamicState(port: UInt16) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refreshDynamicState(port: port)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func refreshDynamicState(port: UInt16) async {
        await refreshTrustLists()
        let addresses = HostAddressResolver.resolve(port: port)
        await MainActor.run {
            self.localAddress = addresses.lanURL
            self.tailscaleAddress = addresses.tailscaleURL
        }
    }

    private func installTerminationHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.shutdownAndQuit()
        }
        source.resume()
        terminationSignalSource = source
    }
}
