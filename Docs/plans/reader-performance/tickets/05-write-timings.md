# 05 — Write timings

- **Status:** todo
- **Blocked by:** 03, 04
- **Change type:** logic
- **Model:** haiku

## Goal
With logging on, each progress save (`saveProgress`) and each navigation snapshot save (`readerMoved`) that the reader makes logs how long it took on the main thread.

## Files
- modify: `Ahoge/Features/Reader/ReaderModel.swift`
- modify: `Ahoge/Features/Reader/ReaderView.swift`

## Interfaces
```swift
// Unchanged signatures, only wrapped in timing:
// LibraryRepository.saveProgress(_ chapter: ChapterRecord, page: Int, pageCount: Int)
// AppNavigator.readerMoved(to chapter: ChapterRecord, page: Int)

// Ticket 01 interfaces this depends on:
// PerfLog.shared.log(_ category: String, _ message: @autoclosure () -> String)
// PerfLog.ms(_ duration: Duration) -> String
```

## Steps
1. `ReaderModel.positionChanged`: there are 2 `repo.saveProgress(...)` calls (the `.page` case and the `.end` case). Wrap each as `let took = ContinuousClock().measure { repo.saveProgress(...) }`, followed by `PerfLog.shared.log("write", "saveProgress \(PerfLog.ms(took)) ms \(item.chapter.name) p\(page + 1)")`. In the `.end` case the page is `count - 1`, so log `p\(count)`.
2. `ReaderView`: there are 2 `.onChange` modifiers calling `navigator.readerMoved(to: model.currentChapter, page: model.currentPage)` (one on `model.currentPage`, one on `model.currentChapter.key`). Wrap each the same way and log `PerfLog.shared.log("write", "readerMoved \(PerfLog.ms(took)) ms")`.
3. Keep the calls' arguments and order exactly as they are. Multi-statement closure bodies are fine in the zero-argument `onChange` form.
4. The timing runs whether or not logging is on: `measure` costs nanoseconds, and `PerfLog.shared.log` does nothing when off. Don't add an `isEnabled` check.
5. What 03 and 04 change in these files: 03 changes only the `prefetch` loop in `positionChanged`, `loadNext`, `prefetch` and `pages(of:)` in ReaderModel, and the `label:` arguments in `item(for:paged:)` and `spread(_:)` in ReaderView. 04 changes `.onAppear`, `.onDisappear`, the `scenePhase` `onChange` and `stripMoved(to:)` in ReaderView. Neither touches the `saveProgress` calls, the local names in `positionChanged` (`repo`, `item`, `first`, `count`, `page`, `sections`) or the two `readerMoved` `onChange` lines.
6. This ticket adds no test, so it needs no "fails before the change" evidence. The existing tests must still pass.

Facts for these steps (Verified, read this session):
- `func saveProgress(_ chapter: ChapterRecord, page: Int, pageCount: Int)` and `func readerMoved(to chapter: ChapterRecord, page: Int)` are synchronous and don't throw, so `ContinuousClock().measure { … }` needs no `try` or `await`.
- In `positionChanged`, the `.page` case binds `case .page(_, let first, let count)` and computes `let page = item.spread.map(\.index).max() ?? first`. `page` is 0-based, so the displayed number is `page + 1`. `item` is the `ReaderModel.Item` and `repo` is the function's `LibraryRepository` parameter.
- The `.end` case reads `if let count = sections.first(where: { $0.id == item.chapter.url })?.pages.count, count > 0` and saves `page: count - 1`, the last page, which shows as `p\(count)`.
- `item.chapter` is a `ChapterRecord` with `name: String`. `model.currentChapter` is a non-optional `ChapterRecord`.
- In `ReaderView` the two calls use the zero-argument `onChange` form:
  `.onChange(of: model.currentPage) { navigator.readerMoved(to: model.currentChapter, page: model.currentPage) }`
  `.onChange(of: model.currentChapter.key) { navigator.readerMoved(to: model.currentChapter, page: model.currentPage) }`
  Keep that form; only the closure body changes.
- `ReaderModelTests` is `Tests/AhogeTests/ReaderModelTests.swift`. It must pass unchanged, and timing doesn't change what is saved.

## Process
- Branch `yaaw/reader-performance`, local only: nothing is pushed and CI is not used (user decision, 2026-11-22). The implementer only edits the files in Files, then stops and reports. The orchestrator commits the ticket as one commit `NN: <subject>`, builds it locally with xtool and installs it on the phone over Wi-Fi when the phone is reachable.
- There is no Swift toolchain on this machine. The "fails before the change" evidence is a short explanation of why the new tests can't pass without the change (a missing type, a wrong output). No red commit is pushed.
- The deployment target is iOS 17.0 (project.yml), so `Duration`, `ContinuousClock` and `MainActor.assumeIsolated` need no `@available` guard.
- Swift 5 language mode in both builds (project.yml `SWIFT_VERSION: "5.0"`, Package.swift `.swiftLanguageMode(.v5)`). Warnings are not errors and are not checked by Done when; avoid adding them. Tests use XCTest with `@testable import Ahoge`. New files under `Ahoge/` are picked up by XcodeGen (CI generates the project from project.yml) and by xtool (Package.swift has only the app target). New files under `Tests/AhogeTests/` are picked up by XcodeGen only: tests compile and run only in the iOS CI job. No project file is edited.

## Done when
- [ ] (run by the orchestrator) `xtool dev build -c release` in WSL, on a copy of the working tree in `~/.ahoge-local`, exits 0.
- [ ] New or changed tests are written but not run: xtool builds only the app target and CI is not used. Their correctness rests on review.
- [ ] (run by the implementer before the commit) `git status --short -- Ahoge Tests` lists only the files in Files.

## User checks
- With logging on, read through a few pages, then Share logs: the session has `[write] saveProgress … ms <chapter> pN` lines (one per page change) and `[write] readerMoved … ms` lines.

## Do not
- Add dependencies.
- Touch files not listed above.
- Move either write off the main thread, or change when it happens (R15: only logging is added).
- Log a URL or request header.

## Context
PRD requirement this ticket delivers:
- R9. Each `saveProgress` and `readerMoved` call made by the reader adds its duration.

Facts (Verified, read this session):
- `LibraryRepository.saveProgress` runs a synchronous GRDB write on the main actor (LibraryRepository.swift:294-329), to a `DatabaseQueue` without WAL (LibraryRepository.swift:51).
- `AppNavigator.readerMoved` encodes and saves a JSON snapshot to UserDefaults (AppNavigator.swift:99-103, 124-140).
- `ReaderModel.positionChanged` calls `repo.saveProgress` at ReaderModel.swift:188 and :201. `ReaderView` calls `navigator.readerMoved` at ReaderView.swift:152-153. Ticket 03 also edits `ReaderModel.positionChanged` (the prefetch loop) and ticket 04 edits `ReaderView`, so this ticket's line numbers move. Find the calls by name.
