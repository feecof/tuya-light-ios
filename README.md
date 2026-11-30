# Room · Tuya Light

A fast, zero-cloud Flutter controller for Tuya Wi-Fi RGB+CCT smart lights and battens on **Windows** and **iOS** — built around a pitch-black OLED Night Mode interface, automatic LAN IP relocation, and native Windows system tray controls.

---

## Features

- **100% Local LAN Control (`v3.1` – `v3.5`)**
  - Direct TCP socket communication over port `6668` with persistent session reuse and idle cleanup.
  - Full Tuya `v3.5` (`6699` frame, AES-128-GCM + session key negotiation) and `v3.1`–`v3.4` (`55AA` frame) support, plus automatic DP schema detection (`Type A` / `Type B` / `Type C`).
- **Zero-Touch LAN Auto-Discovery**
  - Automatically locates your light if its DHCP IP changes on launch, app resume, Windows sleep wake, or mid-session command timeout.
  - Runs Tuya UDP broadcast discovery (`6666`/`6667`/`7000`) concurrently with a filtered `/24` TCP-`6668` sweep (essential on iOS and Windows Wi-Fi networks where UDP broadcasts are dropped or restricted), skipping VPN, cellular, and virtual adapters (`vEthernet`, `WSL`, `utun`, `CloudflareWARP`, `Tailscale`, `WireGuard`) and authenticating candidates using your `local_key`.
- **Native Windows System Tray Experience**
  - **Direct left-click** on the tray icon instantly toggles light power.
  - **Dynamic ON / OFF tray icon** visually dims when the light is turned off (or offline) and glows warm amber when lit.
  - **Dark-mode Win32 right-click menu** with live status, Power toggle, Brightness presets (`10%`–`100%`), quick White & Color scenes, `More Scenes`, `Reconnect / Scan LAN` when offline, `Show Window` / `Minimize to Tray`, and `Exit`.
  - Close (`×`) and Minimize (`−`) hide cleanly to the system tray without leaving taskbar clutter, and background sync reconciles hardware state on wake and at regular intervals.
- **OLED Night Mode Interface**
  - **Whites:** Warm-biased presets (`Max Warm 2700K`, `Candle Amber 2000K` via RGB assist, `Warm Glow 3000K`, `Eggshell 3400K`, `Soft Linen 3900K`, `Neutral Task 4500K`), tactile warmth slider capped at `65%` by default with an optional **Unlock Cool Daylight (66%–100%)** switch.
  - **Colors:** Curated night-safe RGB presets (`Ember`, `Sunset Peach`, `Warm Gold`, `Dusty Rose`, `Soft Lavender`, `Deep Ocean`, `Sage Mist`), interactive 2D Hue/Saturation Spectrum Pad, `#RRGGBB` hex input with copy/paste, and collapsible Hue / Saturation / RGB fine sliders.
  - **Responsive & Debounced:** Optimistic UI updates with `110 ms` drag debouncing and guaranteed trailing final hardware commits.
- **Encrypted Credential Storage**
  - Device configuration (`local_key`, `deviceId`, `ip`, `version`) is stored locally via `flutter_secure_storage` (Windows DPAPI / iOS Keychain) — never in plaintext config files or cloud accounts.

---

## Project Structure

```text
lib/
├── main.dart                         # App bootstrap & Windows tray initialization
├── app.dart                          # Lifecycle wake sync & Setup/Home routing
├── models/
│   ├── light_device_config.dart      # JSON / local_key parser & device config model
│   ├── light_presets.dart            # Curated warm whites, night-safe RGBs & color math
│   └── light_state.dart              # Reactive state & ambient glow calculations
├── services/
│   ├── tuya_protocol_client.dart     # Tuya v3.1–v3.5 TCP client & LAN auto-discovery
│   ├── light_controller.dart         # Optimistic state, debouncer & auto IP recovery
│   ├── secure_config_store.dart      # Encrypted Keychain / DPAPI persistence
│   └── desktop_tray_service.dart     # Windows tray icon, popup menu & window lifecycle
└── ui/
    ├── screens/
    │   ├── home_screen.dart          # Responsive mobile + desktop OLED control UI
    │   └── setup_screen.dart         # Onboarding, tuyadevices.json import & LAN IP scan
    └── widgets/                      # Ambient glow, power hero, sliders, spectrum pad
windows/runner/                       # Native Win32 dark popup menu & foreground focus
ios/Runner/                           # iOS permissions (NSLocalNetworkUsageDescription)
.github/workflows/ios-build.yml       # Automated unsigned IPA build on macOS runners
```

---

## Getting Started

### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (`Dart ^3.14.0`)
- **Windows:** Visual Studio with Desktop C++ workload (for building the Windows desktop app)
- **iOS:** macOS + Xcode, or the included GitHub Actions workflow to build an unsigned `.ipa`

### 1. Run Locally (Windows)

```powershell
flutter pub get
flutter run -d windows
```

To build a standalone Windows release binary:

```powershell
flutter build windows --release
```

The executable is generated at `build\windows\x64\runner\Release\tuya_light.exe`.

### 2. Build for iOS (GitHub Actions)

Pushing to `main` (or manually dispatching the workflow) runs [`.github/workflows/ios-build.yml`](.github/workflows/ios-build.yml) on `macos-latest`, producing `RoomLight-unsigned.ipa` as a downloadable workflow artifact (`flutter build ios --release --no-codesign`) ready for personal sideloading/signing.

### 3. Device Onboarding

On first launch:
1. Click **Import `tuyadevices.json`** (from `tinytuya`) or paste your 16-character `local_key` / JSON snippet directly.
2. Optionally expand **Device Details** and click **Auto-Find Light IP on LAN** to detect the light's current LAN IP automatically.
3. Click **Save & Connect**.

---

## Running Tests & Analysis

```powershell
flutter analyze
flutter test
```

---

## Security & Privacy

- Local credential exports (`tuyadevices.json`, `tuyacreds.json`, `devices.json`, `*.key`) and compiled desktop binaries are excluded in `.gitignore` so sensitive keys are never committed to version control.
- All communication stays strictly between your device and your smart light on the local Wi-Fi network.
