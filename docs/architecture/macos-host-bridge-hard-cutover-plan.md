# macOS Host Bridge Hard Cutover Plan

## Summary

Replace the current SSH-bootstrap model with a native macOS host app that exposes a Codex websocket endpoint directly to iOS and Android clients over LAN or Tailscale. The macOS app becomes the only supported remote host path. Mobile clients connect to a discovered or manually-entered websocket server; they no longer negotiate SSH, collect SSH credentials, or launch `codex app-server` remotely through SSH.

This is a hard cutover plan, not a phased fallback plan.

## Why This Cutover Exists

Today the app supports two remote modes:

- Direct websocket connection when a discovered host is already running Codex.
- SSH bootstrap when the host is reachable but not already exposing Codex.

That SSH path is embedded in both clients:

- iOS: [apps/ios/Sources/Litter/Models/ConnectionTarget.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Models/ConnectionTarget.swift), [apps/ios/Sources/Litter/Models/SSHSessionManager.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Models/SSHSessionManager.swift), [apps/ios/Sources/Litter/Views/SSHLoginSheet.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Views/SSHLoginSheet.swift)
- Android: [apps/android/app/src/main/java/com/litter/android/state/SshSessionManager.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/app/src/main/java/com/litter/android/state/SshSessionManager.kt), [apps/android/app/src/main/java/com/litter/android/state/SshCredentialStore.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/app/src/main/java/com/litter/android/state/SshCredentialStore.kt), [apps/android/app/src/main/java/com/litter/android/ui/LitterAppState.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/app/src/main/java/com/litter/android/ui/LitterAppState.kt)

Discovery also still models “SSH-only” machines as valid server candidates:

- iOS: [apps/ios/Sources/Litter/Models/NetworkDiscovery.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Models/NetworkDiscovery.swift), [apps/ios/Sources/Litter/Models/DiscoveredServer.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Models/DiscoveredServer.swift)
- Android: [apps/android/core/network/src/main/java/com/litter/android/core/network/ServerDiscoveryService.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/core/network/src/main/java/com/litter/android/core/network/ServerDiscoveryService.kt)

The cutover removes all of that and replaces it with a simpler host-owned bridge.

## Target Architecture

### Host

Build a native macOS app, preferably menu bar first, with these responsibilities:

- Start and stop `codex app-server`.
- Bind the websocket listener on a non-loopback address, or proxy loopback to a LAN/Tailscale-facing listener.
- Advertise itself on the local network via Bonjour.
- Surface the current connection state, selected bind address, and exposed websocket URL.
- Persist minimal settings: enabled/disabled, preferred network mode, preferred port, launch at login.
- Show an allow/disallow prompt when an unknown device first attempts to connect.

### Mobile

Treat the macOS host exactly like any other websocket Codex endpoint:

- Discover host app instances on LAN via Bonjour.
- Allow manual host entry for Tailscale or direct IP/hostname.
- Connect over websocket only.
- Never ask for SSH credentials.
- Never try to remotely launch Codex over SSH.

### Networking

Supported networks:

- Same-LAN device to Mac.
- Tailscale device to Mac by manual address entry first, with discovery expansion later only if Tailscale discovery proves reliable.

Initial transport should remain websocket on trusted private networks, but connection admission is controlled by the macOS host app. Unknown devices must be explicitly allowed before a session is accepted.

## Hard Requirements Before Cutover

The macOS app must be complete enough to replace SSH, not supplement it.

Required capabilities:

- Can launch and supervise `codex app-server` locally.
- Can expose a stable websocket address reachable from phone and emulator/simulator on LAN.
- Can advertise discovery metadata that mobile can consume.
- Can recover cleanly if `codex` is missing, outdated, or crashes.
- Can show actionable error states in the macOS UI.
- Can be configured in one click for normal use.
- Can be manually addressed over Tailscale without extra setup on mobile.

Non-goals for initial cutover:

- Multi-user host access.
- Internet-exposed relay/proxy service.
- SSH fallback.
- Remote process control from mobile.

## Proposed Host App Shape

## 1. App Form Factor

Ship as a lightweight menu bar app with:

- Status item icon.
- Toggle: `Hosting On` / `Hosting Off`.
- Status row: `Running`, `Starting`, `Stopped`, `Error`.
- Address rows: local LAN URL, Tailscale URL if available.
- `Open Settings` action for port, launch-at-login, trusted devices, blocked devices, diagnostics.
- `Copy Connection URL` action.

This is enough to satisfy the one-click setup goal without building a full standalone windowed app first.

## 2. Internal Components

- `HostSupervisor`: starts/stops `codex app-server`, captures stdout/stderr, restart policy.
- `NetworkBinder`: determines reachable addresses and host port strategy.
- `BonjourAdvertiser`: publishes service metadata including host name, port, protocol version, and approval mode.
- `SettingsStore`: persists toggle state and preferences.
- `TrustStore`: persists approved and blocked device identities.
- `DiagnosticsStore`: recent logs and failure reasons for supportability.

## 3. Launch Strategy

Preferred order:

1. Try launching `codex app-server --listen ws://0.0.0.0:<port>` if supported.
2. If Codex only supports loopback binding, run a tiny host-local websocket/TCP reverse proxy in the macOS app from `0.0.0.0:<publicPort>` to `127.0.0.1:<codexPort>`.

This keeps the macOS app as the stable public endpoint even if Codex CLI binding behavior changes.

## Mobile App Changes

## 1. iOS

Replace the current SSH-capable connection model:

- Remove `.sshThenRemote` and SSH credential types from [apps/ios/Sources/Litter/Models/ConnectionTarget.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Models/ConnectionTarget.swift).
- Delete [apps/ios/Sources/Litter/Models/SSHSessionManager.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Models/SSHSessionManager.swift).
- Delete [apps/ios/Sources/Litter/Views/SSHLoginSheet.swift](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Views/SSHLoginSheet.swift).
- Simplify discovery to surface only websocket-capable hosts.
- Remove `_ssh._tcp` discovery entitlement / messaging from [apps/ios/Sources/Litter/Info.plist](/Users/lukestembp/Workspaces/tools/litter/apps/ios/Sources/Litter/Info.plist).
- Update `DiscoveryView` copy and selection flows so every remote candidate is directly connectable.

## 2. Android

Remove the SSH bootstrap path:

- Delete [apps/android/app/src/main/java/com/litter/android/state/SshSessionManager.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/app/src/main/java/com/litter/android/state/SshSessionManager.kt).
- Delete [apps/android/app/src/main/java/com/litter/android/state/SshCredentialStore.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/app/src/main/java/com/litter/android/state/SshCredentialStore.kt).
- Remove SSH login state and UI from [apps/android/app/src/main/java/com/litter/android/ui/LitterAppState.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/app/src/main/java/com/litter/android/ui/LitterAppState.kt) and [apps/android/app/src/main/java/com/litter/android/ui/LitterAppShell.kt](/Users/lukestembp/Workspaces/tools/litter/apps/android/app/src/main/java/com/litter/android/ui/LitterAppShell.kt).
- Simplify discovery so non-Codex reachable machines are not listed as viable targets.
- Rename `ServerSource.SSH` usages to a host-app-oriented source model where needed.

## 3. Shared Product Behavior

- Discovery list should only show hosts that can accept websocket connections now.
- Manual entry should accept hostname/IP plus port for Tailscale/direct use.
- Saved servers should store websocket endpoint info only.
- Error messaging should say “Host app unavailable” or “Codex host offline”, not “SSH failed”.

## Discovery and Protocol Changes

## 1. Discovery Contract

Define a Bonjour service for the macOS host app, for example:

- Service type: `_litter._tcp` or `_codex._tcp`
- TXT record fields:
- `name`
- `port`
- `proto=ws`
- `version=1`
- `approval=host_prompt`
- `platform=macos`

Mobile discovery should treat this as the primary remote source. Existing subnet probing can remain, but only to confirm websocket reachability, not SSH reachability.

## 2. Manual Tailscale Path

Support this from day one:

- User opens macOS app.
- App shows Tailscale hostname/IP and port.
- User enters that once on mobile if Bonjour is unavailable across the tailnet.

This avoids blocking the cutover on tailnet-wide discovery.

## 3. Device Approval Model

The only auth model should be host-managed device approval:

- When an unknown device attempts to connect, the macOS app shows an allow/disallow prompt.
- If allowed, that device is written to a persistent allowlist and future connections are accepted automatically.
- If disallowed, that device is written to a persistent blocklist and future connections are rejected automatically.
- The macOS app settings UI must let the user review and remove trusted or blocked devices later.

This should behave like local device trust, not like credential-based login.

## 4. Recommended Device Identity Scheme

Use an app-generated persistent device identity on each mobile install:

- On first launch, the mobile app generates an Ed25519 keypair.
- The private key stays in secure storage on device:
- iOS Keychain.
- Android encrypted storage / Android Keystore-backed storage.
- The public key fingerprint becomes the canonical device identity used by the macOS host.
- The mobile app also sends human-readable metadata with the connection attempt:
- device name
- platform (`ios` or `android`)
- app install id
- app version

Recommended trust model:

1. Mobile opens a websocket connection to the host app endpoint.
2. Before the host proxies traffic to `codex app-server`, it requires a signed handshake from the mobile app.
3. The handshake includes the device public key, a host-provided nonce, and the device metadata.
4. The host verifies the signature and uses the public key fingerprint as the durable identity.
5. If the fingerprint is allowlisted, the host accepts and proxies the session.
6. If the fingerprint is blocklisted, the host rejects immediately.
7. If the fingerprint is unknown, the host shows the allow/disallow prompt and then stores the decision permanently.

Why this is the right default:

- Stable across normal reconnects.
- Does not depend on fragile OS identifiers.
- Works on both iOS and Android with the same model.
- Lets the host remember a device even if its IP changes on LAN or Tailscale.
- Keeps trust decisions local to the host app.

Expected behavior:

- Reinstalling the mobile app creates a new identity and should prompt again.
- Clearing app secure storage creates a new identity and should prompt again.
- Renaming the phone does not change identity; it only changes display metadata.

Host app UI should display a trusted/blocked device using:

- last known device name
- platform
- abbreviated public key fingerprint
- first seen / last seen timestamps

This is the identity scheme the plan should assume unless implementation testing uncovers a platform-specific storage issue.

## Migration Sequence

## Phase 0: Design Lock

- Finalize the host app responsibility boundary: own network exposure, own process supervision, no SSH.
- Finalize discovery service name and TXT schema.
- Finalize the device identity scheme used for trust decisions.
- Decide whether the app embeds/proxies Codex or shells out to installed `codex`.

Exit criteria:

- One written host protocol contract.
- One written device approval and identity contract.

## Phase 1: Build the macOS Host App

- Create `apps/macos` as a native SwiftUI/AppKit target.
- Implement menu bar shell and settings screen.
- Implement host supervisor for starting/stopping `codex app-server`.
- Implement bind/proxy strategy so the endpoint is reachable from phone.
- Implement Bonjour advertisement.
- Add diagnostics and failure UX.

Exit criteria:

- iPhone on same LAN can connect to the macOS-hosted websocket with a test client.
- App survives Codex restart/failure and updates status correctly.

## Phase 2: Add Mobile Support For Host App Endpoints

- Update iOS discovery to prefer the new Bonjour service.
- Update Android discovery to prefer the new Bonjour service.
- Add or refine manual server entry for hostname/IP plus port.
- Ensure existing websocket transport code works unchanged against the host app.

Exit criteria:

- Both mobile platforms can connect to the host app without any SSH code path.

## Phase 3: Remove SSH UX and State Paths

- Remove SSH login sheets/forms.
- Remove SSH credential storage.
- Remove SSH-only discovery results.
- Remove SSH-specific copy, settings, and analytics/events if any.

Exit criteria:

- No user-visible SSH references remain.
- Discovery only yields directly connectable servers.

## Phase 4: Remove SSH Implementation And Dependencies

- Remove `swift-nio-ssh` and related iOS code.
- Remove JSch and related Android code.
- Remove obsolete saved-state migration branches if safe.
- Regenerate Xcode project from [apps/ios/project.yml](/Users/lukestembp/Workspaces/tools/litter/apps/ios/project.yml) if iOS structure changes.

Exit criteria:

- Repo builds without SSH libraries.
- No source references remain for SSH transport.

## Phase 5: QA and Release Cutover

- Test LAN discovery on iPhone, iPad, Android emulator/device.
- Test manual Tailscale connection on iPhone and Android.
- Test first-connect allow/disallow prompt while mobile session list is open.
- Test allow leading to permanent future access.
- Test disallow leading to permanent future rejection.
- Test reconnect after Mac sleep/wake, Wi-Fi change, and Tailscale reconnect.
- Update docs and onboarding.

Exit criteria:

- Release checklist signed off with the macOS host app as the only remote host path.

## Data and Compatibility Strategy

Because this is a hard cutover:

- Existing saved SSH credentials should be ignored and removed on upgrade.
- Existing saved SSH-discovered servers should be migrated only if they already have a direct websocket endpoint; otherwise drop them.
- Existing direct websocket saved servers can remain.
- Approved and blocked device lists become new host-app-owned state and do not require mobile migration.

Recommended approach:

- Run a one-time migration that prunes `source == ssh` server entries and clears credential stores.
- Show a short release note: remote connections now require the macOS Litter Host app.

## Risks

## Product Risks

- Tailscale discovery may not be as seamless as LAN Bonjour.
- Users without `codex` installed or updated on macOS will hit host-app startup failures.
- Poor device identity design could cause repeat prompts for the same physical device.
- Mistaken permanent denies need an obvious recovery path in the macOS app.

## Technical Risks

- `codex app-server` may not reliably bind to non-loopback interfaces on every version.
- Sleep/wake and network-interface churn can invalidate the advertised endpoint.
- Mobile discovery currently conflates “reachable machine” with “connectable Codex host”; that assumption must be removed cleanly.

## Delivery Risks

- macOS app work is net-new product surface.
- Hard cutover means the host app must be stable before removing SSH.

## Decisions To Make Up Front

1. Whether the host app shells out to user-installed `codex` or bundles its own runtime.
2. What stable device identity the host uses for allow/block decisions.
3. Whether v1 supports only manual Tailscale entry or also tailnet discovery.
4. Whether the public endpoint is direct `codex app-server` bind or app-owned proxy.

My recommendation:

1. Shell out to installed `codex` first.
2. Use a host-issued persistent device identity and keep approval entirely host-side.
3. Manual Tailscale entry in v1.
4. App-owned proxy if direct non-loopback binding is not completely reliable.

## Concrete Repository Work Items

## New

- `apps/macos/` native host app target.
- Host discovery/protocol document.
- Mobile manual-server UX refinement where needed.

## Delete

- iOS SSH session manager and login UI.
- Android SSH session manager, credential store, and login UI.
- SSH-related discovery copy and server-source branches.

## Update

- iOS network discovery and discovered server model.
- Android network discovery and UI state model.
- Docs: quickstart, architecture, release checklist.

## Recommendation

Proceed with a strict replacement strategy:

1. Build the macOS host app to production viability first.
2. Land mobile support for direct host-app websocket discovery/manual entry.
3. Remove SSH completely in the same release train once the host app is verified.

The important discipline is to avoid a half-state where the macOS app exists but SSH remains the real fallback. If the goal is simpler setup and lower support burden, the repository should converge on one remote-host story only: mobile connects to the macOS Litter Host app over websocket.
