# 06 — Late-load guard and leak counts

- **Status:** done
- **Blocked by:** 05
- **Change type:** logic
- **Model:** opus

## Goal
A page that leaves the screen while its image is still loading no longer takes that image once the load finishes. With logging on, every hitch and memory line also says how many page images are still alive, how many of them are in the cache, and how many zoom views are alive, so the next logged session shows whether decoded pages are leaking and where.

## Why
The logged session of 2026-11-21 (19:01–20:19) was killed by iOS for memory: the footprint rose about 4.3 MB per page read, from 126 MB to 3368 MB with 8 MB left. The 96 MB image cache isn't where that memory sits: two memory warnings emptied it and the footprint kept rising. `ReaderPageView` already lets go of its image in `.onDisappear`, but `.task` assigns `image = loaded` even after it was cancelled, so a page that scrolled away mid-load keeps its image off screen.

## Files
- modify: `Ahoge/Features/Reader/ReaderPageView.swift`
- modify: `Ahoge/Features/Reader/ZoomableImage.swift`
- modify: `Ahoge/Features/Reader/ReaderPerfMonitor.swift`
- modify: `Ahoge/Features/Reader/ReaderView.swift`
- create: `Tests/AhogeTests/ShownPagesTests.swift`

## Interfaces
```swift
/// Page images handed to reader page views, held weakly, to count those still alive.
@MainActor enum ShownPages {
    static func register(_ image: UIImage, key: String)
    static func registerZoomView(_ view: UIView)
    /// Alive images, those of them still in `ImageMemoryCache`, and alive zoom views.
    static func counts() -> (alive: Int, cached: Int, zoomViews: Int)
    static func reset() // tests only
}
```

## Steps
1. In `ReaderPageView`'s `.task`, return before `image = loaded` when `Task.isCancelled`.
2. Register every image a page view takes (from `init`, `.onAppear` and `.task`) with `ShownPages.register`.
3. `ZoomingImageView.init` registers itself with `ShownPages.registerZoomView`.
4. The reader's monitor context appends `shown <alive> cached <cached> views <zoomViews>`.
5. Tests: alive counts drop when an image is freed; cached counts only images still in the cache under the same key.

## Done when
- [x] `xtool dev build -c release` in WSL exits 0.
- [x] Tests written, not run (Q26).

## User checks
- Log on, read about 50 pages in paged mode, Share logs. Compare `shown` and `views` on the memory lines with the page count. If `shown` minus `cached` keeps rising with pages read, decoded pages are leaking from views. If both stay small while the footprint still rises, the leak is outside the page views.
