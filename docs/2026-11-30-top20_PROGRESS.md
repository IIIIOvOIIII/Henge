# Henge top 20 repair and installable build

## 2026-11-30 Singapore time

- Current work: Repair the 20 ranked upstream items in IIIIOvOIIII/Henge, starting at 7738aec. Integrate small upstream fixes with attribution, resolve overlapping implementations, then build IPA/TIPA through GitHub Actions.
- Expected result: Tested source fixes and downloadable install artifacts, with device-only acceptance explicitly pending.
- Result: Partial. Integrated #232, #121, #207, correctness portion of #188, #183, #187 and #173. Existing fork already addresses #168. Parallel work covers low memory/startup/performance, file import/external storage/TSS, and input/WebDAV correctness.
- Next step: Run native regression tests, review worker changes, compile the combined iOS application in GitHub Actions and verify artifact packaging.

The ranking follows the analysis in this chat. Item 14 (#118 color corruption), item 13 (#120 performance regression), and network/physical-device reports require original-device confirmation. Source or build success alone does not establish those reports are resolved.

Execution bounds: up to five recovery attempts for each distinct failure class, native checks per changed subsystem and one full Actions build per integrated revision. Stop and report the specific blocker if recovery requires unavailable credentials or original hardware.

## Repair ledger

| Rank | Upstream item | Integration / acceptance |
| --- | --- | --- |
| 1 | #232 | Integrated; native and ASan device-tree tests pass |
| 2 | #121, #169, #211 / #221 | #121 selected; address-space regression passes |
| 3 | #207 | Integrated with GPU drain and DMA invalidation |
| 4 | #168 | Existing fork build fixes retained |
| 5 | #13 | Device memory policy in progress; original 6 GB hardware pending |
| 6 | #188 / #102 | Task deletion and pipeline validation integrated |
| 7 | #183 | Integrated; install-to-boot lifecycle regression passes |
| 8 | #187 | Guest-backed multi-plane views integrated with #207 page table walk |
| 9 | #173 | Pointer storage synchronization integrated |
| 10 | #160 / #192 | Startup recovery and diagnostics in progress |
| 11 | #113 | TSS request failure handling in progress; original network pending |
| 12 | #214 | Memory pressure and background state in progress |
| 13 | #120 | Performance investigation in progress; original M4 paired comparison pending |
| 14 | #118 | No confirmed isolated cause yet; original Ventura/Electron colors pending |
| 15 | #76 | WebDAV write exclusion in progress |
| 16 | #98 / #38 | Scroll scaling in progress |
| 17 | #209 / #62 | Relative pointer reports in progress |
| 18 | #216 / #10 | Display-mode coordinate conversion in progress |
| 19 | #159 / #58 / #178 | Picker and local IPSW import in progress |
| 20 | #97 / #115 / #184 | External VM location and bookmark lifetime in progress |

Additional focused correction #137 fixes texture last-row bounds, including missing small icons.

## Native verification milestone

- Current work: Validate the combined stability changes on the local Apple M4 Mac.
- Expected result: Full native regression suite, VM install/stop/restart checks, real Metal teardown and device-tree ASan checks pass.
- Result: Achieved. `make -j6 test`, `make test-vm-lifecycle`, `build/test_pvg_lifecycle`, `build/test_dt_fixup`, `build/test_devices`, `python3 tests/test_jit_high_room.py`, and the ASan-instrumented device-tree binary passed. Full Xcode is absent locally, so iOS compilation runs on Actions.
- Next step: Integrate remaining repair commits and run the final branch through Actions, including native checks before packaging.
