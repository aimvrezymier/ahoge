# PRD: asura-cloudflare-chapters

Status: approved (2026-11-22)

## Problem
In Asura Scans, the manga lists load but the chapters don't. Ahoge shows a Cloudflare error and offers "Open web view". After the page loads and Done is tapped, the chapters still fail. Listing uses Asura's JSON API, which has no Cloudflare check. Details, chapters and pages scrape the site's pages, and those return a Cloudflare challenge.

## Goal
Asura Scans series open with their details and chapter list, and chapters open with their pages, without any Cloudflare check. Manga already in the library keep their read marks, progress and downloads.

## Users and stories
- As an Ahoge reader, I can open an Asura Scans series and see its chapters, so that I can read it without solving a Cloudflare check.
- As an Ahoge reader with Asura manga in my library, I can refresh them after the update and keep my read marks, progress and downloads.

## Requirements
All changes are in `ahoge-extension/sources/en/asurascans/`.
1. `details(url)` gets its data from `GET https://api.asurascans.com/api/series/<slug>`, where `<slug>` is read from the stored manga URL `/comics/<slug-hash>`.
2. `details` returns the same fields as today: title, cover, author, artist, description as plain text, genres with the type (Manhwa/Manhua/Manga) first, and status mapped the same way (dropped/axed → cancelled).
3. `chapters(url)` gets its list from `GET https://api.asurascans.com/api/series/<slug>/chapters`.
4. `chapters` returns chapter URLs in the existing form `/comics/<slug>/chapter/<n>`, with the same names (`Chapter <n>` plus ` - <title>` when there is one), number, and date from `created_at`.
5. `chapters` leaves out premium and early-access chapters, using the API's `is_premium` and `early_access_until`.
6. `pages(url)` reads the slug and number from the chapter URL `/comics/<slug>/chapter/<n>` and gets the page list from `GET https://api.asurascans.com/api/series/<slug>/chapters/<n>`.
7. `pages` throws "This chapter is premium on Asura Scans" when the API marks the chapter locked or returns no pages, and "This chapter uses scrambled images, which Ahoge can't show yet" when a page comes back as tiles.
8. No request in `details`, `chapters` or `pages` goes to `https://asurascans.com`. The HTML scraping code is deleted, with no fallback to the site pages.
9. `meta.json` version is `1.1.0`.
10. `npm test` passes, including a new `sources/en/asurascans/asurascans.test.mjs` that covers requirements 1–8.
11. `node scripts/check.mjs --only en.asurascans` reports popular → details → chapters → pages all returning data against the live site.
12. The build is served from this PC over Wi-Fi and added in Ahoge as an `http://` repository. The user opens one series and one chapter on the phone and confirms both work.
13. Nothing is pushed to the extension repo's `repo` branch until the user has confirmed requirement 12.

## Test seams
- `loadSource(script, { fetchImpl })` from `runtime/host.mjs`, used by the new `sources/en/asurascans/asurascans.test.mjs` in the pattern of `sources/en/mangadex/mangadex.test.mjs`. Test data is short excerpts of the real API responses captured on 2026-11-22, inline in the test file.
- `node scripts/check.mjs --only en.asurascans` against the live site.

## Facts
- Verified (ahoge-extension sources/en/asurascans/source.js): listing and search use `https://api.asurascans.com/api/series`. `details`, `chapters` and `pages` scrape `https://asurascans.com` pages and read their Astro island props.
- Verified (curl from this PC on 2026-11-22 with Ahoge's iPhone UA): `asurascans.com/comics/...` and a chapter page return 403 with `cf-mitigated: challenge`. `api.asurascans.com` and `cdn.asurascans.com` return 200.
- Verified (curl on 2026-11-22): `GET /api/series/<slug>` returns a `series` object with title, description, cover, status, type, author, artist and genres. `GET /api/series/<slug>/chapters` returns every chapter in one `data` array, with no paging. `GET /api/series/<slug>/chapters/<number>` returns `chapter.pages[]` with url, width and height, plus is_locked, access_gate and unlock_time. All three accept both the plain slug and the hashed `public_url` slug (e.g. `overgeared-7ba78ec7`).
- Verified (ahoge Library/ChapterMerge.swift:23-29): a refreshed chapter list is matched to stored chapters by `url`, so read marks, progress and downloads carry over only when chapter URLs stay the same.
- Verified (ahoge Services/SourceManager.swift:21-37, Features/Shared/WebViewSheet.swift, SourceRuntime/HTTP/HTTPTransport.swift): Done copies every web view cookie into the stored cookies and into each running source's jar. The web view uses the same User-Agent as sources.
- Verified (ahoge-extension README.md): sources reach the phone through `index.json` on the extension repo's `repo` branch. The version in `meta.json` must be bumped when `source.js` changes.
- Verified (ahoge Extensions/RepoClient.swift:30, project.yml:65-66): Ahoge accepts `http://` repository URLs and allows arbitrary loads.

## Decisions
- Move Asura's details, chapters and pages to the JSON API, as a change in the extension only (rejected: fixing only the app's Cloudflare handoff, or doing both in this feature).
- Keep leaving out premium and early-access chapters (rejected: showing them).
- Test from a build served over Wi-Fi as an `http://` repository, and push only after the user confirms (rejected: pushing straight away).
- Confirm with `npm test` on saved API excerpts, the live check, and the user on the phone.
- Keep stored manga and chapter URLs unchanged and read the slug and number back out of them (rejected: new URL formats).
- Delete the HTML scraping, with no fallback (rejected: keeping it as a fallback).
- Version `1.1.0` (rejected: `2.0.0`).
- Keep both `pages` error messages, including the tiles check (rejected: dropping the tiles check).
- Chapter date stays `created_at` (rejected: `published_at`).
- Test data inline in the test file (rejected: separate fixture files).

## Out of scope
- The app's Cloudflare Done handoff bug (deferred to its own bug).
- Showing premium or early-access chapters (refused).
- Pushing to the `repo` branch before the user confirms on the phone (deferred until then).
- Per-source history (separate feature `source-history`).
- Any change to Ahoge's Swift code.

## Open facts
- **Unknown:** why the app's Cloudflare Done handoff fails after the challenge is solved. Resolved by the separate deferred bug, with a logged run on the phone.
