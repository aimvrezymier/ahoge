# 02 — Asura details accepts a series wrapped in `data`

- **Status:** done
- **Blocked by:** 01
- **Change type:** logic
- **Model:** haiku

## Goal
Asura series whose API response wraps the series in `data` open their details and chapters, instead of failing with "undefined is not an object (evaluating 'd.description')".

## Repository
All code is in `C:\Users\keean\Desktop\QuackyDev\projects\ahoge-extension`, on branch `yaaw/asura-cloudflare-chapters`, which the orchestrator has already created. Do not commit, push or switch branches.

## Files
- modify: `sources/en/asurascans/source.js`
- modify: `sources/en/asurascans/meta.json`
- modify: `sources/en/asurascans/asurascans.test.mjs`

## Interfaces
```js
// source.js, existing (keep): async details(url) -> Promise<{ title, cover, author, artist, description, genres, status }>
// current first line of details:
const d = (await api("/series/" + slugOf(url))).series;
// becomes:
const json = await api("/series/" + slugOf(url));
const d = json.series || (json.data && json.data.series);
if (!d) throw new Error("Asura series data not found");
```

## Steps
1. **Failing test.** In `sources/en/asurascans/asurascans.test.mjs`, add a test `details reads a series wrapped in data`. Its handler answers `https://api.asurascans.com/api/series/the-roguish-guard-in-a-medieval-fantasy-7ba78ec7` with `{ data: { recommended_series: [], series: { slug: "the-roguish-guard-in-a-medieval-fantasy", title: "The Roguish Guard in a Medieval Fantasy", description: "<p>A guard.</p>", cover: "https://cdn.asurascans.com/asura-images/covers/roguish.webp", status: "ongoing", type: "manhwa", author: "A", artist: "B", genres: [{ id: 1, name: "Action", slug: "action" }] } } }`. Assert that `details("/comics/the-roguish-guard-in-a-medieval-fantasy-7ba78ec7")` deep-equals `{ title: "The Roguish Guard in a Medieval Fantasy", cover: "https://cdn.asurascans.com/asura-images/covers/roguish.webp", author: "A", artist: "B", description: "A guard.", genres: ["Manhwa", "Action"], status: "ongoing" }`, and that no call starts with `https://asurascans.com` (use the existing `assertNoSiteCalls` helper in that file). Add a second test, `details throws a clear error when the series is missing`, whose handler returns `{ data: { recommended_series: [] } }` and asserts the call rejects with `/Asura series data not found/`. Run `node --test sources/en/asurascans/asurascans.test.mjs`: both new tests must fail.
2. **source.js.** Replace the first line of `details` with the three lines in Interfaces. Change nothing else.
3. **meta.json.** `"version": "1.1.0"` → `"version": "1.1.1"`. Nothing else.
4. Run the Done-when commands.

## Done when
- [x] `node --test sources/en/asurascans/asurascans.test.mjs` passes (8 tests).
- [x] `npm test` passes with 0 failures (281 before this ticket; 283 after).
- [x] `npm run build` exits 0, and `out/index.json` lists `en.asurascans` with `"version": "1.1.1"`.
- [x] `node scripts/check.mjs --dir out --only en.asurascans` prints `OK` for en.asurascans.
- [x] Type-check: n/a (no type-checker in this repo).

## User checks
- After the update reaches the phone, open "The Roguish Guard in a Medieval Fantasy" in Asura Scans: details and chapters load.

## Do not
- Add dependencies.
- Touch files not listed above.
- Change `chapters`, `pages`, stored URL formats or the other details fields.
- Commit, push or switch branches.

## Context
- Verified (live API survey, 2026-11-22, 40 series): `GET /api/series/<slug>` returns `{ recommended_series, series }` for most series, but `{ data: { recommended_series, series } }` for about 1 in 4 hashed slugs (10 of 40; plain slugs 1 of 40). Example: `the-roguish-guard-in-a-medieval-fantasy-7ba78ec7` is wrapped. Repeat calls for one slug gave the same shape.
- Verified: chapter lists (`/chapters`) were `{ data: [...] }` for 40 of 40, and chapter pages (`/chapters/<n>`) were `{ data: { chapter } }` for 20 of 20, so `chapters` and `pages` need no change.
- User report (2026-11-22): some Asura series fail with "undefined is not an object (evaluating 'd.description')", others work.
