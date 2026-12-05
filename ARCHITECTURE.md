# Architecture & Code Map — Room · Tuya Light

> Working document for AI assistants / contributors. Written after a full-repo read
> (commit `4e94740`). Purpose: make targeted changes without re-scanning the repo.
> Companion doc: [`PLAN.md`](PLAN.md) (proposed fixes, phased).

---

## 1. Project overview

Flutter app controlling Tuya Wi-Fi RGB+CCT smart lights **directly over LAN**
(TCP `:6668`, no cloud). Targets **Windows** (with native tray) and **iOS**.
All UI is a dark "OLED Night Mode" theme. Single-device design: one light at a time.

- Language: Dart `^3.14.0`, Flutter stable
- ~5,500 lines of Dart in `lib/`, ~940 lines of native C++ in `windows/runner/`
- `flutter analyze` → clean. `flutter test` → 22/22 passing (verified locally).
- Toolchain on this machine: `C:\flutter\bin\flutter`, Python `tinytuya` installed
  at `...\Python312\Lib\site-packages\tinytuya` (useful as protocol reference).

## 2. External dependencies (pubspec.yaml)

| Package | Used by | Why |
|---|---|---|
| `material_ui: ^1.1.0` | **every** lib file + tests | Third-party re-packaging of Flutter Material. Imports are `package:material_ui/material_ui.dart` (NOT `flutter/material.dart`). **Any widget edit must keep this import style consistent.** |
| `tinytuya: 0.1.1` (pinned) | `services/tuya_protocol_client.dart` only | Uses `BulbDevice` (DP presets A/B/C, `defaultDpSetA/B/C`, `rgbToHexvalue`, `hexvalueToRgb/Hsv`, `detectBulb`, `generatePayload`), `AESCipher` (ECB <3.5, GCM 3.5), `deviceScan` (UDP), command-type consts (`dpQuery`, `control`, `sessKeyNegStart/Resp/Finish`, `heartBeat`, `updatedps`, `dpQueryNew`, `lanExtStream`), `tcpPort` (6668), `TinyTuyaException`, `DecodeError`. |
| `crypto: ^3.0.8` | protocol client | HMAC-SHA256 for v3.4 hmac frames + v3.5 session negotiation. NOTE: the app implements its own CRC32 (`_crc32`), not from this package. |
| `flutter_secure_storage: ^11.2.0` | `secure_config_store.dart` | DPAPI (Windows) / Keychain (iOS) persistence of local_key. |
| `window_manager: ^0.5.1` | `desktop_tray_service.dart` | Window size/show/hide/close interception (Windows only). |
| `tray_manager: ^0.5.3` | `desktop_tray_service.dart` | Tray icon + tooltip only. The right-click menu is NOT from tray_manager — it is a custom MethodChannel into native Win32 `TrackPopupMenuEx` (see §6). |
| `file_picker: ^13.4.1` | `setup_screen.dart` | Import `tuyadevices.json`. |
| `flutter_lints: ^6.0.0` | dev | `analysis_options.yaml` uses stock `flutter_lints` + excludes build/android/ios/windows. |

Known-updatable (checked Dec 2025): tray_manager 0.9.2, window_manager 0.7.2,
material_ui 1.12.0 — upgrades are API-risky, not done.

## 3. Layer diagram & dependency direction

```
main.dart
  └─ LightController ──────────────┐          (app-wide ChangeNotifier; single source of truth)
       ├─ SecureConfigStore        │              persistence (JSON in Keychain/DPAPI)
       ├─ TuyaBulbClient (iface)   │              ← seam for fakes in tests
       │    └─ LiveTuyaBulbClient  │                 raw sockets + Tuya codec + LAN discovery
       └─ models: LightDeviceConfig / LightState / LightPresets
  └─ DesktopTrayService (Windows-only)
       ├─ listens to LightController (icon/tooltip/menu rebuild)
       ├─ tray_manager (icon+tooltip) + window_manager (lifecycle)
       └─ MethodChannel "com.local.tuyalight/desktop" → flutter_window.cpp
            (showPopupMenu → Win32 dark TrackPopupMenuEx; bringToFront;
             WM_POWERBROADCAST → "onSystemResume")
  └─ TuyaLightApp (app.dart)
       ├─ SetupScreen  (no config or editing) ── callbacks into LightController
       └─ HomeScreen   (configured) ── listens to LightController
            └─ widgets: AmbientGlowCanvas, PowerHeroButton, TactileSlider,
               WhitePresetsPanel, ColorPresetsPanel (→ SpectrumPad), ConnectionPill
```

Rule of thumb: **models ← services ← ui**. UI never touches sockets or storage.
`LightController` is the only object the UI listens to (`ListenableBuilder`).

## 4. File-by-file map

### `lib/main.dart` (24 lines)
Bootstrap. `LightController()` → `initialize(waitForInitialConnect: false)`
(loads saved config, kicks off non-blocking `refreshStatus`) → if Windows,
`DesktopTrayService.initialize()` → `runApp(TuyaLightApp(...))`.
NOTE: `initialize(waitForInitialConnect: true)` path exists but is unused by main
(only tests use the default `true`).

### `lib/app.dart` (115 lines)
`TuyaLightApp` (StatefulWidget, `WidgetsBindingObserver`).
- `didChangeAppLifecycleState(resumed)` → quiet `refreshStatus(allowDiscoveryFallback: true)` (wake sync).
- Routes: `!controller.hasConfig || _editingConfig` → `SetupScreen`, else `HomeScreen`.
- Holds MaterialApp theme: bg `#0B0C10`, primary `#FFB26B`, dark always.
- `_editingConfig` is local state — setup screen doubles as "settings".

### `lib/models/light_device_config.dart` (151 lines)
`LightDeviceConfig` — immutable `{name, deviceId, ip, localKey, version(double)}`.
- `fromJson` / `toJson` (keys: `name,id,ip,local_key,version`).
- ⚠️ `defaultDeviceId = 'd7c4b8ba96d5622f0d1t1x'`, `defaultIp = '192.168.7.3'` —
  **author's personal device**, used as fallbacks everywhere (see PLAN.md bug #1).
- `parseImportInput(raw)`: accepts (a) raw ≥16-char local key string → config with
  defaults; (b) JSON list or `{"devices":[...]}`; prefers entry whose id ==
  `preferredDeviceId`, else first entry with non-empty `local_key`/`key`.

### `lib/models/light_presets.dart` (207 lines)
- `WhitePreset` {id, name, subtitle, kelvin, cctPercent?, rgbAssist?, swatch};
  `LightPresets.whites` (6: max_warm 0%, candle_amber RGB-assist, warm_glow 14%,
  eggshell 26%, soft_linen 40%, neutral_task 55%).
  `LightPresets.nightSafeColors` (7 RgbPreset: ember, sunset_peach, warm_gold,
  dusty_rose, soft_lavender, deep_ocean, sage_mist).
- `LightPresets.defaultMaxWarmthPercent = 65` (warmth slider cap unless unlocked).
- `LightColorMath`: `cctPercentToKelvin` (2700+3800·t), `cctPreviewColor`,
  `colorToHex`, `tryParseHex`, `scaleColorByBrightness` (HSV value scaling).

### `lib/models/light_state.dart` (117 lines)
`LightState` immutable + `copyWith` (with `clearActivePreset` / `clearStatusMessage`
flags). `enum LightMode {white, colour}`, `enum ConnectionStatus
{disconnected, connecting, scanning, connected, offline}`.
Defaults: brightness 70, cct 14, baseColor `0xFFFF6B2B`, activePresetId 'warm_glow'.
Derived: `activeVisualColor`, `ambientGlowStrength`, `hsv`, `hexCode`, `activeKelvin`.
NOTE: `copyWith` cannot clear `bulbType`/`activeIp` (no clear-flags for those).

### `lib/services/secure_config_store.dart` (53 lines)
`SecureConfigStore` — `loadConfig/saveConfig/clearConfig` (key
`tuya_room_device_config_v1`) + `loadCoolDaylightUnlocked/save...`
(`tuya_unlock_cool_daylight_v1`, 'true'/'false' strings).
All methods overridable (tests subclass it with an in-memory map).
Uses `const FlutterSecureStorage(aOptions: AndroidOptions())` — Android options
are irrelevant (iOS/Windows targets) but harmless.

### `lib/services/tuya_protocol_client.dart` (1,159 lines) — THE core file
Three parts:

**(a) `BulbDpsSnapshot`** — normalized DPS read model {isOn, mode('white'|'colour'),
brightnessPercent 1..100, cctPercent 0..100, rgb[3], hsv[3], bulbType 'A'|'B'|'C'}.

**(b) `abstract class TuyaBulbClient`** — the test seam. Methods: `config` getter,
`updateConfig`, `queryStatus`, `setPower`, `setWhite`, `setColor`,
`discoverDeviceIp`, `dispose`. Test fakes: `_FakeTuyaClient` / `_StubClient` in tests.

**(c) `LiveTuyaBulbClient implements TuyaBulbClient`** — key members:

| Member (~line) | Role |
|---|---|
| `_prefix55aa/_prefix6699`, `_noHeaderCmds`, `_udpScanActive`(static!) | frame consts; UDP-scan mutex shared across instances |
| `_rebuildHelper()` (130) | rebuilds `BulbDevice` helper from config; **always pre-seeds Type B** then `detectBulb` auto-corrects on first status |
| `_applyBulbPreset(type)` (144) | copies tinytuya `defaultDpSetA/B/C` into helper, stringifies non-`value_*` entries |
| `_synchronized(action)` (171) | spin-lock mutex so socket ops serialize; schedules idle close after |
| `_scheduleIdleClose` (191) | closes socket after `idleSocketTtl` (default 2.5 s) idle |
| `queryStatus` (202) | dpQuery → `_sendAndDecodeWithRetry(expectJsonPayload: true)` → `_parseSnapshot` |
| `setPower/setWhite/setColor` (217–287) | build DPS map from helper dpset → `_sendDps` |
| `_sendDps` (289) | `helper.generatePayload(command: control, data: dps)` → send |
| `discoverDeviceIp` (371) | coalesces in-flight discovery (`_inFlightDiscovery`) |
| `_discoverDeviceIpImpl` (389) | races UDP branch (`_udpScanMatchingIps`, ≤2 s) vs TCP branch (`_tcpDiscoverMatchingIp`), first verified winner via `finishBranch` |
| `_udpScanMatchingIps` (429) | tinytuya `deviceScan`, filters `gwId == config.deviceId` ⚠️ breaks with wrong default id (PLAN #1) |
| `_verifyCandidateIp` (450) | spawns throwaway `LiveTuyaBulbClient` w/ 1.2 s timeout, `queryStatus()` as auth check |
| `_tcpDiscoverMatchingIp` (467) | enumerates IPv4 interfaces (skips VPN/virtual via `isPrivateLanAdapterName`), per-/24 batches of 48 `_probePort6668` (350 ms connect timeout), then verifies hits in batches of 4 |
| `isPrivateLanAdapterName` (579) / `isPrivateLanIpv4` (618) | static, unit-tested filters |
| `_sendAndDecodeWithRetry` (629) | ensureConnected → clear rxBuffer → write → `_readFrame` (+1 extra 220 ms frame attempt for queries) → `_decodePayload`; one retry only if a pre-existing socket dropped. ⚠️ no seqno/cmd correlation (PLAN #2) |
| `_ensureConnected` (676) | TCP connect (`connectionTimeout` 2 s, tcpNoDelay), listen into `_rxBuffer`+`_rxWaiters`; for v≥3.4 runs `_negotiateSessionKey` |
| `_closeSocketSafe` (724) | drains waiters w/ error, closes socket+sub, clears buffer/session |
| `_negotiateSessionKey` (749) | v3.4/v3.5 handshake: random 16-byte local nonce → step2 (v3.4: ECB-decrypt with local key) → verify HMAC(localKey, localNonce) → step3 HMAC(localKey, remoteNonce) → sessionKey = ECB(xor) [3.4] or GCM(xor, iv=localNonce[:12])[12:28] [3.5]. **Matches Python tinytuya `XenonDevice._negotiate_session_key*` byte-for-byte (verified).** |
| `_encodePacket` (823) | v3.5: 18-byte 6699 header + GCM(payload, aad=header[4:]) — output is `nonce‖ct‖tag` (tinytuya AESCipher concatenates) + `0x9966` suffix. v3.4: 55AA + version-header + ECB-pad + hmac(32)+suffix (endFmt 36). v3.2/3.3: ECB + CRC32 (endFmt 8). ⚠️ v3.5 IV is timestamp-derived via tinytuya default (PLAN #4) |
| `_readFrame` (910) | `_recvExact(20)` → find 55AA/6699 pattern → parse header → read remainder → GCM-decrypt (6699, iv first 12, tag last 16) or slice retcode/payload (55AA, `data[16] != 0x7B` ⇒ retcodeLen 4) |
| `_decodePayload` (1001) | version-dependent: v3.4 ECB-decrypt + strip ver-header; v3.2/3.3 strip ver + ECB-decrypt w/ **localKey** (pre-negotiation frames); JSON decode; errors → `{'Error': ...}` |
| `_recvExact` (1057) | buffer+waiter reads w/ `connectionTimeout`, 2 tries |
| statics: `_hmacSha256`, `_bytesEqual`, `_startsWithAt`, `_findPattern`, `_crc32` (1096–1140) | pure helpers — easily unit-testable |

### `lib/services/light_controller.dart` (587 lines)
`LightController extends ChangeNotifier` — the app's brain.
Fields: `_config`, `_client` (built via injectable `_clientFactory`), `_state`,
`_debounceTimer` + `_pendingAction` (110 ms drag debounce with guaranteed trailing
final send), `_configGeneration` + `_refreshToken` (staleness guards — every async
path re-checks both), `_lastAutoScanFailedAt` (5 s scan-spam cooldown),
`_inFlightDiscovery` (controller-level coalescing).

Key methods:
- `initialize({waitForInitialConnect})` — load config+pref; if waiting, goes
  through `applyDeviceConfig`; else sets client + fire-and-forget refresh.
- `applyDeviceConfig(cfg, {persistToStore})` — bumps generation, saves, updates
  client, forced refresh. ⚠️ does NOT cancel `_debounceTimer` (PLAN #7).
- `clearDeviceConfig` — full reset (does cancel debounce).
- `scanLanForIp(candidate)` — throwaway client probe for Setup screen.
- `refreshStatus({allowDiscoveryFallback, quiet, force})` — queryStatus; on null +
  fallback → scanning state → `_coalescedDiscover` → update config/persist new IP →
  re-query → `_reconcileSnapshot` or offline state.
- `_reconcileSnapshot` — maps snapshot into LightState; colour-mode brightness comes
  from HSV value; ⚠️ relies on `_parseSnapshot` already surviving bad casts.
- `togglePower/setPower` — optimistic + `_dispatchWithAutoRecovery`.
- `applyWhitePreset` — RGB-assist path (Candle Amber → `setColor` scaled by
  brightness) vs CCT path (`setWhite`); auto-unlocks cool daylight if preset CCT > 65.
- `applyRgbPreset` — `setColor` with brightness-scaled color.
- `updateBrightness / updateWarmth / updateManualColor` — optimistic state +
  `_scheduleDebouncedSend(isFinal)`; `updateWarmth` clamps to 65 unless unlocked and
  re-matches preset ids by exact CCT.
- `setCoolDaylightUnlocked` — persist + clamp CCT back to 65 + re-send if needed.
- `_sendCurrentLightState` — brightness drag final-flush dispatcher.
- `_scheduleDebouncedSend / _cancelPendingDebouncedSend` — the debounce engine.
- `_dispatchWithAutoRecovery(command)` — run command; on failure: cooldown check →
  discover → retry once → connected/offline. All guarded by generation.

### `lib/services/desktop_tray_service.dart` (567 lines) — Windows only
- Pure functions (unit-tested, `@visibleForTesting`): `selectTrayIconAsset`,
  `formatTrayTooltip` (≤127 chars), `buildTrayMenuSpec` (menu tree of
  `TrayMenuSpecItem{normal|separator|submenu, id, label, enabled, checked}`).
- `DesktopTrayService with WindowListener, TrayListener`:
  - 400×700 window options, `setPreventClose(true)`, close/minimize → hide to tray.
  - MethodChannel `com.local.tuyalight/desktop`: inbound `onSystemResume`
    (from WM_POWERBROADCAST) → quiet refresh; outbound `showPopupMenu` (menu items
    → native), `bringToFront`.
  - `onTrayIconMouseDown` = left click → **togglePower** (no config → show window).
  - `onTrayIconRightMouseDown` → `_openContextMenu` → native menu → `handleMenuAction(id)`.
    Menu ids: `toggle_power`, `reconnect_lan`, `brightness:<pct>`, `white:<idx>`,
    `rgb:<idx>`, `show_window`, `hide_window`, `exit_app`.
  - `_backgroundSyncTimer`: 45 s period, refresh only **when connected**
    (`allowDiscoveryFallback: false`) — offline bulbs aren't auto-retried (PLAN QoL).
  - `exitApp` → dispose + `controller.dispose()` + `destroy()`. ⚠️ `onWindowClose`
    lacks `_isDisposing` guard (PLAN #8).

### `lib/ui/screens/setup_screen.dart` (642 lines)
Onboarding/settings form. Import via `file_picker` (`.json`) or paste field
(live-parse on text change when starting with `{`/`[`); Device Details expander
(Name/Device ID/LAN IP/Version) + "Auto-Find Light IP on LAN" → `widget.onScanIp`.
`_buildDraftConfig()` → `parseImportInput` then ⚠️ `.copyWith(deviceId: preferredId,
ip: fallbackIp, version: fallbackVer)` overwrites parsed fields with text-field
values (PLAN #6). Save → `onSaveConfig`; "Forget Saved Key" → `onClearConfig`.

### `lib/ui/screens/home_screen.dart` (498 lines)
Listens to controller. Layout: `_TopHeaderBar` (name, `ConnectionPill` w/ tap →
forced refresh, minimize-to-tray + settings icons) → `_StatusBanner` (scanning/
offline w/ retry) → `PowerHeroButton` → brightness `TactileSlider` → presets.
≥700 px width: two-column (Whites | Colors); narrow: `_ModeSegmentedControl` tabs +
AnimatedSwitcher. All preset/slider callbacks delegate to controller.

### `lib/ui/widgets/` (7 files)
- `ambient_glow_canvas.dart` (50) — radial glow backdrop driven by
  `activeVisualColor` + `ambientGlowStrength`.
- `power_hero_button.dart` (162) — big circular power toggle.
- `tactile_slider.dart` (192) — custom slider (tap/drag, haptics). ⚠️ `valueFor`
  maps over full width while thumb travels `width − 24` (PLAN #9).
- `white_presets_panel.dart` (232) — 2-col preset grid + warmth slider + unlock toggle.
- `color_presets_panel.dart` (464) — RGB preset chips + `SpectrumPad` + hex input
  (copy/paste, apply at 6 chars) + collapsible H/S/R/G/B fine sliders. Hex field
  syncs from state only when unfocused (`didUpdateWidget` + focus listener).
- `spectrum_pad.dart` (169) — CustomPaint hue×saturation pad, dot position clamped
  but `colorAt` unclamped (minor inconsistency).
- `connection_pill.dart` (118) — status chip.

### `windows/runner/` (native, ~940 lines)
- `main.cpp` — standard Flutter runner; ⚠️ window title `L"Room · Tuya Light"` has a
  raw non-ASCII char (PLAN nit #10); `SetQuitOnClose(true)` (Dart intercepts close).
- `flutter_window.cpp` (355) — the interesting one:
  - `DarkMenuScope` — private uxtheme.dll ordinal exports (135/133/104/136) to force
    dark popup menus; skips under high-contrast.
  - `BuildMenuRecursive` — EncodableMap items → `HMENU` (submenu via MF_POPUP +
    CreatePopupMenu; ids via incrementing UINT → id_map).
  - `ShowTrayPopupMenu` — hidden WS_EX_TOOLWINDOW host window, `SetForegroundWindow`
    per KB135788, `TrackPopupMenuEx(TPM_RETURNCMD|TPM_RIGHTBUTTON)`, post WM_NULL.
  - `BringToFront` — AttachThreadInput dance for foreground steal.
  - `MessageHandler` — WM_POWERBROADCAST (PBT_APMRESUMESUSPEND/AUTOMATIC) →
    invokes `onSystemResume` on the channel.
- `win32_window.cpp/.h` — stock-ish Flutter template window.

### `ios/Runner/`
`Info.plist` has `NSLocalNetworkUsageDescription` (required for iOS 14+ LAN).
Standard scene delegate. No background modes (no background fetch — QoL idea).
iOS builds are unsigned via `.github/workflows/ios-build.yml` (macos-latest,
push-to-main or manual dispatch → `RoomLight-unsigned.ipa` artifact).

### `test/` (5 files, 22 tests)
- `light_controller_test.dart` — controller behavior w/ `_InMemoryStore` +
  `_FakeTuyaClient`: reconcile/toggle, debounce+final flush, candle RGB assist,
  UDP-fallback discovery, mid-session IP relocation, `isPrivateLan*` statics.
- `tuya_config_parser_test.dart` — `parseImportInput` variants.
- `light_presets_test.dart` — preset lists/hex/Kelvin math.
- `desktop_tray_service_test.dart` — tooltip/icon/menu-spec pure functions.
- `widget_test.dart` — routing (setup vs home), narrow-viewport overflow check.
**Gap: no tests for `LiveTuyaBulbClient` codec/discovery** (PLAN Phase 3).

### Misc
- `test_light.py` — standalone tinytuya smoke script; ⚠️ hardcodes author's device id.
- `native_assets.json`, `.gitignore` (excludes `tuyadevices.json`, `*.key`, etc. — good).
- No LICENSE file.

## 5. Key data flows

**Command flow (e.g. brightness drag):**
`TactileSlider.onChanged` → `controller.updateBrightness(pct, isFinal)` → optimistic
`_notify` + `_scheduleDebouncedSend` → (timer or immediate final) → `_sendCurrentLightState`
→ `_dispatchWithAutoRecovery` → `client.setWhite/setColor` → `_synchronized` →
`_ensureConnected` (+ v3.4+ session negotiation) → `generatePayload` → `_encodePacket`
→ socket → `_readFrame`/`_decodePayload` → bool. On failure: discover IP → persist → retry.

**Status flow:**
`refreshStatus` → `client.queryStatus` → dpQuery → `_parseSnapshot` (tinytuya
`detectBulb` corrects Type A/B/C here) → `_reconcileSnapshot` → UI + tray icon/tooltip.

**Discovery flow:**
query/command fail → `discoverDeviceIp` → race(UDP broadcast gwId match ≤2 s,
TCP /24 sweep of port-6668-open hosts) → `_verifyCandidateIp` (full auth via
queryStatus w/ local key) → new IP persisted via `_store.saveConfig`.

## 6. Cross-cutting gotchas (read before editing)

1. **Material import**: everything uses `package:material_ui/material_ui.dart`.
   Don't mix in `flutter/material.dart` in lib/ (tests import flutter_test directly).
2. **`_configGeneration` + `_refreshToken`**: any new async path in
   LightController must capture and re-check both, or it can stomp newer state.
3. **Socket lifecycle**: one serialized window per client (`_synchronized`),
   idle-closed after 2.5 s. `updateConfig` fire-and-forgets `_closeSocketSafe()`.
4. **tinytuya 0.1.1 quirks**: `AESCipher.encrypt(useIv: true)` returns
   `nonce‖ciphertext‖tag` concatenated; ECB path needs 16-byte-aligned keys;
   `BulbDevice.setMultipleValues` double-wraps `dps` (app avoids it by calling
   `generatePayload` itself).
5. **Version semantics**: config `version` is a double (3.1…3.5). Branching in
   `_encodePacket`/`_decodePayload`/`_ensureConnected` is by `>= / <` ranges —
   keep all three consistent when touching protocol code.
6. **Tray menu ids are stringly-typed** (`'white:2'` etc.) and index directly into
   `LightPresets` lists — reordering presets breaks the tray menu + its tests.
7. **Windows tray left-click toggles power unconditionally** — don't add confirm
   dialogs on that path without checking `_openContextMenu`'s `_openingMenu` reentrancy.

## 7. Verification commands

```powershell
flutter pub get
flutter analyze        # must stay clean
flutter test           # 22 tests must pass
# protocol reference (Python): tinytuya/core/message_helper.py + XenonDevice.py
# Dart reference: %LOCALAPPDATA%\Pub\Cache\hosted\pub.dev\tinytuya-0.1.1\lib\src\
```