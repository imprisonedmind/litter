import SwiftUI

struct MenuBarContentView: View {
    @ObservedObject var runtime: HostRuntimeController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Hosting On", isOn: Binding(
                get: { runtime.isHostingEnabled },
                set: runtime.setHostingEnabled
            ))

            VStack(alignment: .leading, spacing: 4) {
                Text("Status: \(runtime.status.rawValue.capitalized)")
                Text(runtime.statusMessage)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Codex")
                    .font(.headline)
                Text(runtime.codexStatus)
                if !runtime.codexCommand.isEmpty {
                    Text(runtime.codexCommand)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("LAN")
                    .font(.headline)
                Text(runtime.localAddress)
                    .textSelection(.enabled)
            }

            if !runtime.tailscaleAddress.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tailscale")
                        .font(.headline)
                    Text(runtime.tailscaleAddress)
                        .textSelection(.enabled)
                }
            }

            if !runtime.pendingApprovals.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Connection Requests (\(runtime.pendingApprovals.count))")
                        .font(.headline)

                    ForEach(runtime.pendingApprovals) { pending in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(pending.identity.deviceName) (\(pending.identity.platform))")
                            Text(shortFingerprint(pending.identity.publicKeyFingerprint))
                                .foregroundStyle(.secondary)

                            HStack {
                                Button("Allow") {
                                    runtime.allowPendingDevice(pending.identity.publicKeyFingerprint)
                                }
                                Button("Block") {
                                    runtime.blockPendingDevice(pending.identity.publicKeyFingerprint)
                                }
                            }
                        }
                        if pending.id != runtime.pendingApprovals.last?.id {
                            Divider()
                        }
                    }
                }
            }

            Divider()

            Button("Simulate Device Request") {
                runtime.simulateIncomingDevice(
                    DeviceIdentity(
                        publicKeyFingerprint: UUID().uuidString.lowercased(),
                        deviceName: "iPhone Test Device",
                        platform: "ios",
                        appInstallID: UUID().uuidString.lowercased(),
                        appVersion: "0.1.0"
                    )
                )
            }

            Button("Quit Litter Host") {
                runtime.shutdownAndQuit()
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func shortFingerprint(_ fingerprint: String) -> String {
        let prefix = fingerprint.prefix(12)
        let suffix = fingerprint.suffix(6)
        return "Fingerprint \(prefix)...\(suffix)"
    }
}

#Preview {
    MenuBarContentView(runtime: HostRuntimeController())
}
