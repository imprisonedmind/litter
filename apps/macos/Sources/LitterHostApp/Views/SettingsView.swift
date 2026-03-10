import SwiftUI

struct SettingsView: View {
    @ObservedObject var runtime: HostRuntimeController

    var body: some View {
        NavigationStack {
            Form {
                Section("Hosting") {
                    Toggle("Enable Hosting", isOn: Binding(
                        get: { runtime.isHostingEnabled },
                        set: runtime.setHostingEnabled
                    ))
                    LabeledContent("Status", value: runtime.status.rawValue.capitalized)
                    LabeledContent("Codex", value: runtime.codexStatus)
                    LabeledContent("LAN URL", value: runtime.localAddress)
                    if !runtime.tailscaleAddress.isEmpty {
                        LabeledContent("Tailscale URL", value: runtime.tailscaleAddress)
                    }
                    if !runtime.codexCommand.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Launch Command")
                            Text(runtime.codexCommand)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }

                Section("Trusted Devices") {
                    if runtime.allowedDevices.isEmpty {
                        Text("No trusted devices")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(runtime.allowedDevices) { device in
                            DeviceRecordRow(record: device) {
                                runtime.removeStoredDecision(device.identity.publicKeyFingerprint)
                            }
                        }
                    }
                }

                Section("Blocked Devices") {
                    if runtime.blockedDevices.isEmpty {
                        Text("No blocked devices")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(runtime.blockedDevices) { device in
                            DeviceRecordRow(record: device) {
                                runtime.removeStoredDecision(device.identity.publicKeyFingerprint)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Litter Host")
            .frame(minWidth: 560, minHeight: 420)
        }
    }
}

private struct DeviceRecordRow: View {
    let record: TrustedDeviceRecord
    let onForget: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.identity.deviceName)
                Text("\(record.identity.platform) • \(record.identity.publicKeyFingerprint.prefix(12))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove", action: onForget)
        }
    }
}
