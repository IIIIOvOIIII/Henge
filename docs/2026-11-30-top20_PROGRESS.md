# Henge top 20 repair and installable build

## 2026-11-30 Singapore time

- Current work: Repair the 20 ranked upstream items in IIIIOvOIIII/Henge, starting at 7738aec. Integrate small upstream fixes with attribution, resolve overlapping implementations, then build IPA/TIPA through GitHub Actions.
- Expected result: Tested source fixes and downloadable install artifacts, with device-only acceptance explicitly pending.
- Result: Partial. Integrated #232, #121, #207, correctness portion of #188, #183, #187 and #173. Existing fork already addresses #168. Parallel work covers low memory/startup/performance, file import/external storage/TSS, and input/WebDAV correctness.
- Next step: Run native regression tests, review worker changes, compile the combined iOS application in GitHub Actions and verify artifact packaging.

The ranking follows the analysis in this chat. Item 14 (#118 color corruption), item 13 (#120 performance regression), and network/physical-device reports require original-device confirmation. Source or build success alone does not establish those reports are resolved.

Execution bounds: up to five recovery attempts for each distinct failure class, native checks per changed subsystem and one full Actions build per integrated revision. Stop and report the specific blocker if recovery requires unavailable credentials or original hardware.
