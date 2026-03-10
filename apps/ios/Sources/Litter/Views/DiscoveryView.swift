import SwiftUI
import Network

struct DiscoveryView: View {
    var onServerSelected: ((DiscoveredServer) -> Void)?
    @EnvironmentObject var serverManager: ServerManager
    @StateObject private var discovery = NetworkDiscovery()
    @State private var showManualEntry = false
    @State private var manualHost = ""
    @State private var manualPort = "4222"
    @State private var manualWakeMAC = ""
    @State private var connectingServer: DiscoveredServer?
    @State private var wakingServer: DiscoveredServer?
    @State private var connectError: String?

    private var localServers: [DiscoveredServer] {
        discovery.servers.filter { $0.source == .local }
    }

    private var networkServers: [DiscoveredServer] {
        let discovered = discovery.servers.filter { $0.source != .local }
        let saved = serverManager.loadSavedServers()
            .map { $0.toDiscoveredServer() }
            .filter { $0.source != .local }
        return mergeServers(discovered + saved)
    }

    private func mergeServers(_ candidates: [DiscoveredServer]) -> [DiscoveredServer] {
        var merged: [String: DiscoveredServer] = [:]

        func sourceRank(_ source: ServerSource) -> Int {
            switch source {
            case .bonjour: return 0
            case .tailscale: return 1
            case .ssh: return 2
            case .manual: return 3
            case .local: return 4
            }
        }

        for candidate in candidates {
            let key = candidate.hostname.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let mergeKey = key.isEmpty ? candidate.id : key
            if let existing = merged[mergeKey] {
                let candidateWithWakeMAC = DiscoveredServer(
                    id: candidate.id,
                    name: candidate.name,
                    hostname: candidate.hostname,
                    port: candidate.port,
                    source: candidate.source,
                    hasCodexServer: candidate.hasCodexServer,
                    wakeMAC: candidate.wakeMAC ?? existing.wakeMAC
                )
                let betterSource = sourceRank(candidate.source) < sourceRank(existing.source)
                let hasCodexUpgrade = candidate.hasCodexServer && !existing.hasCodexServer
                let betterCodexPort = candidate.hasCodexServer && existing.hasCodexServer && candidate.port != existing.port
                let betterName = existing.name == existing.hostname && candidate.name != candidate.hostname
                if betterSource || hasCodexUpgrade || betterCodexPort || betterName {
                    merged[mergeKey] = candidateWithWakeMAC
                } else if existing.wakeMAC == nil, candidateWithWakeMAC.wakeMAC != nil {
                    merged[mergeKey] = DiscoveredServer(
                        id: existing.id,
                        name: existing.name,
                        hostname: existing.hostname,
                        port: existing.port,
                        source: existing.source,
                        hasCodexServer: existing.hasCodexServer,
                        wakeMAC: candidateWithWakeMAC.wakeMAC
                    )
                }
            } else {
                merged[mergeKey] = candidate
            }
        }

        return Array(merged.values).sorted { lhs, rhs in
            let lhsRank = sourceRank(lhs.source)
            let rhsRank = sourceRank(rhs.source)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var body: some View {
        ZStack {
            LitterTheme.backgroundGradient.ignoresSafeArea()
            List {
                Section {
                    HStack {
                        Spacer()
                        BrandLogo(size: 86)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                if !localServers.isEmpty {
                    localSection
                }
                networkSection
                manualSection
            }
            .scrollContentBackground(.hidden)
            .refreshable { discovery.startScanning() }
            .accessibilityIdentifier("discovery.list")
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    discovery.startScanning()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundColor(LitterTheme.accent)
                }
                .accessibilityIdentifier("discovery.refreshButton")
                .disabled(discovery.isScanning)
            }
        }
        .onAppear {
            discovery.startScanning()
        }
        .onDisappear { discovery.stopScanning() }
        .sheet(isPresented: $showManualEntry) {
            manualEntrySheet
        }
        .alert("Connection Failed", isPresented: showConnectError, actions: {
            Button("OK") { connectError = nil }
        }, message: {
            Text(connectError ?? "Unable to connect.")
        })
    }

    // MARK: - Sections

    private var localSection: some View {
        Section {
            ForEach(localServers) { server in
                serverRow(server)
            }
        } header: {
            Text("This Device")
                .foregroundColor(LitterTheme.textSecondary)
        }
        .listRowBackground(LitterTheme.surface.opacity(0.6))
    }

    private var networkSection: some View {
        Section {
            if networkServers.isEmpty {
                if discovery.isScanning {
                    HStack {
                        ProgressView().tint(LitterTheme.textMuted).scaleEffect(0.7)
                        Text("Scanning for host apps on Bonjour + Tailscale...")
                            .font(LitterFont.monospaced(.footnote))
                            .foregroundColor(LitterTheme.textMuted)
                    }
                    .listRowBackground(LitterTheme.surface.opacity(0.6))
                } else {
                    Text("No host bridge found via Bonjour or Tailscale")
                        .font(LitterFont.monospaced(.footnote))
                        .foregroundColor(LitterTheme.textMuted)
                        .listRowBackground(LitterTheme.surface.opacity(0.6))
                }
            } else {
                ForEach(networkServers) { server in
                    serverRow(server)
                }
            }
        } header: {
            HStack(spacing: 8) {
                Text("Network")
                    .foregroundColor(LitterTheme.textSecondary)
                Spacer()
                if discovery.isScanning {
                    ProgressView()
                        .tint(LitterTheme.textMuted)
                        .scaleEffect(0.65)
                }
            }
        }
        .listRowBackground(LitterTheme.surface.opacity(0.6))
    }

    private var manualSection: some View {
        Section {
            Button {
                showManualEntry = true
            } label: {
                HStack {
                    Image(systemName: "plus.circle")
                        .foregroundColor(LitterTheme.accent)
                    Text("Add Host")
                        .font(LitterFont.monospaced(.subheadline))
                        .foregroundColor(LitterTheme.accent)
                }
            }
            .accessibilityIdentifier("discovery.addServerButton")
            .listRowBackground(LitterTheme.surface.opacity(0.6))
        }
    }

    // MARK: - Row

    private func serverRow(_ server: DiscoveredServer) -> some View {
        let rowIdentifier = server.hasCodexServer ? "discovery.server.host" : "discovery.server.unavailable"
        return Button {
            handleTap(server)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: serverIconName(for: server.source))
                    .foregroundColor(server.hasCodexServer ? LitterTheme.accent : LitterTheme.textSecondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name)
                        .font(LitterFont.monospaced(.subheadline))
                        .foregroundColor(.white)
                    Text(serverSubtitle(server))
                        .font(LitterFont.monospaced(.caption))
                        .foregroundColor(LitterTheme.textSecondary)
                }
                Spacer()
                if serverManager.connections[server.id]?.isConnected == true {
                    Text("connected")
                        .font(LitterFont.monospaced(.caption2))
                        .foregroundColor(LitterTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(LitterTheme.accent.opacity(0.15))
                        .cornerRadius(4)
                } else if connectingServer?.id == server.id {
                    ProgressView().controlSize(.small).tint(LitterTheme.accent)
                } else if wakingServer?.id == server.id {
                    ProgressView().controlSize(.small).tint(LitterTheme.accent)
                } else {
                    Image(systemName: "chevron.right")
                        .foregroundColor(LitterTheme.textMuted)
                        .font(.caption)
                }
            }
        }
        .accessibilityIdentifier(rowIdentifier)
        .disabled(connectingServer != nil || wakingServer != nil)
    }

    private func serverSubtitle(_ server: DiscoveredServer) -> String {
        if server.source == .local { return "In-process server" }
        var parts = [server.hostname]
        if let port = server.port { parts.append(":\(port)") }
        if server.hasCodexServer {
            parts.append(" - host bridge available")
        } else {
            parts.append(" - host app unavailable")
        }
        return parts.joined()
    }

    // MARK: - Actions

    private func handleTap(_ server: DiscoveredServer) {
        Task { await handleTapAsync(server) }
    }

    @MainActor
    private func handleTapAsync(_ server: DiscoveredServer) async {
        if serverManager.connections[server.id]?.isConnected == true {
            onServerSelected?(server)
            return
        }

        let prepared = await prepareServerForSelection(server)
        if prepared.server.hasCodexServer {
            await connectToServer(prepared.server)
        } else {
            connectError = "Open the Litter Host app on the Mac, enable hosting, and try again."
        }
    }

    private func prepareServerForSelection(_ server: DiscoveredServer) async -> (server: DiscoveredServer, canAttemptSSH: Bool) {
        guard server.source != .local else {
            return (server, true)
        }

        wakingServer = server
        defer { wakingServer = nil }

        let wakeResult = await waitForWakeSignal(
            host: server.hostname,
            preferredCodexPort: server.hasCodexServer ? server.port : nil,
            timeout: server.hasCodexServer ? 12.0 : 18.0,
            wakeMAC: server.wakeMAC
        )

        switch wakeResult {
        case .codex(let port):
            return (
                DiscoveredServer(
                    id: server.id,
                    name: server.name,
                    hostname: server.hostname,
                    port: port,
                    source: server.source,
                    hasCodexServer: true,
                    wakeMAC: server.wakeMAC
                ),
                true
            )
        case .none:
            return (server, server.hasCodexServer)
        }
    }

    private enum WakeSignalResult {
        case codex(UInt16)
        case none
    }

    private func waitForWakeSignal(
        host: String,
        preferredCodexPort: UInt16?,
        timeout: TimeInterval,
        wakeMAC: String?
    ) async -> WakeSignalResult {
        let codexPorts = orderedCodexPorts(preferred: preferredCodexPort)
        let deadline = Date().addingTimeInterval(max(timeout, 0.5))
        var lastWakePacketAt = Date.distantPast

        while Date() < deadline {
            if let wakeMAC, Date().timeIntervalSince(lastWakePacketAt) >= 2.0 {
                sendWakeMagicPacket(to: wakeMAC, hostHint: host)
                lastWakePacketAt = Date()
            }

            for port in codexPorts {
                if await isPortOpen(host: host, port: port, timeout: 0.7) {
                    return .codex(port)
                }
            }

            try? await Task.sleep(for: .milliseconds(350))
        }

        return .none
    }

    private func orderedCodexPorts(preferred: UInt16?) -> [UInt16] {
        var ports = [UInt16]()
        if let preferred {
            ports.append(preferred)
        }
        ports.append(contentsOf: [8390, 4222])

        var seen = Set<UInt16>()
        return ports.filter { seen.insert($0).inserted }
    }

    private func sendWakeMagicPacket(to wakeMAC: String, hostHint: String) {
        guard let macBytes = macBytes(from: wakeMAC) else { return }
        var packet = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }

        let targets = wakeBroadcastTargets(for: hostHint)
        for target in targets {
            sendBroadcastUDP(packet: packet, host: target, port: 9)
            sendBroadcastUDP(packet: packet, host: target, port: 7)
        }
    }

    private func macBytes(from normalizedMAC: String) -> [UInt8]? {
        let compact = normalizedMAC.replacingOccurrences(of: ":", with: "")
        guard compact.count == 12 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        var index = compact.startIndex
        for _ in 0..<6 {
            let next = compact.index(index, offsetBy: 2)
            let chunk = compact[index..<next]
            guard let byte = UInt8(chunk, radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    private func wakeBroadcastTargets(for host: String) -> [String] {
        var targets = ["255.255.255.255"]
        let parts = host.split(separator: ".")
        if parts.count == 4,
           let _ = Int(parts[0]),
           let _ = Int(parts[1]),
           let _ = Int(parts[2]),
           let _ = Int(parts[3]) {
            targets.append("\(parts[0]).\(parts[1]).\(parts[2]).255")
        }
        return Array(Set(targets))
    }

    private func sendBroadcastUDP(packet: Data, host: String, port: UInt16) {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var enabled: Int32 = 1
        withUnsafePointer(to: &enabled) { enabledPtr in
            _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, enabledPtr, socklen_t(MemoryLayout<Int32>.size))
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CFSwapInt16HostToBig(port)
        host.withCString { cString in
            _ = inet_pton(AF_INET, cString, &addr.sin_addr)
        }

        packet.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var destination = addr
            withUnsafePointer(to: &destination) { destinationPtr in
                destinationPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    _ = sendto(fd, base, packet.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func isPortOpen(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
                continuation.resume(returning: false)
                return
            }

            let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)
            let gate = WakeProbeResumeGate()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.markResumed() {
                        connection.cancel()
                        continuation.resume(returning: true)
                    }
                case .failed, .cancelled:
                    if gate.markResumed() {
                        connection.cancel()
                        continuation.resume(returning: false)
                    }
                default:
                    break
                }
            }

            connection.start(queue: .global(qos: .utility))

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if gate.markResumed() {
                    connection.cancel()
                    continuation.resume(returning: false)
                }
            }
        }
    }

    private func connectToServer(_ server: DiscoveredServer, targetOverride: ConnectionTarget? = nil) async {
        guard connectingServer == nil else { return }
        connectingServer = server
        connectError = nil

        guard let target = targetOverride ?? server.connectionTarget else {
            connectError = "Open the Litter Host app on the Mac, enable hosting, and try again."
            connectingServer = nil
            return
        }

        await serverManager.addServer(server, target: target)

        let connected = serverManager.connections[server.id]?.isConnected == true
        connectingServer = nil
        if connected {
            onServerSelected?(server)
        } else {
            let phase = serverManager.connections[server.id]?.connectionPhase
            connectError = phase?.isEmpty == false ? phase : "Failed to connect"
        }
    }

    // MARK: - Manual Entry

    private var manualEntrySheet: some View {
        NavigationStack {
            ZStack {
                LitterTheme.backgroundGradient.ignoresSafeArea()
                Form {
                    Section {
                        TextField("hostname or IP", text: $manualHost)
                            .font(LitterFont.monospaced(.footnote))
                            .foregroundColor(.white)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        TextField("host port", text: $manualPort)
                            .font(LitterFont.monospaced(.footnote))
                            .foregroundColor(.white)
                            .keyboardType(.numberPad)
                        TextField("wake MAC (optional)", text: $manualWakeMAC)
                            .font(LitterFont.monospaced(.footnote))
                            .foregroundColor(.white)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    } header: {
                        Text("Host App")
                            .foregroundColor(LitterTheme.textSecondary)
                    }
                    .listRowBackground(LitterTheme.surface.opacity(0.6))

                    Section {
                        Button("Connect Host") {
                            submitManualEntry()
                        }
                        .foregroundColor(LitterTheme.accent)
                        .font(LitterFont.monospaced(.subheadline))
                    }
                    .listRowBackground(LitterTheme.surface.opacity(0.6))
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Add Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { showManualEntry = false }
                        .foregroundColor(LitterTheme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var showConnectError: Binding<Bool> {
        Binding(
            get: { connectError != nil },
            set: { newValue in
                if !newValue {
                    connectError = nil
                }
            }
        )
    }

    private func submitManualEntry() {
        let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }

        let wakeInput = manualWakeMAC.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedWakeMAC = DiscoveredServer.normalizeWakeMAC(wakeInput)
        if !wakeInput.isEmpty && normalizedWakeMAC == nil {
            connectError = "Wake MAC must look like aa:bb:cc:dd:ee:ff"
            return
        }

        guard let port = UInt16(manualPort) else {
            connectError = "Host port must be a valid number"
            return
        }
        let server = DiscoveredServer(
            id: "manual-\(host):\(port)",
            name: host,
            hostname: host,
            port: port,
            source: .manual,
            hasCodexServer: true,
            wakeMAC: normalizedWakeMAC
        )
        showManualEntry = false
        Task { await connectToServer(server) }
    }
}

private final class WakeProbeResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func markResumed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if resumed {
            return false
        }
        resumed = true
        return true
    }
}
