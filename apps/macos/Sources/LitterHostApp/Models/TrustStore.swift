import Foundation

actor TrustStore {
    private struct StoredState: Codable {
        var records: [TrustedDeviceRecord]
    }

    private let fileURL: URL
    private var state: StoredState

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.state = Self.loadState(from: self.fileURL)
    }

    func record(for fingerprint: String) -> TrustedDeviceRecord? {
        state.records.first { $0.identity.publicKeyFingerprint == fingerprint }
    }

    func allRecords() -> [TrustedDeviceRecord] {
        state.records.sorted {
            $0.identity.deviceName.localizedCaseInsensitiveCompare($1.identity.deviceName) == .orderedAscending
        }
    }

    func allowedDevices() -> [TrustedDeviceRecord] {
        allRecords().filter { $0.trustState == .allowed }
    }

    func blockedDevices() -> [TrustedDeviceRecord] {
        allRecords().filter { $0.trustState == .blocked }
    }

    func mark(identity: DeviceIdentity, trustState: DeviceTrustState, seenAt: Date = Date()) throws {
        if let index = state.records.firstIndex(where: { $0.identity.publicKeyFingerprint == identity.publicKeyFingerprint }) {
            state.records[index].trustState = trustState
            state.records[index].lastSeenAt = seenAt
            state.records[index] = TrustedDeviceRecord(
                identity: identity,
                trustState: trustState,
                firstSeenAt: state.records[index].firstSeenAt,
                lastSeenAt: seenAt
            )
        } else {
            state.records.append(
                TrustedDeviceRecord(
                    identity: identity,
                    trustState: trustState,
                    firstSeenAt: seenAt,
                    lastSeenAt: seenAt
                )
            )
        }

        try persist()
    }

    func remove(fingerprint: String) throws {
        state.records.removeAll { $0.identity.publicKeyFingerprint == fingerprint }
        try persist()
    }

    private func persist() throws {
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try data.write(to: fileURL, options: .atomic)
    }

    private static func loadState(from fileURL: URL) -> StoredState {
        guard let data = try? Data(contentsOf: fileURL) else {
            return StoredState(records: [])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(StoredState.self, from: data)) ?? StoredState(records: [])
    }

    private static func defaultFileURL() -> URL {
        let appSupport =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport
            .appendingPathComponent("LitterHost", isDirectory: true)
            .appendingPathComponent("trusted-devices.json", isDirectory: false)
    }
}
