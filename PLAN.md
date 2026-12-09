# PLAN — Bug fixes & improvements (phased)

> Companion to [`ARCHITECTURE.md`](ARCHITECTURE.md). Status legend:
> `[ ]` todo · `[~]` in progress · `[x]` done · `[–]` skipped/won't-do.
> Each phase should end with `flutter analyze` clean + `flutter test` green.
> Prefer one commit/PR per phase (or per bug) so changes stay reviewable.

Guiding rules:
- Don't reorder `LightPresets` lists (tray menu ids index into them).
- Keep `package:material_ui/material_ui.dart` imports consistent in lib/.
- Any new async code in `LightController` must respect `_configGeneration` /
  `_refreshToken` guards.
- No new dependencies without cause.

---

## Phase 0 — Baseline & safety net (do first)

- [x] Clone, run `flutter analyze` (clean) and `flutter test` (22/22) — done 2025-01 review.
- [x] Write `ARCHITECTURE.md` — done.
- [x] `git checkout -b fix/review-pass` working branch; keep `main` untouched.
  → done; all work lands on this branch, one commit per phase.
- [ ] Decide with repo owner whether PLAN.md/ARCHITECTURE.md should be committed
      or kept local (they reference personal-device details; scrub before pushing).
      → **Open**: both files are currently untracked; commit/scrub is an owner call.

## Phase 1 — Quick, low-risk correctness fixes (pure Dart, well-bounded)

Target: small diffs, existing tests still pass, add a regression test per fix.

> **Status 2025-12: DONE** on branch `fix/review-pass` — `flutter analyze` clean,
> `flutter test` 34/34 green (22 original + 12 new regression tests).

- [x] **Bug #5 — `as bool?` crash in `_parseSnapshot`**
  `lib/services/tuya_protocol_client.dart` (~line 330):
  `final isOn = switchDp != null ? dps[switchDp] as bool? : null;`
  throws on firmware reporting switch as int 0/1 → unhandled async error escapes
  `queryStatus()`. Fix: coerce (`is bool ? v : (is num ? v != 0 : null)`), and/or
  wrap `_parseSnapshot` call in try/catch returning `null`.
  Test: snapshot with `{'20': 1}` parses to `isOn == true`.
  → **Done**: added `LiveTuyaBulbClient.coerceBoolDp` (bool/num/string coercion),
  used in `_parseSnapshot`; `_parseSnapshot` call in `queryStatus` wrapped in
  try/catch → null. Tests in `test/tuya_protocol_client_test.dart` (4 tests).

- [x] **Bug #6 — Setup screen clobbers parsed device fields**
  `lib/ui/screens/setup_screen.dart` `_buildDraftConfig()`:
  `parsed.copyWith(deviceId: preferredId, ip: fallbackIp, version: fallbackVer)`
  overwrites values parsed from JSON with text-field contents (prefilled with the
  author's defaults). Fix: only override fields the user actually edited, or
  prefer `parsed.*` unless the field differs from what `_populateFromParsed` wrote.
  Simplest robust approach: track "user edited" flags in `_SmallField` onChanged.
  → **Done**: `_nameEdited/_deviceIdEdited/_ipEdited/_versionEdited` flags set via
  `_SmallField.onChanged`; `_buildDraftConfig` only overrides parsed values with
  fields the user actually edited. Tests in `test/setup_screen_test.dart` (3 tests:
  parsed survives, edited fields win, raw-key path).

- [x] **Bug #9 — Slider tap/value mismatch**
  `lib/ui/widgets/tactile_slider.dart`: `valueFor()` maps `localPos.dx / width`
  but thumb travels `width − 24`. Fix: map over the same travel space
  (`(dx − 12) / (width − 24)` clamped). Same tiny fix in `spectrum_pad.dart`
  (`colorAt` vs clamped dot) — optional.
  → **Done** for `tactile_slider.dart`; 4 widget tests in
  `test/tactile_slider_test.dart`. `spectrum_pad.dart` **reviewed & left as-is**:
  `colorAt` deliberately matches the painted hue gradient (what the user sees),
  and the dot's edge-clamp offset is ≤11 px of visual cosmetics — changing the
  tap mapping would make taps disagree with the gradient beneath them.

- [x] **Bug #7 — debounce not cancelled on config change**
  `lib/services/light_controller.dart` `applyDeviceConfig`: call
  `_cancelPendingDebouncedSend()` at the top (next to `_configGeneration++`).
  Test: schedule debounced send, apply new config, assert no command fires.
  → **Done** + regression test in `test/light_controller_test.dart`.

- [x] **Bug #8 — tray `onWindowClose` reentrancy**
  `lib/services/desktop_tray_service.dart`: early-return `onWindowClose` when
  `_isDisposing`. Trivial. → **Done**.

- [x] **Bug #10a — `main.cpp` non-ASCII literal**
  `windows/runner/main.cpp`: `L"Room \u00B7 Tuya Light"` instead of raw `·`.
  → **Done** (can't verify without a Windows build; low risk).

- [ ] **Housekeeping** *(both need owner sign-off — left open intentionally)*
  - [ ] Add `LICENSE` (ask owner for choice; MIT is the repo vibe).
  - [ ] `pubspec.yaml`: drop `material_ui` → `flutter/material.dart` **only if**
        owner agrees (15 files + 5 test files touch imports; mechanical but wide).
        If declined, leave as-is and note the risk.
        → **Note left as-is for now**: third-party Material re-package is an
        unusual supply-chain surface; migration is mechanical but touches every
        file. Deferred to owner decision.

## Phase 2 — Hardcoded identity & discovery correctness

> **Status: DONE** on branch `fix/review-pass` — `flutter analyze` clean,
> `flutter test` green. Protocol fixes (#2/#3/#4) are regression-tested through
> the Phase 3 fake-device harness.

- [x] **Bug #1 — author's device defaults leak into new-user setups**
  `lib/models/light_device_config.dart`:
  - [x] `defaultDeviceId` / `defaultIp` now `''`; `fromJson` no longer injects
        defaults. Legacy id kept as `legacyPlaceholderDeviceId` const +
        `hasTrustedDeviceId` getter for discovery gating.
  - [x] Raw-local-key paste path: SetupScreen keeps the placeholder id but
        `hasTrustedDeviceId` disables UDP gwId matching for it (TCP sweep +
        local_key verification still works).
  - [x] `_udpScanMatchingIps`: skips gwId filter when `!hasTrustedDeviceId`.
  - [x] `test_light.py`: no hardcoded id; CLI arg → first device with a key →
        first entry; also dropped the hardcoded fallback IP.
  - [x] `tuya_config_parser_test.dart` updated ("parsed JSON device fields
        survive the save" + `hasTrustedDeviceId` cases); `light_controller_test.dart`
        and `widget_test.dart` still reference the legacy id only as explicit
        fixtures (intentional, not defaults).

- [x] **Bug #2 — correlate responses to requests (seqno/cmd)**
  - [x] `_encodePacket` captures the assigned seqno; `_sendAndDecodeWithRetry`
        passes it to `_readResponseFrame(sentSeq, …)`.
  - [x] `_readFrame` surfaces `seqno` in `_TuyaFrame`.
  - [x] Mismatched-`seqno` frames are drained and the next frame read
        (bounded); tolerant fallback kept for devices that don't echo seqno.
  - [x] Tested via fake harness (`staleFramesBeforeResponse`) — stale frame
        injected before every response, command still succeeds, all 3 versions.

- [x] **Bug #3 — verify frame integrity**
  - [x] 55AA: CRC32 (≤3.3) / HMAC-SHA256 (3.4) verified per version; mismatch →
        `FrameIntegrityError` → drop and read next.
  - [x] Suffix bytes `00 00 AA 55` / `00 00 99 66` verified.
  - [x] GCM tag failure routed to drop-and-read-next (`FrameIntegrityError`).
  - [x] Tested via fake harness (`corruptFramesBeforeResponse`).

- [x] **Bug #4 — random GCM IVs for v3.5 messages**
  - [x] 12-byte IV via `math.Random.secure()` per message in the v3.5 branch.
  - [x] Tested: fake records inbound IVs; consecutive frames differ, all decode.

## Phase 3 — Protocol test harness (unlocks deeper protocol testing)

> **Status: DONE** — 24 harness/e2e tests + 3 statics tests added; suite 67/67.

- [x] `test/fake_tuya_device.dart`: independent in-process TCP server (ephemeral
      port) speaking 55AA (3.3 CRC32 / 3.4 ECB+HMAC) and 6699 (3.5 GCM), incl.
      v3.4/3.5 session-key negotiation, configurable local key/version, fixed
      Type-B DP map, and test hooks (stale/corrupt frame injection, IV capture).
      Deliberately independent of `LiveTuyaBulbClient`'s codec.
- [x] Golden-vector tests: `test/tuya_protocol_statics_test.dart` (CRC32
      "123456789" → 0xCBF43926, `findPattern`, HMAC-SHA256 RFC 4231 case 2) +
      wire-format sanity checks (prefix/suffix layout, cmd constants) in the
      harness suite. Frame-level encode/decode coverage comes from the e2e
      tests below rather than captured real-device hex.
- [x] End-to-end tests via `LiveTuyaBulbClient` against the fake:
      queryStatus / setPower / setWhite / setColor / connection reuse (3.3, 3.4,
      3.5), session negotiation incl. wrong-key rejection (3.5), stale-frame
      rejection (Bug #2), integrity drop (Bug #3), random IVs (Bug #4).
- [x] Unit tests for `crc32`, `findPattern`, `hmacSha256` (public statics on
      `LiveTuyaBulbClient`; golden vectors incl. CRC32 check value and RFC 4231).

## Phase 4 — UX / resilience polish

> **Status: DONE** (left-click safety deferred to owner) — 7 new tests;
> suite 74/74, `flutter analyze` clean.

- [x] **Offline auto-recovery on desktop**: `OfflineRetryBackoff` (30 s → 60 s
      → 2 min cap) gates the tray's 45 s `_backgroundSyncTimer`, now extracted
      as `handleBackgroundSyncTick()` (`@visibleForTesting`): connected → quiet
      reconcile + backoff reset; offline/disconnected → slow quiet refresh with
      LAN-discovery fallback, never more often than the backoff allows. Reset
      also fires from `_onLightStateChanged` when the link recovers. Unit +
      behavior tests in `desktop_tray_service_test.dart`.
- [ ] **Tray left-click safety**: *deferred — owner preference.* Current
      "left-click = toggle power" behavior is intentional, documented in code,
      and covered by tests; changing it (hide-window requirement or a setting)
      awaits an owner decision.
- [x] **Wrong-key vs unreachable**: new `TuyaFailureKind { unreachable,
      authFailed }` + `TuyaClientDiagnostics` interface (kept off the core
      `TuyaBulbClient` so test doubles opt in). `LiveTuyaBulbClient` classifies
      every failed exchange and clears it on success (classification refined in
      Phase 4.1 below); with a wrong key the device can't decrypt the
      negotiation request and drops or ignores us. Controller
      shows "Wrong local key for <ip> — check Setup" / "Wrong local key · Open
      Setup" instead of generic offline; tray tooltip says "Wrong local key".
- [x] **Diagnostics panel** (settings): new `lib/ui/widgets/diagnostics_panel.dart`
      collapsible card wired into `SetupScreen` (via `app.dart`) when editing a
      saved config — connection status (+ wrong-key flag), active IP, protocol
      version, bulbType, last device retcode (parsed from 55AA frames, new
      `lastRetcode`), last LAN scan result (new `LightState.lastScanResult`,
      tracked in both discovery paths), and DP role→ID map summary (new `dpMap`
      on the client). Widget tests cover collapse/expand + live wrong-key state.
- [x] `LightState.copyWith`: clear-flags for `bulbType`/`activeIp` turned out
      unnecessary (reset flow replaces state wholesale); added
      `clearLastScanResult` for the new diagnostics field, cleared on
      `applyDeviceConfig`.
- [x] `SecureConfigStore`: platform-neutral `const FlutterSecureStorage()`
      (dead `AndroidOptions()` removed).

### Phase 4.1 — real-device session stability (hotfix after first Windows build)

> **Status: DONE** — 4 new tests; suite 78/78, `flutter analyze` clean.

First real-bulb smoke test: the pill briefly said "connected" then flipped to
"Offline · Retry", yet the light stayed fully controllable in both states.
Root causes found & fixed:

- **Timeout misclassification**: tinytuya's `DecodeError` *extends*
  `TinyTuyaException`, so the Phase 4 `err is TinyTuyaException → authFailed`
  rule mislabelled every negotiation/query timeout as "wrong local key".
  Replaced with a dedicated `TuyaAuthException` (invalid key length, handshake
  peer-drop, explicit negotiation rejection only); silent timeouts stay
  `unreachable`.
- **Flapping on transient misses**: every quiet refresh path (45 s tray tick,
  app/system resume, tray `showWindow`, offline-backoff retry) demoted
  connected→offline on a single failed query. Now tolerates up to
  `_quietFailureTolerance = 3` consecutive quiet misses before demoting; any
  successful exchange or config change resets the counter. Non-quiet refreshes
  still demote immediately.
- **Drain-loop leak**: `_readResponseFrame` leaked mid-drain timeouts, so
  firmware that never echoes our seqno failed whole exchanges despite the
  "tolerant fallback". Now breaks out of the drain and returns the best frame
  seen.
- **Slow peer-close detection**: a device closing the connection mid-handshake
  took up to ~2 s of retry games. A `_peerClosed` flag (socket-scoped `onDone`)
  makes `_recvExact` fail fast with 'Connection closed by device', which
  `_isPeerRejection` reliably classifies as auth rejection.
- Regression tests: new fake-device hooks `blackholeNegotiation` (silent →
  unreachable), `closeOnNegotiation` (FIN → fast authFailed),
  `wrongSeqnoOffset` (query still succeeds); controller quiet-miss tolerance
  test. Auto-IP relocation untouched (owner confirmed it works).

## Phase 5 — Feature additions (owner sign-off required; pick subset)

- [x] **Custom scenes**: save/apply user presets (brightness+cct/rgb+mode), persisted
      via `SecureConfigStore`; shown in Home `CustomScenesBar`, `DefaultTurnOnPanel`,
      Windows tray `"My Scenes"` submenu, and synced to iOS `CustomSceneEntity`.
- [x] **Default Turn-On Mode + Raw DPS diagnostics**: `DefaultTurnOnConfig` (with
      optional night window) + Windows UDP `6666`/`6667` boot-beacon listener for
      physical wall-switch recovery; `rawDps` + extra-DP detection surfaced in
      `DiagnosticsPanel`.
- [ ] **Multi-device support**: config becomes a list; device switcher in header.
      (Largest change — touches controller, store, setup, tray.)
- [ ] **Schedules / countdown-off**: local timers in-app (Windows tray app can run
      in background; iOS needs background modes or won't fire reliably — document).
- [ ] **Power-on state DP** ("remember last state", hardware DPs if firmware exposes them).
- [x] **iOS App Intents / Shortcuts + Quick Actions**: native Swift Tuya LAN client
      (`TuyaNativeLanClient.swift`) + `LightAppIntents.swift` (`RoomLightShortcutsProvider`
      for presets, custom scenes, any white shade/Kelvin, any RGB color/hex) + Home
      Screen Quick Actions in `SceneDelegate.swift`. (Lock Screen widget deferred.)
- [ ] **Windows start-with-login** option (registry Run key via native channel).
- [ ] **CI**: add `analyze + test` job (and Windows build job) alongside
      `ios-build.yml`.
- [ ] **Stricter lints**: enable `unawaited_futures`, `always_declare_return_types`
      in `analysis_options.yaml` after fixing fallout.

---

## Suggested sequencing summary

| Phase | Risk | Value | Effort |
|---|---|---|---|
| 1 quick fixes | low | med | ~1 session |
| 2 identity + protocol hardening | med | **high** | 1–2 sessions |
| 3 fake-device harness | med | high (enables 2's tests) | 1–2 sessions |
| 4 UX polish | low | med | 1 session |
| 5 features | high | high | per-feature |

Phase 3 technically unlocks better tests for Phase 2 (#2/#3). Acceptable
alternative order: Phase 1 → Phase 3 → Phase 2 → 4 → 5.