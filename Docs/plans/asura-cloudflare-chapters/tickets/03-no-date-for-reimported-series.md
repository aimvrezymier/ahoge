# 03 — No chapter dates for series Asura re-imported on one day

- **Status:** done
- **Blocked by:** 02
- **Change type:** logic
- **Model:** haiku

## Goal
For a series where Asura dates every chapter on the same day, the chapter list shows no date instead of the same "today" on every chapter. Series with real dates keep them.

## Repository
All code is in `C:\Users\keean\Desktop\QuackyDev\projects\ahoge-extension`, on branch `yaaw/asura-cloudflare-chapters`, which the orchestrator has already created from `main`. Do not commit, push or switch branches.

## Files
- modify: `sources/en/asurascans/source.js`
- modify: `sources/en/asurascans/meta.json`
- modify: `sources/en/asurascans/asurascans.test.mjs`

## Interfaces
```js
// source.js, existing (keep the signature and every other field):
async chapters(url) -> Promise<{ url, name, number, date, scanlator: null }[]>
// today: date: c.created_at ? parseDate(c.created_at) : null

// New rule, decided before mapping, over the full `list` from the API (before the isLocked filter):
// const days = new Set(list.map((c) => String(c.created_at || "").slice(0, 10)));
// const fakeDates = list.length >= 5 && days.size === 1;
// then: date: !fakeDates && c.created_at ? parseDate(c.created_at) : null
```

## Steps
1. **Failing tests** in `sources/en/asurascans/asurascans.test.mjs`, reusing the existing `makeSource` helper:
   - `chapters gives no dates when every chapter is dated the same day`: 5 chapters numbered 1–5, all `is_premium: false`, `early_access_until: null`, with `created_at` values `"2026-11-22T02:01:17.206751Z"`, `"2026-11-22T02:01:30Z"`, `"2026-11-22T02:02:06.707586Z"`, `"2026-11-22T02:02:40Z"`, `"2026-11-22T02:03:07.808277Z"`. Assert all 5 results have `date === null`, and the URLs and names are unchanged (`/comics/<slug>/chapter/<n>`, `Chapter <n>`).
   - `chapters keeps dates when they span more than one day`: the same 5 chapters, but chapter 1 has `created_at: "2022-08-21T16:47:06Z"`. Assert chapter 1's `date === Date.parse("2022-08-21T16:47:06Z")` and chapter 5's `date === Date.parse("2026-11-22T02:03:07.808277Z")`.
   - `chapters keeps dates for a series with fewer than 5 chapters`: 4 chapters all on 2026-11-22; assert each `date` is the parsed timestamp, not null.

   Run `node --test sources/en/asurascans/asurascans.test.mjs`: the first new test must fail; the existing tests must still pass.
2. **source.js.** In `chapters`, compute `fakeDates` from the full `list` as in Interfaces, and use it in the `date` line. Change nothing else.
3. **meta.json.** `"version": "1.1.1"` → `"version": "1.1.2"`. Nothing else.
4. Run the Done-when commands.

## Done when
- [x] `node --test sources/en/asurascans/asurascans.test.mjs` passes (11 tests).
- [x] `npm test` passes with 0 failures (283 before this ticket; 286 after).
- [x] `npm run build` exits 0, and `out/index.json` lists `en.asurascans` with `"version": "1.1.2"`.
- [x] `node scripts/check.mjs --dir out --only en.asurascans` prints `OK` for en.asurascans.
- [x] Type-check: n/a (no type-checker in this repo).

## User checks
- After the update reaches the phone, refresh Eleceed or The Roguish Guard in Asura Scans: chapters show no date. Overgeared or Damn Reincarnation still show their real dates.

## Do not
- Add dependencies.
- Touch files not listed above.
- Change `details`, `pages`, chapter URLs, names, numbers or the locked-chapter filter.
- Commit, push or switch branches.

## Context
- Q13 (DECISIONS.md, 2026-11-22): when every chapter of a series has a `created_at` on the same UTC day and there are 5 or more chapters, `chapters` returns `date: null` for all of them. Other series keep their dates. (rejected: leaving "today" as Asura reports it)
- Verified (live API, 2026-11-22): 12 of 40 series have every chapter dated 2026-11-22 (or 16 and 22 Nov), e.g. Eleceed (412 chapters) and The Roguish Guard (57); `published_at` is the same, and no other date field exists. Overgeared and Damn Reincarnation have real dates going back to 2022–2025.
