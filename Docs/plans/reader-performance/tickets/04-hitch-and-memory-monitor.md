# 04 — Hitch and memory monitor

- **Status:** todo
- **Blocked by:** 01, 03
- **Change type:** logic
- **Model:** sonnet  <!-- display-link timing and Mach memory calls -->

## Goal
With logging on, while the reader is open the session logs:
- each frame that took more than twice its expected time, with what was going on
- once a second while the strip is scrolling, the hitch time in ms per second
- memory use and the memory still available every 5 s
- each memory warning

## Files
- create: `Ahoge/Services/HitchMeter.swift`
- create: `Ahoge/Features/Reader/ReaderPerfMonitor.swift`
- create: `Tests/AhogeTests/HitchMeterTests.swift`
- modify: `Ahoge/Features/Reader/ReaderView.swift`

## Interfaces
```swift
// Ahoge/Services/HitchMeter.swift
import QuartzCore

/// Turns display-link callbacks into hitch figures. Pure, so it is tested without a screen.
struct HitchMeter {
    struct LongFrame: Equatable {
        let at: CFTimeInterval        // timestamp of the late frame
        let duration: CFTimeInterval  // time since the previous frame
        let expected: CFTimeInterval  // targetTimestamp − timestamp of this callback (the current frame interval)
    }
    struct Second: Equatable {
        let at: CFTimeInterval            // end of the window
        let hitchMilliseconds: Double     // late time in the window, per second of window
        let frames: Int
    }

    init()

    /// One display-link callback. The first call (or the first after reset) only records its
    /// timestamp as the previous frame and the window start, counts no frame and returns (nil, nil).
    /// Every later call: duration = timestamp − previous timestamp; expected = targetTimestamp − timestamp.
    /// The frame is added to the current window (frames += 1). It is late when duration ≥ 1.5 × expected,
    /// and its late time, duration − expected, is added to the window. `long` is set when
    /// duration > 2 × expected. Then, if timestamp − window start ≥ 1 s, `second` is returned with
    /// at = timestamp, hitchMilliseconds = late seconds × 1000 / (timestamp − window start) and the
    /// window's frame count, and a new empty window starts at this timestamp.
    mutating func frame(timestamp: CFTimeInterval, targetTimestamp: CFTimeInterval) -> (long: LongFrame?, second: Second?)

    /// Forgets the previous frame and the window (after a pause).
    mutating func reset()
}

// Ahoge/Features/Reader/ReaderPerfMonitor.swift
import UIKit
import Darwin
import os

/// While the reader is open and logging is on: long frames, hitch ms/s while scrolling, memory
/// every 5 s and on memory warnings, all to PerfLog.
@MainActor
final class ReaderPerfMonitor {
    /// `context` describes what the reader is doing, e.g. "decodes 2 items 412 chapters 3".
    init(log: PerfLog = .shared, context: @escaping @MainActor () -> String)
    /// Does nothing when `log.isEnabled` is false or already started. Can start again after stop().
    func start()
    /// Does nothing when not started.
    func stop()
    /// The strip moved: the window now in progress will log its per-second figure when it closes.
    func noteScroll()
    /// The app's physical footprint in bytes (`task_info` TASK_VM_INFO `phys_footprint`), nil on failure.
    nonisolated static func memoryFootprint() -> UInt64?
}

// Ticket 01 / 03 interfaces this depends on:
// PerfLog instance methods: log(_ category: String, _ message: @autoclosure () -> String), isEnabled
// static PerfLog.ms(_ duration: Duration) -> String — takes a Duration; convert seconds with
//   PerfLog.ms(.seconds(x)) (Duration.seconds(_:) accepts a Double)
// ImageLoader.decodes.count  (DecodeCounter, ticket 03)
```

## Steps
1. Write the failing tests in `Tests/AhogeTests/HitchMeterTests.swift`. Feed frames at 120 Hz (`let f = 1.0 / 120`): call `frame(timestamp: t, targetTimestamp: t + f)` with `t` going up by `f`, except where a gap is stated. Compare doubles with `accuracy: 0.5` for ms.
   - `testFirstFrameOnlyStarts`: the first call returns `(nil, nil)`.
   - `testSteadyFramesHaveNoHitch`: 145 steady frames (just over 1.2 s). No `long` at all; exactly 1 `second`, with `hitchMilliseconds` 0 and `frames` 120 ± 1.
   - `testLongFrameIsReported`: steady frames, one gap of 0.050 s, then steady frames until 1 `second` is returned. Exactly 1 `long`, with `duration` 0.050 (accuracy 0.0001) and `expected` `f`. The `second`'s `hitchMilliseconds` is (0.050 − f) × 1000 divided by the window's length in seconds (its `at` minus the first frame's timestamp).
   - `testMissedFrameUnderTwiceIsLateButNotLong`: steady frames, one gap of 0.015 s (1.8 × f), then steady frames until 1 `second` is returned. No `long`; the `second`'s `hitchMilliseconds` is (0.015 − f) × 1000 divided by the window's length in seconds.
   - `testResetForgetsPreviousFrame`: after `reset()`, the next call returns `(nil, nil)`, even after a 5 s gap.
2. Implement `HitchMeter` as in Interfaces. It stores the previous timestamp, the window start, the window's late seconds and its frame count.
3. Implement `ReaderPerfMonitor`:
   - All entries go through the injected instance: `log.log(category, message)`. Below, `ms(x)` means `PerfLog.ms(.seconds(x))`.
   - A display link through a proxy, so the link doesn't keep the monitor alive:
     ```swift
     private final class DisplayLinkProxy: NSObject {
         weak var monitor: ReaderPerfMonitor?
         @objc func tick(_ link: CADisplayLink) {
             // The link runs on the main run loop, so the callback is on the main thread.
             MainActor.assumeIsolated {
                 guard let monitor else { return link.invalidate() }
                 monitor.frame(link)
             }
         }
     }
     ```
     The link is made with `CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))` and added to `.main` in `.common` mode. A private `func frame(_ link: CADisplayLink)` on the monitor feeds `meter.frame(timestamp: link.timestamp, targetTimestamp: link.targetTimestamp)`. If the monitor is freed without `stop()`, the proxy invalidates the link on its next tick.
   - A `long` logs `log.log("hitch", "frame \(ms(duration)) ms expected \(ms(expected)) ms \(context())")`.
   - A `second` logs `log.log("hitch", "second \(String(format: "%.1f", hitchMilliseconds)) ms/s frames \(frames) \(context())")`, but only when the `scrolled` flag is set. `noteScroll()` sets `scrolled = true`. Whenever the meter returns a `second` (logged or not), `scrolled` goes back to false.
   - A 5 s repeating `Timer` (closure form, capturing `[weak self]`, added to `.main` in `.common` mode) logs `log.log("memory", "footprint \(MB) MB available \(MB) MB \(context())")`. Footprint comes from `memoryFootprint()` (shown as `?` when nil), available from `os_proc_available_memory()`, and MB is the bytes divided by 1,048,576, rounded. It also logs one memory line straight away at `start()`. The timer's closure is called on the main thread; use `MainActor.assumeIsolated` inside it to reach the monitor.
   - An observer of `UIApplication.didReceiveMemoryWarningNotification` with `queue: .main`, its token stored, logs `log.log("memory", "warning footprint … MB available … MB \(context())")`, again through `MainActor.assumeIsolated` and `[weak self]`.
   - `start()`: returns if `!log.isEnabled` or already started. Otherwise it sets `started = true`, creates the link, timer and observer, logs `log.log("reader", "open")` and the first memory line.
   - `stop()`: returns if not started. Otherwise it invalidates the link and timer, calls `NotificationCenter.default.removeObserver(token)`, resets the meter, clears `scrolled`, sets `started = false` and logs `log.log("reader", "close")`. A later `start()` begins again from scratch.
   - Imports: `UIKit`, `Darwin` (`task_info`, `mach_task_self_`, `TASK_VM_INFO`) and `os` (`os_proc_available_memory`, iOS 13+). The target builds in Swift 5 language mode, so reading `mach_task_self_` from a `nonisolated static func` compiles.
   - `memoryFootprint()`: `task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), …)` into a `task_vm_info_data_t`, with `count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)`. Return `info.phys_footprint` on `KERN_SUCCESS`.
4. `ReaderView`:
   - Add `@State private var perfMonitor: ReaderPerfMonitor?`.
   - In `.onAppear`, create it with `context: { [model] in "decodes \(ImageLoader.decodes.count) items \(model.items.count) chapters \(model.sections.count)" }`, call `start()` and store it.
   - In `.onDisappear`, call `perfMonitor?.stop()`.
   - In the `scenePhase` `onChange`: `.active` calls `perfMonitor?.start()`, any other phase calls `perfMonitor?.stop()`.
   - At the top of `stripMoved(to:)`, call `perfMonitor?.noteScroll()`.

Answers for these steps:
- If `expected` is not finite or is ≤ 0, the frame is skipped: not counted, not late, not long. It still becomes the previous timestamp.
- `HitchMeter` state: `previous: CFTimeInterval?`, `windowStart: CFTimeInterval?`, `lateSeconds: Double`, `frames: Int`. `nil` means "no previous frame", and `reset()` sets them back to nil, nil, 0 and 0.
- The warning line reads `warning footprint <X> MB available <Y> MB <context>`, with the same MB figures as the periodic line (`?` for a nil footprint).
- Timer: `let timer = Timer(timeInterval: 5, repeats: true) { … }` then `RunLoop.main.add(timer, forMode: .common)`. Link: `link.add(to: .main, forMode: .common)`.
- `ms(x)` is shorthand only: write `PerfLog.ms(.seconds(x))` at each call site, with no private helper.
- `noteScroll()` does nothing unless the monitor is started.
- `model.sections` is the list of chapters loaded into the strip (ReaderModel.swift:61), which is the "chapters loaded" figure.
- Imports: write `import UIKit`, `import Darwin` and `import os` explicitly.
- `DisplayLinkProxy` is nested inside `ReaderPerfMonitor` (declared in the class body), so it can call the monitor's `private func frame(_:)`.
- `memoryFootprint()`:
  ```swift
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
  let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
  }
  return result == KERN_SUCCESS ? info.phys_footprint : nil
  ```
  A changed `count` after the call is ignored.
- MB: `Int((Double(bytes) / 1_048_576).rounded())` for both values, converting each from its own type (`UInt64` footprint, `Int` available) to `Double`.
- Tests: start at `t = 100.0`. "145 steady frames" means 145 calls, the first (non-counting) one included. Compare `expected` with `accuracy: 1e-9`. The ±1 on `frames` covers floating-point rounding at the 1 s boundary; no other timestamp tricks are needed.
- If the monitor is freed without `stop()`: the proxy invalidates the link on its next tick, and the timer closure invalidates its own timer when `self` is nil (`guard let self else { timer.invalidate(); return }`, using the timer passed to the closure). The memory-warning closure does nothing when `self` is nil. No `deinit` is needed.
- `ReaderView` `.onAppear` is the one on the main modifier chain (the block that sets `UIApplication.shared.isIdleTimerDisabled`, ReaderView.swift:173). If `perfMonitor` already exists there, only call `perfMonitor?.start()`; create a new monitor only when it is nil.
- Turning logging off while the reader is open takes effect at the next `start()` (next open or return to the foreground). Entries stop at once anyway, as `PerfLog.log` checks the switch on every call.

## Process
- Branch `yaaw/reader-performance`, local only: nothing is pushed and CI is not used (user decision, 2026-11-22). The implementer only edits the files in Files, then stops and reports. The orchestrator commits the ticket as one commit `NN: <subject>`, builds it locally with xtool and installs it on the phone over Wi-Fi when the phone is reachable.
- There is no Swift toolchain on this machine. The "fails before the change" evidence is a short explanation of why the new tests can't pass without the change (a missing type, a wrong output). No red commit is pushed.
- The deployment target is iOS 17.0 (project.yml), so `Duration`, `ContinuousClock` and `MainActor.assumeIsolated` need no `@available` guard.
- Swift 5 language mode in both builds (project.yml `SWIFT_VERSION: "5.0"`, Package.swift `.swiftLanguageMode(.v5)`). Warnings are not errors and are not checked by Done when; avoid adding them. Tests use XCTest with `@testable import Ahoge`. New files under `Ahoge/` are picked up by XcodeGen (CI generates the project from project.yml) and by xtool (Package.swift has only the app target). New files under `Tests/AhogeTests/` are picked up by XcodeGen only: tests compile and run only in the iOS CI job. No project file is edited.

## Done when
- [ ] Before the change, the new tests fail because `HitchMeter` doesn't exist (explained in the report; no local Swift toolchain).
- [ ] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [ ] New or changed tests are written but not run: xtool builds only the app target and CI is not used. Their correctness rests on review.
- [ ] (run by the implementer before the commit) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- With logging on, scroll a webtoon chapter for a minute, then Share logs: the session has `[reader] open`, then `[memory] footprint … MB available … MB` about every 5 s, `[hitch] second … ms/s` lines while scrolling, and `[hitch] frame …` lines when it stutters. Closing the reader logs `[reader] close`.
- With logging off, the reader looks and scrolls as before.

## Do not
- Add dependencies.
- Touch files not listed above.
- Run the display link or timer when logging is off.
- Change reader behaviour (R15): no change to items, prefetch, layout or scroll position.
- Use `onScrollGeometryChange` or other iOS 18 APIs (the deployment target is iOS 17).

## Context
PRD requirements this ticket delivers:
- R5. While the reader is open, every 5 s an entry records the app's memory footprint and `os_proc_available_memory`.
- R6. Each memory warning adds an entry.
- R7. Each frame longer than twice the expected frame time adds a hitch entry, recording the decodes running, the item count and the chapters loaded.
- R8. Once a second while scrolling, an entry records the total hitch time in ms per second.
- R15. The reader behaves the same with the toggle on or off.

Facts:
- Verified (RESEARCH.md B5, Apple CADisplayLink docs): the frame interval is `targetTimestamp − timestamp`, and `timestamp` is when the previous frame was shown. Apple's hitch thresholds: under 5 ms/s good, 5–10 investigate, 10+ act.
- Verified (RESEARCH.md B4): `os_proc_available_memory()` (iOS 13+) returns the current limit minus the footprint, 0 when over. `didReceiveMemoryWarningNotification` has no `userInfo`.
- Inferred (RESEARCH.md: `phys_footprint` has no Apple reference page; it is the figure WWDC18 416 uses): `task_vm_info.phys_footprint` is the footprint iOS's memory limit counts.
- Verified (ReaderView.swift:356-370): `stripMoved(to:)` runs on every strip offset change in webtoon mode, so it marks scrolling. Paged modes don't call it, so paged reading logs long frames and memory but no per-second figures.
- Verified (ReaderView.swift:147-149): the `scenePhase` `onChange` already starts and stops the reading clock.
