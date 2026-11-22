# Plan: asura-cloudflare-chapters

Asura Scans' site pages now sit behind a Cloudflare challenge, while its JSON API does not. One ticket moves the source's `details`, `chapters` and `pages` onto `api.asurascans.com`, keeps the stored manga and chapter URLs unchanged so library data carries over, deletes the HTML scraping, and bumps the source to 1.1.0. All code is in the extension repository (`ahoge-extension`) on branch `yaaw/asura-cloudflare-chapters`. Nothing is pushed until the user confirms on the phone from a local Wi-Fi repository.

| # | Ticket | Slice (what works after it) | Blocked by | Type | Model |
|---|---|---|---|---|---|
| 01 | Asura details, chapters and pages from the API | Asura series open with their chapters, and chapters open with their pages, with no Cloudflare check; tested with saved API excerpts and the live check | none | logic | haiku |

## Requirement coverage
- R1–R10 → 01 (code and `npm test`)
- R11 → 01 Done when (`npm run build`, `node scripts/check.mjs --dir out --only en.asurascans`)
- R12 → 01 User checks
- R13 → 01 Do not

## New dependencies
None.

## Dependency order
01.
