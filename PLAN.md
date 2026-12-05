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

- [ ] **Bug #1 — author's device defaults leak into new-user setups**
  `lib/models/light_device_config.dart`:
  - [ ] Change `defaultDeviceId` / `defaultIp` to `''` (or remove defaults from
        `fromJson`/`parseImportInput` fallbacks; surface a validation error in
        SetupScreen when id/key missing instead).
  - [ ] Raw-local-key paste path: require the user to also provide a device ID
        (or generate a placeholder id and disable UDP discovery matching for it —
        TCP sweep + local_key verification still works).
  - [ ] `_udpScanMatchingIps`: skip gwId filter (or accept any Tuya device and let
        `_verifyCandidateIp` be the authority) when `config.deviceId` is empty or
        suspiciously the legacy default.
  - [ ] `test_light.py`: remove hardcoded `d7c4b8ba96d5622f0d1t1x`; take id from
        CLI arg / first device.
  - [ ] Update `light_controller_test.dart` / `tuya_config_parser_test.dart`
        expectations that assume the default id survives parsing.

- [ ] **Bug #2 — correlate responses to requests (seqno/cmd)**
  `lib/services/tuya_protocol_client.dart`:
  - [ ] `_encodePacket`: return/expose the seqno it assigned (currently
        `_seqno++` inline).
  - [ ] `_readFrame`: surface `seqno` in `_TuyaFrame`.
  - [ ] `_sendAndDecodeWithRetry`: after receiving a frame, if `seqno` doesn't
        match the request (55AA: offset 4; 6699: offset 6) or cmd is unexpected,
        drain and read the next frame (bounded loop, e.g. 3 frames) instead of
        decoding the stale one. Keep tolerant fallback for devices that don't echo
        seqno (log/ignore mismatch after N frames).
  - Test with a fake frame stream (needs Phase 3 harness — coordinate order).

- [ ] **Bug #3 — verify frame integrity**
  - [ ] 55AA: verify CRC32 (`_crc32` already exists) or HMAC per version
        (matches Python `unpack_message` `crc_good` behavior); on mismatch, drop
        frame and read next.
  - [ ] 55AA/6699: verify suffix bytes `00 00 AA 55` / `00 00 99 66`.
  - [ ] GCM tag failure already throws — route it to "drop + next frame" rather
        than erroring the whole command where safe.

- [ ] **Bug #4 — random GCM IVs for v3.5 messages**
  `_encodePacket` v3.5 branch: generate 12-byte IV via `math.Random.secure()`,
  pass `iv:` to `AESCipher.encrypt` (tinytuya prepends nonce to output, so the
  wire format is unchanged; receivers read IV from the frame).
  Test: two consecutive encodes produce different IV bytes; decode round-trips.

## Phase 3 — Protocol test harness (unlocks deeper protocol testing)

- [ ] Build `test/fake_tuya_device.dart`: in-process TCP server on an ephemeral
      port speaking 55AA (3.1/3.3 CRC) and 6699 (3.5 GCM), with a fixed DP map and
      a configurable local key. Reuse `LiveTuyaBulbClient` codec pieces or a
      minimal independent implementation (independent is better for testing).
- [ ] Golden-vector tests: capture real frame hex from Python tinytuya against a
      device (or hand-construct per spec) and assert `_encodePacket` output bytes
      + `_decodePayload` results.
- [ ] End-to-end tests via `LiveTuyaBulbClient` against the fake:
      queryStatus / setPower / setWhite / setColor / session negotiation (3.5) /
      stale-frame rejection (Phase 2 #2) / integrity drop (Phase 2 #3).
- [ ] Unit tests for `_crc32`, `_findPattern`, `_hmacSha256` (pure statics).

## Phase 4 — UX / resilience polish

- [ ] **Offline auto-recovery on desktop**: tray `_backgroundSyncTimer` currently
      only syncs when `connected`. Add slow offline retry w/ backoff (e.g. 30 s →
      2 min cap) reusing the existing 5 s spam-cooldown pattern.
- [ ] **Tray left-click safety**: consider requiring the window to be hidden, or
      add a setting "left-click = toggle / show window" (owner preference).
- [ ] **Wrong-key vs unreachable**: differentiate in `_parseSnapshot`/error path —
      if a device answers on the IP but auth fails, show "Wrong local key" instead
      of generic offline.
- [ ] **Diagnostics panel** (settings): bulbType, active IP, version, last retcode,
      last scan result, DP map summary. Data is already parsed; just surface it.
- [ ] `LightState.copyWith`: add clear-flags for `bulbType`/`activeIp` if needed
      by diagnostics/reset flows.
- [ ] `SecureConfigStore`: replace unused `AndroidOptions()` with platform-neutral
      `const FlutterSecureStorage()`.

## Phase 5 — Feature additions (owner sign-off required; pick subset)

- [ ] **Custom scenes**: save/apply user presets (brightness+cct/rgb+mode), persisted
      via `SecureConfigStore`; show in Whites/Colors panels + tray "More Scenes".
- [ ] **Multi-device support**: config becomes a list; device switcher in header.
      (Largest change — touches controller, store, setup, tray.)
- [ ] **Schedules / countdown-off**: local timers in-app (Windows tray app can run
      in background; iOS needs background modes or won't fire reliably — document).
- [ ] **Power-on state DP** ("remember last state", DPs 14/15 where present).
- [ ] **iOS App Intents / Shortcuts** + optionally Lock Screen widget.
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