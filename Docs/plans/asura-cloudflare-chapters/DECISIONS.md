# Decisions: asura-cloudflare-chapters

## Request
also a bug, in asurascans, (you can refer to the extension repo) that it fails to list chapters because of ccloudflair, it tells us to open in browser and click done when loaded, we did that, but ahoge still cant open it... the manga lists are there, the chapters are not,

## Settled
- Fact (Verified, ahoge-extension sources/en/asurascans/source.js): listing and search use `https://api.asurascans.com/api/series`. `details`, `chapters` and `pages` scrape `https://asurascans.com` pages and read their Astro island props.
- Fact (Verified, curl from this PC on 2026-11-22 with Ahoge's iPhone UA): `asurascans.com/` returns 200, `asurascans.com/comics/...` and a chapter page return 403 with `cf-mitigated: challenge`. `api.asurascans.com` returns 200 with no challenge. The image CDN `cdn.asurascans.com` returns 200.
- Fact (Verified, curl on 2026-11-22): the API has `GET /api/series/<slug>` (`series` object with title, description, cover, status, type, author, artist, genres), `GET /api/series/<slug>/chapters` (all chapters in one `data` array, no paging; each has number, slug, is_premium, early_access_until, published_at, created_at) and `GET /api/series/<slug>/chapters/<number>` (`chapter.pages[]` with url, width, height; plus is_locked, access_gate, unlock_time). All three accept both the plain slug and the hashed `public_url` slug (e.g. `overgeared-7ba78ec7`), so manga already in the library keep working.
- Fact (Verified, ahoge Services/SourceManager.swift:21-37, Features/Shared/WebViewSheet.swift, SourceRuntime/HTTP/HTTPTransport.swift): Done copies every WKWebView cookie into HTTPCookieStorage.shared and into the jar of each running source. A newly created source seeds its jar from the stored cookies for its baseUrl. URLSession itself sends and stores no cookies. The web view uses the same User-Agent as sources.
- Fact (Unknown): why the cleared session still fails after Done. Candidates: the clearance cookie is bound to more than the UA (TLS or header fingerprint), Done was tapped before `cf_clearance` was set, or the cookie is not sent. Finding out needs a logged run on the phone.
- Fact (Verified, ahoge-extension README.md): sources reach the phone through `index.json` on the extension repo's `repo` branch on GitHub. `meta.json` version must be bumped when `source.js` changes. `npm test`, `npm run build` and `node scripts/check.mjs --only <id>` are the repo's checks.
- Fact (Verified, ahoge Extensions/RepoClient.swift:30, project.yml:65-66): Ahoge accepts `http://` repository URLs and allows arbitrary loads, so a build served from this PC over Wi-Fi can be added as a repository.
- Fact (Verified, ahoge Library/ChapterMerge.swift:23-29): a refreshed chapter list is matched to stored chapters by `url`, so read marks, progress and downloads carry over only when chapter URLs stay the same.

- Q1 Fix approach: switch Asura details, chapters and pages to the JSON API now (extension-only change); the app's Cloudflare Done handoff failing is a separate bug for later. (rejected: fixing only the handoff; doing both in this feature)
- Q2 Locked chapters: keep leaving out premium and early-access chapters, using the API's is_premium and early_access_until. (rejected: showing them)
- Q3 Getting it on the phone: serve the extension build from this PC over Wi-Fi and add it in Ahoge as an http:// repository; push to the extension repo's repo branch only after the user confirms it works. (rejected: pushing straight away)
- Q4 How it is confirmed: npm test with saved API responses as fixtures, plus node scripts/check.mjs --only en.asurascans against the live site, plus the user opening one series and one chapter on the phone. (rejected: none offered)

- Q5 Keep stored URLs unchanged: manga URLs stay `/comics/<slug-hash>` and chapter URLs stay `/comics/<slug>/chapter/<n>`; the new code reads the slug and number back out of them to call the API. (rejected: new URL formats)
- Q6 Remove the page scraping: the HTML scraping is deleted, with no fallback to the site pages. (rejected: keeping it as a fallback)

- Test seams (spec, agreed): (1) `loadSource(script, { fetchImpl })` from runtime/host.mjs, used by a new sources/en/asurascans/asurascans.test.mjs in the pattern of sources/en/mangadex/mangadex.test.mjs; (2) `node scripts/check.mjs --only en.asurascans` against the live site. No app-side seam: no Swift change.
- Q7 Version bump: meta.json goes from 1.0.0 to 1.1.0. (rejected: 2.0.0)
- Q8 Error messages: pages keeps "This chapter is premium on Asura Scans" (API marks the chapter locked or returns no pages) and "This chapter uses scrambled images, which Ahoge can't show yet" (a page comes back as tiles). (rejected: dropping the tiles check)
- Q9 Chapter date: stays `created_at`. (rejected: published_at)
- Q10 Details output: same fields as today: title, cover, author, artist, description as plain text, genres with the type (Manhwa/Manhua/Manga) first, status mapped the same way (dropped/axed → cancelled). (rejected: none offered)
- Q11 Test data: short excerpts of the real API responses captured on 2026-11-22, inline in the test file like the MangaDex test. (rejected: separate fixture files)
- Q12 Out of scope: the app's Cloudflare Done handoff bug (deferred), showing premium or early-access chapters (refused), pushing to the repo branch before the user confirms on the phone (deferred until then), per-source history (separate feature source-history), any change to Ahoge's Swift code. Nothing else.
- Chapter names (spec self-check, approved with the PRD): stay `Chapter <n>` plus ` - <title>` when there is one, as today. (rejected: none offered)

- Fact (Verified, keiyoushi extensions-source src/en/asurascans AsuraScans.kt, read 2026-11-22): upstream still scrapes details and chapters from the site and only uses the API for listing and premium pages. It treats the `-xxxxxxxx` suffix on slugs as a random part (`URL_RANDOM_PART = -[a-z0-9]{8}$`) that can change.
- Fact (Verified, curl 2026-11-22): the API ignores that suffix: `series/overgeared-00000000/chapters`, `series/overgeared-7ba78ec7/chapters` and `series/overgeared/chapters` all return 200. So the slug segment of any stored URL can be passed to the API as it is.
- Fact (Verified, ahoge-extension source.js:108-127): today's chapter URLs use the slug from the series page's canonical link, so they look like `/comics/<slug-hash>/chapter/<n>`. The new code takes the slug segment from the stored manga URL instead. (Inferred: these match unless the suffix changed between adding the manga and refreshing it.)
- Fact (Verified, curl 2026-11-22): the series object has `cover` (not coverUrl), and `genres` is `[{id, name, slug}]`. Chapter list items have `number` (a number), optional `title`, `is_premium`, `early_access_until` and `created_at`, and no `is_locked`. The chapter endpoint's `data` has `is_locked`, `access_gate`, `unlock_time` and `chapter.pages[{url, width, height}]`.
- Fact (Verified, ahoge Extensions/ExtensionStore.swift:36-53, 113-145): repositories are listed in the order they were added, and the first one wins for each source id. Removing a repository keeps its installed sources unless "uninstall" is chosen, and a source whose sha256 differs shows as "update available". So to test the local build: remove the default repository (keeping its sources), add the local one, update Asura, and add the default repository back afterwards.
- Fact (Verified, ahoge-extension .gitignore, README.md, `npm test` on 2026-11-22): `out/` is not committed. `npm run build` writes `out/index.json` with relative `script` and `icon` paths, which Ahoge resolves against the index URL (RepoClient.swift:25). Baseline: 250 tests, all pass.
- Fact (Verified, this PC): Python 3.13 is installed, so `python -m http.server` can serve `out/` with no new dependency. The PC's Wi-Fi LAN address was 192.168.100.113 on 2026-11-22.
- Fact (Verified, curl 2026-11-22): `chapters/<n>` accepts decimal numbers: `series/murim-login/chapters/206.5` returns 200 with 4 pages.
- Fact (Verified, curl 2026-11-22): a locked chapter returns HTTP 200 from `chapters/<n>` with `is_locked: true`, `unlock_time` set and `chapter.pages` empty (`series/the-hero-returns/chapters/180`).
- Fact (Verified, keiyoushi AsuraScans Dto.kt `PageDto`, read 2026-11-22): scrambled pages from this API carry `tiles`, `tile_cols` and `tile_rows`.

- Fact (Verified, live API 2026-11-22): for 12 of 40 popular/latest series, every chapter's `created_at` and `published_at` fall on 2026-11-22 (or 16 and 22 Nov), e.g. Eleceed (412 chapters), The Roguish Guard (57). The chapter endpoint has the same dates and no other date field; the series' own `created_at` is 2026-11-14. Other series (Overgeared, Damn Reincarnation) have real past dates. So Asura's API has no real release date for those series.
- Fact (Verified, ahoge Library/ChapterMerge.swift:32): a refresh replaces each stored chapter date with the fetched one, so dates saved earlier are overwritten too.
- Fact (Verified): the series detail response can be wrapped in `data` for plain slugs too, not only hashed ones (seen for the-roguish-guard-in-a-medieval-fantasy on 2026-11-22). Ticket 02 handles both.

- Q13 Chapter dates when Asura has none: when every chapter of a series has a `created_at` on the same UTC day and there are more than a few chapters (5 or more), `chapters` returns `date: null` for all of them. Other series keep their dates. (rejected: leaving "today" as Asura reports it)

## Open
