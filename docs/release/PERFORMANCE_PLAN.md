# Profiling plan for old iPhones (build 61)

Group M, architect §A6.3. Build 61 is the final IPA and adds the heaviest work the app has done: stems separation, plug-in instruments inside the audio callback, a time-stretched studio for practice, a room of four devices and the mastering stage. We have no iPhones here, so this is the procedure the testers run on the installed candidate, with the budgets that decide pass or fail and the fallbacks that already exist when a budget is missed. Results go to `docs/evidence/61-perf-<device>-<scenario>/` and the verdicts to the build-61 table of [DEVICE_ACCEPTANCE.md](DEVICE_ACCEPTANCE.md).

## Devices

- **A13, the floor:** iPhone 11 (4 GB) or iPhone SE (2nd generation, 3 GB). Every budget below is for this class.
- **A15 or newer** (iPhone 13 or later): the same scenarios, recorded for comparison; a regression against the A13 numbers is a bug even if it passes.
- Charged above 50 %, Low Power Mode off, at room temperature, no other app running, Wi-Fi on (the room needs it), Bluetooth off unless the scenario says otherwise. Record the iOS version, the free storage and the thermal state before each run (`ProcessInfo.thermalState`, shown in the diagnostics).

## Tools

| Tool | What it gives | How |
| --- | --- | --- |
| `os_signpost` intervals | Time of each named step, on the trace's timeline | Subsystem `com.alexgazin.LaGrilla`, category `perf` (`AudioRuntime/PerfSignposts.swift`): "Song open", "Bank decode", "Stems segment", "Hosted render", "Room apply", "Export block", "Master measure", "Master plan". The screen signposts of 49 stay (`com.lagrilla.studio`, "Screens") |
| Instruments templates | CPU by thread and function, allocations, resident and dirty memory, energy | `xctrace` with Time Profiler, Allocations, VM Tracker and Energy Log, scripted in [`scripts/device/profile.sh`](../../scripts/device/profile.sh) |
| The kernel's own counters | Audio overloads, block time against the buffer, stream health | `lg_render_load` (blocks, over budget, near misses above 80 %, worst and mean ratio), `lg_overflows`, `lg_output_timing_read`, `lg_stream_stats`; the low-latency mode already reads `lg_render_load` and falls back to the normal buffer when blocks run over budget. To put them on the trace, the integrator emits them once a second as a `perf` signpost event "Render load" from the audio controller's poll (see the last section) |
| Memory footprint | What iOS counts against the app (the jetsam limit) | `phys_footprint` from `task_vm_info`: the VM Tracker template's "Physical footprint", and Xcode's memory gauge while the app runs from Xcode |
| XCTest metrics | Hitches while scrolling, signpost durations in CI | `XCTOSSignpostMetric`, `XCTHitchMetric` on the Grid scroll and zoom, run on the device from Xcode |

## Scenarios and budgets (A13)

| # | Scenario | How to drive it | Budget |
| --- | --- | --- | --- |
| 1 | Dense song playing for 10 minutes: 8 tracks, full packs, studio mix, mastering 2.0 | Open the 61 dense fixture song (the build-59 streaming fixture with the studio mix and Mastering applied), loop it, lock nothing | 0 overloads at a 256-frame buffer; render callback p99 ≤ 60 % of the buffer; footprint ≤ 600 MB; mastering adds ≤ 3 % of one core |
| 2 | Stems separation of a 3-minute song | "Any song" › a 3-minute file › 4 stems, screen on | ≤ 6 minutes; peak footprint ≤ 350 MB; thermal state never `.critical`; "Stems segment" intervals even (no growth over the song) |
| 3 | 2 plug-in tracks + 6 built-in tracks | Two Apple AUSampler (or the testers' own AUv3) instruments on tracks, the song looping | 0 overloads; "Hosted render" p99 < 0.5 ms per call; plug-in delay compensation D shown on the plug-in screen |
| 4 | Practice at 0.5× with 4 stems | A separated song in Practice, speed 50 %, A/B loop over 8 bars | 0 overloads; the stretcher ≤ 15 % of a core (Time Profiler, the render thread's Signalsmith frames) |
| 5 | Room of 4 devices for 30 minutes | One host and three guests on the same Wi-Fi, two of them editing, the song playing | Drift between devices ≤ 5 ms (clicks recorded by one microphone); "Room apply" ≤ 5 ms per batch; 0 lost edits (the room's own count) |
| 6 | Grid on a 128-bar song: scroll and zoom | The build-60 whole-song fixture, Grid, fling through all bars, pinch in and out | Hitch ratio ≤ 5 ms/s |
| 7 | Export of a 4-minute WAV and its stems | Export › WAV, then Aligned stems | ≤ 40 s together; "Export block" intervals even |
| 8 | Mastering: measure the whole song and switch targets | Mastering › Measure the whole song on scenario 1's song, then each target | "Master measure" ≤ 20 s for 4 minutes (two offline renders); each "Master plan" ≤ 3 s; A/B switches without a dropout |

Mastering on Linux (this machine, `Tests/master2_test.cpp`, thread CPU time): the stage alone 100–160 ns per stereo frame, the kernel +90–140 ns per frame with it engaged (+0.4–0.7 % of real time at 48 kHz, including the classic master kept running beside it for the A/B). An A13 is expected at two to three times that, well inside scenario 1's 3 %.

## Procedure

1. Install the signed candidate; open it once and close What's New.
2. Connect the iPhone to a Mac with Xcode 26; note its UDID (`xcrun devicectl list devices`).
3. For each scenario, start the recording, then drive the scenario by hand on the iPhone:

   ```
   scripts/device/profile.sh --device <UDID> --scenario dense --seconds 600
   scripts/device/profile.sh --device <UDID> --scenario stems --seconds 420 --template allocations
   scripts/device/profile.sh --device <UDID> --scenario mastering --seconds 120
   scripts/device/profile.sh --list            # scenarios, templates and their defaults
   scripts/device/profile.sh --dry-run --device <UDID> --scenario room   # print the commands only
   ```

   The script launches La Grilla with `devicectl` (fresh process, the scenario's launch arguments), attaches `xctrace` with the scenario's template for the given time, and exports the trace's table of contents and the `perf` signpost intervals next to the `.trace` file in `docs/evidence/61-perf-<device>-<scenario>/`.
4. After each scenario write `counters.txt` in the same folder: overloads and the worst block ratio (the "Render load" events once they are on the trace; until then run the scenario from Xcode and read the CPU and memory gauges, and note any "The iPhone couldn't keep up…" toast of the low-latency mode), the peak footprint (VM Tracker) and the thermal state at the end.
5. Fill in the verdict per budget (pass, fail with the number) in DEVICE_ACCEPTANCE.md.

## What happens when a budget is missed on A13 (already in the app)

- **Plug-ins:** at most 4 plug-in tracks, 2 recommended on A13; if a plug-in's render fails the check, fallback F1 (an engine-level mix with gain and pan only).
- **Practice:** the cheaper Signalsmith preset on A13.
- **Stems:** 2 threads and the measured speed shown before starting; separation pauses on thermal pressure and resumes from the last finished segment.
- **Instruments:** the 160 MB instrument budget of 59 on 3–4 GB devices; full packs stream from disk.
- **Low-latency mode:** falls back to the normal buffer when blocks run over budget (build 60).
- **Mastering:** none needed by the numbers above; if scenario 1 fails only with mastering on, record the "Master measure" and render-thread profile so the glue's per-band curve (evaluated every 4 frames) can be thinned further.

## Still to place (integrator)

The mastering intervals are in place. The others belong to code other groups own; each is one `PerfSignposts.begin`/`end` pair (or `interval`) on the main or a worker thread, never the audio thread:
- "Song open": `Session.open` from the call to the first `sync()` that reaches the kernel;
- "Bank decode": the instrument resolver's bank load per instrument;
- "Stems segment": one per segment in the stems runner (group T);
- "Hosted render": the plug-in host's per-call time is measured inside the kernel (`LGHostedStats.worstMicroseconds`); emit it once a second as an event rather than an interval;
- "Room apply": the room client's batch apply (group J);
- "Export block": each 4096-frame block of `OfflineRenderer.render` (group U owns the file);
- "Render load": a once-a-second event from `AudioController`'s poll with `lg_render_load` (reset 1), `lg_overflows` and `phys_footprint`.

## Reporting a failure

Attach the `.trace`, the exported signpost table, `counters.txt`, the device and iOS, and the song or fixture used. Name the scenario number and the budget that failed in the issue title, e.g. "61-perf #3: Hosted render p99 0.8 ms on iPhone 11".
