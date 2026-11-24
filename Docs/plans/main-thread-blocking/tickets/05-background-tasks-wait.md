# 05 — Background tasks wait for the library load

- **Status:** todo
- **Blocked by:** 04
- **Change type:** logic
- **Model:** haiku

## Goal
When iOS starts a background update or backup while the library is still loading, the task waits for the load and then runs. If the load fails, the task completes with `success: false`.

## Files
- modify: `Ahoge/Library/BackgroundRefresh.swift`
- modify: `Ahoge/App/AppServices.swift`
- modify: `Tests/AhogeTests/AppServicesTests.swift`

## Interfaces
```swift
// Ahoge/Library/BackgroundRefresh.swift  (@MainActor enum BackgroundRefresh)
static var context: Context?                 // existing, set by AppServices after a load
/// The services that set `context`; held weakly so tests do not keep them alive.
static weak var services: AppServices?       // new
/// `context` if set; otherwise waits for `services` to finish loading and returns `context` then (nil if the load failed or there are no services).
static func currentContext() async -> Context?

// Ahoge/App/AppServices.swift (after ticket 04)
func ready() async -> Loaded?   // waits for the current load
```

## Steps
1. Tests first, in `Tests/AhogeTests/AppServicesTests.swift`:
   - Do not override `setUp` or `tearDown`. Instead, the first two lines of each of the two new tests are `BackgroundRefresh.context = nil` and `BackgroundRefresh.services = nil`, so a test never sees another test's context. (The class is already `@MainActor`, so these lines run on the main actor.)
   - Add `func testBackgroundContextWaitsForTheLoad() async throws`: make services on a good database file with `makeServices`, then immediately `let context = await BackgroundRefresh.currentContext()`; assert `XCTAssertNotNil(context)` and that `services.state` is `.loaded`.
   - Add `func testBackgroundContextIsNilWhenTheLoadFails() async throws`: make services on a folder path (the existing failing case), then `let context = await BackgroundRefresh.currentContext()` and assert `XCTAssertNil(context)` and that `services.state` is `.failed`. Reading `services.state` after the wait keeps `services` alive (and so `BackgroundRefresh.services` set) for the whole wait.
2. In `BackgroundRefresh`, add `static weak var services: AppServices?` and `static func currentContext() async -> Context? { if let context { return context }; _ = await services?.ready(); return context }`.
3. In `AppServices.init`, add `BackgroundRefresh.services = self` on the line directly before the `load()` call.
4. In `BackgroundRefresh.swift`, below the enum, add a completion guard so the task is completed exactly once, either by the work or by expiry. Awaiting the load does not respond to cancellation, so expiry must complete the task itself rather than wait for the work:
   ```swift
   /// Completes a background task once: by its work, or with failure when iOS expires it first.
   @MainActor
   private final class TaskCompletion {
       private let task: BGTask
       private var done = false
       init(_ task: BGTask) { self.task = task }
       func finish(_ success: Bool) {
           guard !done else { return }
           done = true
           task.setTaskCompleted(success: success)
       }
   }
   ```
5. In `BackgroundRefresh.runUpdate(_:)`: keep `schedule()` first, then replace the rest with:
   ```swift
   let completion = TaskCompletion(task)
   let work = Task { @MainActor () -> Bool in
       guard let context = await currentContext(), !Task.isCancelled else { return false }
       await context.updater.update(context.repo.library, repo: context.repo, sources: context.sources, trigger: .automatic)
       return true
   }
   // Registered before the wait; ends the task at once even while the library is still loading.
   task.expirationHandler = {
       work.cancel()
       Task { @MainActor in
           BackgroundRefresh.context?.updater.cancel()
           completion.finish(false)
       }
   }
   Task { @MainActor in completion.finish(await work.value) }
   ```
6. In `BackgroundRefresh.runBackup(_:)`: keep `schedule()` first, then replace the rest with:
   ```swift
   let completion = TaskCompletion(task)
   let work = Task { @MainActor () -> Bool in
       guard let context = await currentContext(), !Task.isCancelled else { return false }
       return await AutoBackup.runIfDue(repo: context.repo, store: context.extensions)
   }
   // Cancelling stops the write before it starts; runIfDue then returns false.
   task.expirationHandler = {
       work.cancel()
       Task { @MainActor in completion.finish(false) }
   }
   Task { @MainActor in completion.finish(await work.value) }
   ```

## Done when
- [ ] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [ ] `grep -n "guard let context else" Ahoge/Library/BackgroundRefresh.swift` prints nothing.
- [ ] New or changed tests are written but not run (Swift tests cannot run on this PC).
- [ ] (run by the implementer) `git status --short -- Ahoge Tests` lists only the files in Files.

## Do not
- Add dependencies.
- Touch files not listed above.
- Change `schedule()` or `register()`.
- Add a time limit to the wait; the expiration handler registered in steps 4 and 5 ends the task when iOS's time runs out.

## Context
- PRD 9: "A background update or backup task that starts while the library is loading waits for the load. It runs once the library is loaded, and completes with `success: false` if the load fails."
- Fact (Verified, BackgroundRefresh.swift): today both `runUpdate` and `runBackup` start with `schedule()` then `guard let context else { task.setTaskCompleted(success: false); return }`. `runUpdate` sets `task.expirationHandler = { Task { @MainActor in updater.cancel() } }` and runs `await updater.update(context.repo.library, repo: context.repo, sources: context.sources, trigger: .automatic)` in a `Task { @MainActor in ... }`. `runBackup` runs `let work = Task { @MainActor in await AutoBackup.runIfDue(repo: context.repo, store: context.extensions) }`, sets `task.expirationHandler = { work.cancel() }` and completes with `await work.value`.
- The orchestrator commits each ticket before the next starts, so ticket 04's changes are committed when this ticket begins and `git status` shows only this ticket's files.
- After ticket 04, `init` ends with `state = .loading` then `load()`; `load()` starts `loadTask = Task { @MainActor in ... }`, which captures `self` strongly, so `AppServices` stays alive while a load runs.
- After ticket 04, `AppServices` sets `BackgroundRefresh.context` during a successful load, before `state` becomes `.loaded`; `ready()` waits for the current load and returns nil on failure.
