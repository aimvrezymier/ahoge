# 09 — Decode paged pages at screen width; tile tall webtoon pages

- **Status:** ready
- **Blocked by:** 08
- **Change type:** logic
- **Model:** sonnet

## Goal
Paged pages decode to the screen's width in pixels instead of up to 2048 px. Very tall webtoon pages may move from 4096 px slices to `CATiledLayer`, if the log after 08 still shows webtoon memory or stutter.

## Why
`ImageLoader.decode` already downsamples with `CGImageSourceCreateThumbnailAtIndex` and `kCGImageSourceThumbnailMaxPixelSize`, and tall pages are already sliced. Paged mode still decodes at up to 2048 px across; an iPhone 15 Pro Max screen is 1290 px, so screen-width decoding saves up to about 60% per page for wider sources.

## Steps
1. Pass the reader's width in pixels to paged decodes, as webtoon mode already does with `decodeWidth`.
2. Decide on tiling from the log after 08.

## Done when
- [ ] `xtool dev build -c release` in WSL exits 0.
