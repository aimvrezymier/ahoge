# 01 — Asura details, chapters and pages from the API

- **Status:** todo
- **Blocked by:** none
- **Change type:** logic
- **Model:** haiku

## Goal
Asura Scans series open with their details and chapter list, and chapters open with their pages, using only `https://api.asurascans.com/api`. No request goes to the Cloudflare-protected `https://asurascans.com` pages.

## Repository and branch
All work is in the extension repository `C:\Users\keean\Desktop\QuackyDev\projects\ahoge-extension`, not in ahoge.
Before step 1: `git -C C:/Users/keean/Desktop/QuackyDev/projects/ahoge-extension switch -c yaaw/asura-cloudflare-chapters main`. Commit there with the repo's configured identity (`git config user.name` is `QuackDev`, verified), with exactly the commit message given in step 5. Never push.

## Files
- create: `sources/en/asurascans/asurascans.test.mjs`
- modify: `sources/en/asurascans/source.js`
- modify: `sources/en/asurascans/meta.json`

## Interfaces
```js
// source.js: the exported shape stays the same. popular, latest, search and filters are not touched.
source = {
  popular(page) -> Promise<{ manga: { url, title, cover }[], hasNextPage }>,   // unchanged
  latest(page)  -> same,                                                       // unchanged
  search(q, page, filters) -> same,                                            // unchanged
  filters()     -> unchanged,
  async details(url)  -> Promise<{ title, cover, author, artist, description, genres: string[], status }>,
  async chapters(url) -> Promise<{ url, name, number, date, scanlator: null }[]>,
  async pages(url)    -> Promise<{ url, headers }[]>,
};

// Helpers already in templates/_common.js (bundled before source.js, use them, don't redefine):
// pathOf(url), query(pairs), parseDate(text, now), unique(values), ensureOk(response)
// Host API (docs/HOST_API.md): http.get(url, { headers }) -> Promise<{ status, url, headers, body }>,
// html.parse(body, baseUrl) -> Element (with .text())

// New private helper to add in source.js:
function slugOf(url)   // "/comics/overgeared-7ba78ec7" or "/comics/overgeared-7ba78ec7/chapter/12" -> "overgeared-7ba78ec7"
                       // = url.split("/").filter(Boolean)[1]
async function api(path) // GET API + path with HEADERS, ensureOk, JSON.parse(body); no try/catch.
                         // A Cloudflare challenge is already thrown as CloudflareError by the host http (runtime/http.mjs:116),
                         // and a non-JSON 200 throwing SyntaxError is acceptable (check.mjs reports it as broken).

// Test seam (exists): runtime/host.mjs
export function loadSource(script, { fetchImpl, userAgent, log, callTimeoutMs })
// scripts/lib/bundle.mjs
export function bundleSource(root, sourceDir) -> { meta, script }
```

Stored URLs (keep exactly, as the library matches chapters by URL):
- manga: `/comics/<slug>` where `<slug>` is the API's `public_url` segment, e.g. `/comics/overgeared-7ba78ec7`
- chapter: `/comics/<slug>/chapter/<n>`, where `<slug>` is the slug segment of the manga URL passed to `chapters(url)`, and `<n>` is `String(c.number).replace(/\.0$/, "")`

## Steps
1. **Failing test.** Create `sources/en/asurascans/asurascans.test.mjs` following `sources/en/mangadex/mangadex.test.mjs` (same imports of `bundleSource` and `loadSource`, same `makeSource(handler)` with a fake `fetchImpl` that records called URLs and answers JSON, or 404 when the handler returns nothing). Use the API excerpts in Context as test data. Fixture values the ticket does not fix are free: for example, the premium chapter is `{ id: 3, number: 348, title: "Locked", is_premium: true, early_access_until: null, created_at: "2026-11-20T00:00:00Z" }` and the early-access one is `{ id: 4, number: 350, is_premium: false, early_access_until: "2999-01-01T00:00:00Z", created_at: "2026-11-22T00:00:00Z" }`. The title-less chapter simply omits `title`. Tests:
   1. `details("/comics/overgeared-7ba78ec7")` calls exactly `https://api.asurascans.com/api/series/overgeared-7ba78ec7` and returns `{ title: "Overgeared", cover: "https://cdn.asurascans.com/asura-images/covers/overgeared.905990.webp", author: "LEE Dong Wook/ PARK Saenal", artist: "REDICE Studio", description: "Shin Youngwoo is a player.", genres: ["Manhwa", "Action", "Adventure"], status: "ongoing" }`. The excerpt description is `"<p>Shin Youngwoo is a player.</p>"`, to show the HTML is turned into text. A second case has status `"dropped"` → `"cancelled"`.
   2. `chapters("/comics/overgeared-7ba78ec7")` calls exactly `https://api.asurascans.com/api/series/overgeared-7ba78ec7/chapters` and returns, in API order:
      - `{ url: "/comics/overgeared-7ba78ec7/chapter/349", name: "Chapter 349 - Trauma", number: 349, date: Date.parse("2026-11-21T04:14:33.222666Z"), scanlator: null }`, from a chapter whose `early_access_until` is in the past;
      - `{ url: "/comics/overgeared-7ba78ec7/chapter/1", name: "Chapter 1", number: 1, ... }`, from a chapter with no `title`.

      It leaves out one chapter with `is_premium: true` and one whose `early_access_until` is in the future (use `"2999-01-01T00:00:00Z"`). `date` is epoch milliseconds: `parseDate` in `templates/_common.js` parses ISO timestamps with `Date.parse`, so assert `date === Date.parse("2026-11-21T04:14:33.222666Z")`. Give the `Chapter 1` item `created_at: "2025-01-01T00:00:00Z"` and assert `date === Date.parse("2025-01-01T00:00:00Z")`.
   3. `pages("/comics/overgeared-7ba78ec7/chapter/1")` calls exactly `https://api.asurascans.com/api/series/overgeared-7ba78ec7/chapters/1` and returns `[{ url: "https://cdn.asurascans.com/asura-images/chapters/overgeared/1/001.webp?v=1791877385", headers: { Referer: "https://asurascans.com/" } }]`.
   4. `pages` throws `/This chapter is premium on Asura Scans/` when `data.is_locked` is `true`, and also when `data.chapter.pages` is `[]`.
   5. `pages` throws `/This chapter uses scrambled images/` when a page has a non-empty `tiles` array.
   6. Each of tests 1–5 also asserts, on its own `calls` array, that no called URL starts with `https://asurascans.com`. There is no separate test 6.

   Run `node --test sources/en/asurascans/asurascans.test.mjs`. It must fail, because the source still scrapes HTML.
2. **source.js.** Add `slugOf(url)` and `api(path)` as in Interfaces. Rewrite `details`, `chapters` and `pages`:
   - `details(url)`: `const d = (await api("/series/" + slugOf(url))).series;`. Then keep today's mapping exactly, but read the cover as `cover: d.cover || ""`. Description is `d.description ? html.parse("<div>" + d.description + "</div>", BASE).text() : ""`. Genres are `(d.genres || []).map((g) => g.name)`, with `d.type` capitalised and unshifted first, then `unique(genres)`. Status is `STATUS[String(d.status || "").toLowerCase()] || "unknown"`. Do not guard a missing `series`: a missing series gives HTTP 404, which `ensureOk` already throws, and any other malformed body throwing a TypeError is acceptable.
   - `chapters(url)`: `const slug = slugOf(url); const list = (await api("/series/" + slug + "/chapters")).data || [];`. Then keep today's filter (`!isLocked(c, now)`) and mapping exactly, using `slug` in the URL: `number: Number(c.number)`, `date: c.created_at ? parseDate(c.created_at) : null`. Do not add handling for items with no `number`; today's code has none.
   - `pages(url)`: `const parts = url.split("/").filter(Boolean)`, slug `parts[1]`, number `parts[3]`. Then `const data = (await api("/series/" + parts[1] + "/chapters/" + parts[3])).data || {};`, so a missing `data` also ends in the premium message below. Pass `parts[3]` as it is; the API accepts decimal numbers (verified: `series/murim-login/chapters/206.5` → 200 with 4 pages). Compute `const pages = (data && data.chapter && data.chapter.pages) || [];`. If `data.is_locked` is true or `pages.length === 0`, throw `"This chapter is premium on Asura Scans"`. A missing `data.chapter` therefore counts as no pages. Keep the tiles check (`pages.some((p) => p.tiles && p.tiles.length)`) and the `{ url: p.url, headers: HEADERS }` mapping. `tiles` is the API's real field name: upstream keiyoushi's `PageDto` for this same endpoint has `tiles`, `tile_cols` and `tile_rows`. A locked chapter comes back as HTTP 200 with `is_locked: true` and `pages: []` (verified: `series/the-hero-returns/chapters/180`), so no 4xx mapping is needed. Do not guard a URL with no chapter segment: `/chapters/undefined` gives HTTP 404, which `ensureOk` throws, and that is acceptable.
3. Delete what is now unused: `getDocument`, `unwrap`, `astroProp`, and the header comment's mention of Astro island props. Rewrite line 1 as: `// Asura Scans. Listing, details, chapters and pages use the site's JSON API; the site pages sit behind a Cloudflare challenge.` Keep line 2 (the keiyoushi port note). Keep `isLocked`, `STATUS`, `HEADERS`, `BASE`, `API`, `LIMIT`, `series`, `filters`, `SORTS`, `STATUSES` and `TYPES`.
4. `meta.json`: `"version": "1.0.0"` → `"version": "1.1.0"`. Nothing else.
5. Run the Done-when commands. Commit the three files with the message `01: Load Asura details, chapters and pages from its JSON API — the site pages now sit behind a Cloudflare challenge that the API does not have`.

## Done when
- [ ] `node --test sources/en/asurascans/asurascans.test.mjs` passes (run in the extension repo).
- [ ] `npm test` passes: 0 failures. The suite had 250 passing tests before this ticket (verified 2026-11-22); the total grows by the new file's tests. If a test outside `sources/en/asurascans/` fails before your change, stop and report it.
- [ ] `grep -nE "getDocument|astroProp|unwrap|\[props\]" sources/en/asurascans/source.js` prints nothing.
- [ ] `npm run build` exits 0 and `out/index.json` lists `en.asurascans` with `"version": "1.1.0"`.
- [ ] `node scripts/check.mjs --dir out --only en.asurascans` prints `OK` for en.asurascans (live network: popular → details → chapters → pages). Run it with no other flags. It also writes the gitignored `health-report.json`, which is expected. If it reports `unverified` or `broken`, paste the output and stop; do not change the check.
- [ ] Type-check: n/a. The extension repo has no type-checker; `npm test` loads and runs the bundled script.

## User checks
Serve the build from the PC: `python -m http.server 8000 --bind 0.0.0.0 --directory out` in the extension repo (the PC's LAN address was 192.168.100.113 on 2026-11-22; check `ipconfig` again).
1. In Ahoge → Browse → Extensions → Repositories, remove the default repository with **uninstall off**, so every source stays installed.
2. Add `http://<PC address>:8000/index.json`. Asura Scans shows "update available". Update it.
3. Open an Asura Scans series that is in your library. Details and the chapter list load with no Cloudflare message, and its read marks are still there.
4. Open one chapter. Its pages load.
5. Only after 3 and 4 pass: tell Claude, which then pushes (a separate step, not part of this ticket). After that push, remove the local repository with **uninstall off** and add `https://raw.githubusercontent.com/QuackyPROG/ahoge-extension/repo/index.json` back.

## Do not
- Add dependencies.
- Touch files not listed above (no changes in ahoge, `templates/`, `runtime/`, `scripts/`, other sources).
- Push anything, or touch the `repo` branch.
- Change stored URL formats, `popular`, `latest`, `search` or `filters`.
- Add a fallback to the site pages.
- Change or weaken `scripts/check.mjs`, or skip a test.

## Context
PRD requirements this ticket delivers (PRD.md, approved 2026-11-22):
1. `details(url)` gets its data from `GET https://api.asurascans.com/api/series/<slug>`, where `<slug>` is read from the stored manga URL `/comics/<slug-hash>`.
2. `details` returns the same fields as today: title, cover, author, artist, description as plain text, genres with the type first, status mapped the same way (dropped/axed → cancelled).
3. `chapters(url)` gets its list from `GET https://api.asurascans.com/api/series/<slug>/chapters`.
4. `chapters` returns chapter URLs in the existing form `/comics/<slug>/chapter/<n>`, with the same names (`Chapter <n>` plus ` - <title>` when there is one), number, and date from `created_at`.
5. `chapters` leaves out premium and early-access chapters, using the API's `is_premium` and `early_access_until`.
6. `pages(url)` reads the slug and number from `/comics/<slug>/chapter/<n>` and gets pages from `GET https://api.asurascans.com/api/series/<slug>/chapters/<n>`.
7. `pages` throws "This chapter is premium on Asura Scans" when the API marks the chapter locked or returns no pages, and "This chapter uses scrambled images, which Ahoge can't show yet" when a page comes back as tiles.
8. No request in `details`, `chapters` or `pages` goes to `https://asurascans.com`. The HTML scraping code is deleted, with no fallback.
9. `meta.json` version is `1.1.0`.
10. `npm test` passes, including the new `asurascans.test.mjs`.
11. `node scripts/check.mjs --only en.asurascans` reports all steps returning data against the live site.
12. The user tests from a Wi-Fi `http://` repository on the phone (User checks).
13. Nothing is pushed until the user confirms 12.

Verified API facts (curl, 2026-11-22). The API accepts any `-xxxxxxxx` suffix on the slug, or none.

`GET /api/series/overgeared-7ba78ec7` (excerpt):
```json
{"series":{"slug":"overgeared","title":"Overgeared","description":"<p>Shin Youngwoo is a player.</p>","cover":"https://cdn.asurascans.com/asura-images/covers/overgeared.905990.webp","status":"ongoing","type":"manhwa","author":"LEE Dong Wook/ PARK Saenal","artist":"REDICE Studio","public_url":"/comics/overgeared-7ba78ec7","genres":[{"id":1,"name":"Action","slug":"action"},{"id":4,"name":"Adventure","slug":"adventure"}]}}
```
`GET /api/series/overgeared-7ba78ec7/chapters` (excerpt; one array, no paging; list items have no `is_locked`):
```json
{"data":[{"id":265020,"series_id":2165,"number":349,"title":"Trauma","slug":"chapter-349","is_premium":false,"early_access_until":"2026-11-21T10:14:32.215031Z","published_at":"2026-11-21T04:14:32.215031Z","created_at":"2026-11-21T04:14:33.222666Z","series_slug":"overgeared"}]}
```
`GET /api/series/overgeared-7ba78ec7/chapters/1` (excerpt):
```json
{"data":{"access_gate":"","is_locked":false,"unlock_time":null,"chapter":{"id":1,"number":1,"pages":[{"url":"https://cdn.asurascans.com/asura-images/chapters/overgeared/1/001.webp?v=1791877385","width":1238,"height":800}]}}}
```

Today's code to keep behaviour from: `sources/en/asurascans/source.js` lines 80-84 (`isLocked`), 92-106 (`details` mapping), 108-127 (`chapters` mapping), 129-135 (`pages` checks).
