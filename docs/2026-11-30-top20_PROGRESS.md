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
| 5 | #13 | 2 GB restore cap on 4 GB hosts, 3 GB on 6/8 GB hosts; original hardware pending |
| 6 | #188 / #102 | Task deletion and pipeline validation integrated |
| 7 | #183 | Integrated; install-to-boot lifecycle regression passes |
| 8 | #187 | Guest-backed multi-plane views integrated with #207 page table walk |
| 9 | #173 | Pointer storage synchronization integrated |
| 10 | #160 / #192 | LiveContainer delayed-attach recovery, one bounded retry and helper diagnostics integrated; device pending |
| 11 | #113 | HTTPS, 3 attempts, 20/90 s deadlines and timeout classification integrated; delayed local response test passes; original network pending |
| 12 | #214 | Balloon pressure relief bounded to half the running guest RAM; background audio opt-in, default off; device pending |
| 13 | #120 | Restarted-VM statistics fixed; native grouped-access harness fixed. Original M4 0.2/0.3 performance regression remains open pending paired hardware evidence |
| 14 | #118 | Unaligned single-plane texture fallback replaced with initialized IOSurface and GPU copyback. Actual Metal pixel roundtrip passes; original Ventura/Electron colors pending |
| 15 | #76 | Integrated and checked with concurrent Unix-socket LOCK/PUT/UNLOCK requests |
| 16 | #98 / #38 | Shared sensitivity and fractional accumulation integrated; Swift helper checks pass; device pending |
| 17 | #209 / #62 | Explicit zero X/Y and ordered wheel reports integrated; native regression passes; device pending |
| 18 | #216 / #10 | Integrated, retaining pointer lifecycle locks; native compilation passes; scaled screen device check pending |
| 19 | #159 / #58 / #178 | UIKit picker, direct IPSW selection and BuildManifest identification integrated; native manifest checks pass; Files UI pending |
| 20 | #97 / #115 / #184 | External VM install/run paths, bookmarks, unplugged-drive feedback and completed-install recovery integrated; USB device acceptance pending |

Additional focused correction #137 fixes texture last-row bounds, including missing small icons.

## Native verification milestone

- Current work: Validate the combined stability changes on the local Apple M4 Mac.
- Expected result: Full native regression suite, VM install/stop/restart checks, real Metal teardown and device-tree ASan checks pass.
- Result: Achieved. `make -j6 test`, `make test-vm-lifecycle`, `build/test_pvg_lifecycle`, `build/test_dt_fixup`, `build/test_devices`, `python3 tests/test_jit_high_room.py`, and the ASan-instrumented device-tree binary passed. Full Xcode is absent locally, so iOS compilation runs on Actions.
- Next step: Integrate remaining repair commits and run the final branch through Actions, using the existing packaging workflow.

## Integrated source milestone

- Current work: Build the full repair candidate 0.3.0 (1130.1) on GitHub Actions.
- Expected result: Native regression and iOS compilation succeed and IPA/TIPA artifacts are uploaded.
- Result: Partial. Core build 46377704466 succeeded. Runs 46379614732 and 46380246515 repeated that same core SHA a2423c6 because subsequent pushes were rejected for lack of workflow scope. Their results do not validate the integrated source. Final candidate adds UIKit file-picker routing, completed external-install recovery and the tested unaligned surface fix.
- Next step: Follow the final Actions run through artifact upload, inspect the packaged app identity and provide the exact download links.

## Device test order for build 1130.1

1. Install a supported macOS from the Install screen. A newly completed install should start in the same app launch. On a 6/8 GB device, the temporary restore Mac should request at most 3 GB.
2. Open and quit Terminal, Safari and Finder repeatedly. On a macOS 27 guest, confirm Safari paints pages. On Ventura, compare the previously purple Electron window and an image in Preview.
3. Scroll slowly and quickly with touchscreen and Magic Keyboard, change Scroll speed, then change macOS Displays resolution and click near all four corners.
4. Select a local IPSW from Files. Renaming the file should not change the detected build. Select a folder on a USB SSD for a new Mac, install there, relaunch and reconnect the drive. An unplugged Mac stays listed and reports the disconnected drive on start.
5. Leave and return to the app under normal use. Keep Henge awake is opt-in. Compare 0.2 and 1130.1 on the same device/guest/settings before treating #120 performance acceptance as complete.

Hardware-dependent results remain pending. In particular, the performance report #120 has no confirmed speed fix, and the new color-path regression proves a specific renderer correction without reproducing the original #118 Electron report.

## Workflow authorization correction

- Current work: Publish the integrated source using the existing manual Actions workflow.
- Expected result: The remote branch and dispatched run point at the actual integrated source.
- Result: Achieved for source publication. GitHub rejected added workflow checks because the OAuth credential lacks workflow scope. Removed only those two unpublished workflow-change commits and retained all source changes. Push succeeded at 3c9e61c. No scope escalation was needed. Native tests run locally, while the existing Actions workflow compiles and packages the full iOS app.
- Next step: Dispatch and follow the run for the updated branch, verifying its head SHA before accepting its artifacts.

## Final build and artifact verification

- Current work: Deliver the installable 0.3.0 (1130.1) candidate.
- Expected result: GitHub Actions succeeds for the exact source commit and the downloaded IPA/TIPA are structurally valid.
- Result: Achieved. Run https://github.com/IIIIOvOIIII/Henge/actions/runs/46381508629 completed successfully for d0e8c72b187c89fb6d08ab26a9ebed9a05c60914. Both app and embedded JIT helper report build 1130.1. ZIP integrity, required executable/helper/framework/script members, and local `codesign --verify --deep --strict` passed for both packages.
- Next step: Original-device acceptance following the five test groups above. #120 remains open for a measured performance correction; #118 original Electron scene remains pending confirmation.

Artifacts downloaded under `build/distribution/1130.1/` (ignored by git).

- IPA artifact https://github.com/IIIIOvOIIII/Henge/actions/runs/46381508629/artifacts/15358134986
- TIPA artifact https://github.com/IIIIOvOIIII/Henge/actions/runs/46381508629/artifacts/15359595539
- IPA SHA256 `e6c2ea951e60fc47c04a3f1b24f7e032618ef515d9d6800ae1284721267b6f65`
- TIPA SHA256 `896073a86903e59845e3b75a7ed16aec2f8d87cb8d884509a825fa2673b28ee4`

The final Actions workflow is the repository's existing build workflow. Native regression checks were run locally because the available OAuth authorization could not add workflow steps. Earlier runs against a2423c6 are superseded by the exact-source final run linked here.

## iPhone Bluetooth mouse development, build 1130.2

- Current work: Integrate PR #191 at 09b7aef5 for iPhone Bluetooth input on the existing repair branch. Test device nominated by the user is Logitech MX Anywhere 3S.
- Expected result: Preserve earlier renderer/memory/input fixes, add vendor HID++ and USB mouse routing, verify native regression and build IPA through the existing Actions workflow.
- Result: Partial. Upstream commits integrated with attribution and conflicts resolved. USB mouse, Bluetooth permissions, audio recovery and input diagnostics are included. Further fixes unify HID++ movement/scroll with USB routing, expose mouse settings on iPhone, retain existing scroll accumulation, cancel pending HID++ configuration on release and require acknowledged raw-motion setup before suppressing system input.
- Next step: Complete targeted USB/HID++ regression checks, run the Actions build for an exact commit, verify downloaded IPA identity and signature.

Execution bounds remain five recovery attempts per failure class. Compile/tests are local where supported; iOS compilation uses GitHub Actions because this host has Command Line Tools without Xcode. Physical MX Anywhere 3S input, AssistiveTouch cursor hiding and firmware-specific HID++ behavior await user device testing.

## iPhone mouse targeted verification

- Current work: Verify PR191 plus the MX Anywhere 3S capability and lifecycle changes for build 1130.2.
- Expected result: USB report routing and actual Swift HID++ state-machine regressions pass before delivery.
- Result: Achieved locally. `make test`, `make test-vm-lifecycle`, real Metal teardown, and `make test-xhci-mouse` passed. The USB test covers report order, signed deltas, wheel bounds and readiness including endpoint stop. `python3 tests/test_hidpp_mouse.py` compiles the actual HIDPPMouse class with radio mocks and passes D7 raw-motion discovery without C3, signed movement/wheel events, side buttons, missing-motion fallback, short packet handling and restore acknowledgement/cancellation.
- Next step: Complete GitHub Actions for the integrated source and inspect the downloaded IPA/TIPA. The first Actions build found missing Device identity helpers during the Hardware.swift merge; those helpers were restored before the subsequent build. Physical MX Anywhere 3S radio delivery and pointer hiding still require the nominated iPhone.

Bluetooth teardown now keeps retiring drivers reachable until outstanding writes are acknowledged or a one-second bound expires, then disconnects. Late discovery cannot create a new driver after stop. Failed connections have bounded retries. USB endpoint readiness is published atomically and USB/virtio handover shares the host pointer queue.

## 2026-11-30 — build 1130.2 delivery

- Current work: Deliver the PR191-based iPhone Bluetooth mouse candidate for Logitech MX Anywhere 3S testing.
- Expected result: Exact-source Actions succeeds and downloaded artifacts pass identity, content and signature verification.
- Result: Achieved. Run https://github.com/IIIIOvOIIII/Henge/actions/runs/46400525884 succeeded for b8fb00399ee97ace9e042bd787d34d8976aa99a1. Both app and helper report 0.3.0 build 1130.2. Bluetooth usage permission, required bundle components, ZIP integrity and `codesign --verify --deep --strict` passed for IPA and TIPA. Later commits add regression tests and delivery records only.
- Next step: Pair the MX Anywhere 3S to the iPhone, start a Mac and allow Bluetooth access. Test initially with AssistiveTouch off, then repeat with AssistiveTouch on if vendor setup is unavailable. Check movement, primary/secondary/middle clicks, side buttons, drag, wheel sensitivity, reconnect, foreground return and handing the mouse back to iOS. Share Henge logs if any stage fails.

- IPA https://github.com/IIIIOvOIIII/Henge/actions/runs/46400525884/artifacts/15369544139
- TIPA https://github.com/IIIIOvOIIII/Henge/actions/runs/46400525884/artifacts/15369693935
- Local files `build/distribution/1130.2/Henge.ipa` and `build/distribution/1130.2/Henge.tipa`.
- IPA SHA256 `c2b14497db2d41d9461b724d8e6eeeda42667afed309c3b67082238dd4e3a88f`
- TIPA SHA256 `f66af076b0ff94d889e8ff03e9ce5c3d83d21129bf6a26655977e14a143c602a`

At delivery, physical MX Anywhere 3S compatibility and AssistiveTouch pointer hiding awaited device confirmation. The Swift mock compiles the actual driver and validates its state machine and event decoding; it does not emulate radio delivery or firmware behavior. A logical HID fixture containing report-ID bytes was not treated as evidence to change the CoreBluetooth GATT frame layout.


## 2026-11-30 19:50 SGT — iPhone mouse acceptance

- Current work: Record the user's physical-device acceptance of the delivered iPhone mouse build.
- Expected result: Logitech MX Anywhere 3S operates normally on the user's iPhone with Henge 0.3.0 (1130.2).
- Result: Achieved by user confirmation. Following delivery of build 1130.2, the user reported “已确认鼠标操作完全正常” (mouse operation is completely normal). The accepted artifact was built from b8fb00399ee97ace9e042bd787d34d8976aa99a1 in Actions run 46400525884. This records the user's overall mouse-operation result. Individual test cases, iPhone model, iOS version and AssistiveTouch state were not separately reported.
- Next step: Use build 1130.2 as the user-accepted iPhone mouse baseline for subsequent project work.
