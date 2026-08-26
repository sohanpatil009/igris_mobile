# IGRIS Mobile — Companion App for the IGRIS Ecosystem

IGRIS Mobile is the **Android companion** to the IGRIS cross-platform device ecosystem. It turns your phone into a first-class node in the mesh: sync the clipboard in both directions with your PC, mirror phone notifications to your desktop, and receive files via FastSwap (LocalSend v2.0) — all over your LAN, with no cloud, no account, and no internet.

Built with **Flutter** and **Dart**, speaking the same wire protocols as the Rust desktop app (`igrisv4`).

---

## Features

### Devices & Pairing
- **LAN Discovery** — Probes every IP on the local `/24` subnet (HTTP + TLS probe ports) every 30 seconds
- **Link/Unlink** — One-tap HTTPS pairing with the desktop app; trusted peers are persisted across restarts
- **TLS Everywhere** — All peer traffic uses TLS with a bundled self-signed certificate

### Universal Clipboard Sync
- **Both directions** — Copy on your PC → paste on your phone; copy on your phone → paste on your PC
- **Loop-proof** — SHA-256 content hashing prevents echo and feedback loops between devices
- **Push + Poll** — Incoming text is pushed from peers over TLS; the phone's own clipboard is polled (1 s) and pushed when it changes
- **Platform caveat** — Android 10+ restricts background clipboard reads: the phone only reads its own clipboard while the app is in the foreground

### Notification Mirror
- **Listener Service** — A `NotificationListenerService` captures every notification (WhatsApp, Snapchat, calls, …) even in the background
- **Real-time push** — Captured notifications are forwarded over TLS to every trusted peer's notification center
- **Settings toggle** — Check/enable notification access directly from the Settings tab

### FastSwap File Receive
- **LocalSend v2.0 Protocol** — Receives files from any LocalSend-compatible sender (including the IGRIS desktop app)
- **TLS Encrypted** — Self-signed TLS termination on the dedicated proxy port
- **Approval Flow** — Incoming transfers wait for your **ACCEPT** (60-second window)
- **Save location** — Files land in the app documents directory (`app_flutter/IGRIS/`)

---

## Architecture

```
lib/
├── main.dart                      # App entry (dark cyan Material theme)
├── net/
│   ├── models.dart                # DTOs matching the desktop serde payloads exactly
│   ├── eco_client.dart            # TLS HTTP client (shared insecureTlsClient) + all eco endpoints
│   ├── eco_server.dart            # Phone-side REST server :53327 + TLS proxy :53328
│   ├── discovery.dart             # /24 subnet scan (254-IP batches, 800 ms probe timeout)
│   ├── clipboard_manager.dart     # 1 s poll, SHA-256 diff, push to trusted peers
│   ├── localsend_client.dart      # FastSwap sender (prepare → confirm → upload)
│   ├── localsend_server.dart      # FastSwap TLS receiver :53318 (approval flow, save to IGRIS/)
│   └── notification_bridge.dart   # EventChannel from NotificationListenerService
├── state/
│   ├── identity.dart              # device_id / device_name / trusted_ips (persisted)
│   ├── app_state.dart             # ChangeNotifier: devices, transfers, notifications
│   └── ecosystem_service.dart     # Orchestration (server starts, scan timer, pairing)
└── screens/
    ├── home_screen.dart           # Devices tab (scan, link, unlink)
    ├── clipboard_screen.dart      # Local clipboard history + manual sync
    ├── notifications_screen.dart  # Mirrored notifications
    ├── files_screen.dart          # FastSwap receive/send + approvals
    └── settings_screen.dart       # Notification access, identity, server status
```

### Networking Map

| Port  | Scheme | Service |
|-------|--------|---------|
| 53317 | HTTP   | FastSwap LocalSend v2 server (LocalSend clients) |
| 53318 | TLS    | FastSwap TLS proxy — inbound file uploads |
| 53327 | HTTP   | Ecosystem REST API (`/api/ecosystem/v1/*`) |
| 53328 | TLS    | Ecosystem TLS proxy — inbound clipboard/notification sync |

All endpoints mirror the desktop app exactly (`info`, `clipboard/sync`, `notification/sync`, `pair/request`, `pair/untrust`, and the LocalSend v2 `info` / `prepare-upload` / `confirm-upload` / `upload`).

### Platform Channels

| Channel | Purpose |
|---------|---------|
| `igris/notifications` (EventChannel) | NotificationListenerService → Flutter bridge |
| `igris/settings` (MethodChannel) | `hasNotificationAccess` / `openNotificationAccess` |

---

## Quick Start

### Prerequisites
- Flutter SDK (stable) + Android toolchain (cmdline-tools, licenses accepted)
- Android 8+ device (tested on Android 15, Xiaomi POCO F6)
- The IGRIS desktop app (`igrisv4`) on the same LAN

### Build & Install
```bash
flutter create --project-name igris_mobile --org com.igris --platforms android .
flutter pub get
flutter build apk --debug
# USB device:
adb install build/app/outputs/flutter-apk/app-debug.apk
```

Xiaomi note: enable **Install via USB** in Developer options, or push + `pm install -r`:
```bash
adb push build/app/outputs/flutter-apk/app-debug.apk /data/local/tmp/igris.apk
adb shell pm install -r /data/local/tmp/igris.apk
```

### Pair With Your PC
1. Launch the app and the desktop IGRIS on the same network
2. Devices tab → wait one scan cycle → tap the PC's entry → **LINK**
3. Copy text on either device — it appears on the other instantly

### Enable Notification Mirroring
1. Settings tab → **Notification access** → enable for IGRIS in Android Settings
2. New phone notifications are pushed to linked PCs automatically

### Receive Files
1. Files tab (shows *Listening on port 53318*)
2. Send from the desktop FastSwap panel (or any LocalSend app)
3. Tap **ACCEPT** within 60 seconds
4. Files are saved under the app's documents directory (`IGRIS/`)

---

## Live-Tested (desktop ↔ Android on same LAN)

| Capability | Result |
|-----------|--------|
| Phone `:53327` / `:53328` / `:53318` servers | ✅ all respond with correct payloads |
| Pairing handshake (desktop ↔ phone) | ✅ `trusted: true` on both sides |
| Desktop → phone clipboard push | ✅ received + applied |
| Phone → desktop clipboard push | ✅ desktop clipboard updated |
| FastSwap file receive (desktop → phone) | ✅ file saved, contents match |
| Notification capture (WhatsApp, Snapchat, shell) | ✅ listener + bridge forwarding |
| Phone → desktop notification push | ✅ endpoint accepts (desktop event-bus deadlock fixed) |

Known limitations:
- Android 10+ blocks background clipboard *reads* — the phone polls its own clipboard only in the foreground
- Received files are stored app-private (`app_flutter/IGRIS/`), not in public `Download/`
- Notifications need Android's Notification access enabled once per install

---

## Development

```bash
flutter analyze        # static analysis (0 issues expected)
flutter test           # widget tests
flutter build apk      # release/debug APK
```

Debug logging is available via `adb logcat -s flutter` with these tags:
`[IGRIS-ECO-SERVER]`, `[IGRIS-CLIPBOARD]`, `[IGRIS-NOTIF]`, `[IGRIS-FILES]`.

### Build gotchas (fixed)
- Kotlin daemon cache corruption → `kotlin.incremental=false` + in-process strategy in `android/gradle.properties`
- `file_picker` 11.x requires AGP 9 built-in Kotlin → pinned to `^10.3.9`
- JVM target mismatch → `subprojects` block in `android/build.gradle.kts` sets `jvmTarget = 17`
- Stale `GeneratedPluginRegistrant.java` → delete and regenerate

---

## Roadmap

- [x] LAN discovery + pairing/trust with persistence
- [x] Bidirectional clipboard sync
- [x] Notification mirror (listener → bridge → TLS push)
- [x] FastSwap file receive (LocalSend v2.0, TLS, approval flow)
- [ ] Public `Download/IGRIS/` save location (SAF storage)
- [ ] FastSwap send from phone (pick files → push to desktop)
- [ ] Image/file clipboard sync
- [ ] Pairing request UI (accept/deny on phone)
- [ ] Relay mode for non-LAN peers

---

## License

MIT
