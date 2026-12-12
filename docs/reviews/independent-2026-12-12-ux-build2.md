# Independent review: UX build 2 (report widget, report frame, font route), 2026-12-12

Role 2 of CLAUDE.md, run as a **fresh subagent** (not self-review), briefed with CLAUDE.md and
the diff of build 2 against `4d978b0` only, and told to break the sandbox, the CSP and the font
route. It edited no repository file. Its verdict: **no blocker in the sandbox, the CSP or the
font route; rejected on one major and several minors.** What follows is its findings and what
was done with each, then the attacks it tried that did not work.

## Findings and resolution

| # | Severity | Finding | Resolution |
|---|---|---|---|
| 1 | major | On a cold font cache Chart.js paints the canvas in the fallback face and never redraws: the chart stays system-ui while the text around it is Noto Sans. Measured with the font route delayed 1.5 s; canvas pixel hashes differed between identical runs | **Fixed.** `chart_boot.js` redraws (`chart.update('none')`) once `document.fonts.load` resolves for the screen family; readiness released after 3 s at most. Verified: canvas with fonts delayed 1.5 s is now pixel-identical to a warm-cache render (`docs/ux-review-2026-11/build/2-widget/verify-fixes.txt`) |
| 2 | minor (security) | `request.base_url` follows `X-Forwarded-Host` / `X-Forwarded-Proto` from any client (Rack 3.2.9, no `config.hosts`), so a forged header put an attacker's host into `font-src` AND into the `@font-face` URLs: hostile glyphs could falsify figures. Reachable only through a poisoned shared cache (the page is `private`) | **Fixed.** `@font-face` `src` is now a path, resolved by the srcdoc document against the page's real origin; the request origin reaches the policy only, where a forged one can only make the fonts fail. Comment corrected. Functional test with a forged `X-Forwarded-Host` |
| 3 | minor | A bracketed IPv6 literal was accepted, but CSP has no syntax for it: Chrome ignores the source and blocks the font, a console error per reader | **Fixed.** IPv6 alternative removed from `FONT_ORIGIN`; the spec now asserts no font source |
| 4 | minor | "Can carry nothing out" was false: a `/`-terminated CSP source matches subpaths and any query, so template JavaScript can put data into this host's access log (and proxy logs) via `new FontFace(..., url(<dir>/x?<data>))`. Before, the frame had no egress at all | **Stated as an accepted residual** in the `FONT_PATH` comment: it reaches log readers, not the author, and the author already holds a code-execution privilege (INV-9). It is the cost of decision 2c's `font-src` |
| 5 | minor | `test_the_file_sent_is_built_from_the_list_not_the_parameter` compared equal strings and could not tell "from the list" from "from a checked parameter" | **Renamed** to what it proves; the parameter bound is the integration test's near-miss and traversal 404s |
| 6 | nit | `report_settings.js.erb` read `User.current` ambiently (INV-1) | **Fixed.** The controller sets `@actor` once and the view passes it |
| 7 | nit | Two clicks before the first XHR returned: the second answer hid the form the first inserted. A 403/404 did nothing visible | **Fixed.** One request at a time per toggle (`ajax:beforeSend` guard); an error reloads the page. Verified with the request delayed 1 s (`verify-fixes.txt`). A browser double click whose second click lands after the first answer is a legitimate second toggle, as with core's own toggle |
| 8 | nit | Two `.contextual` divs in one `.mypage-box` for editors | **Kept**: core's my-page does the same (the block partial's own `.contextual` next to the handle/close one) |
| 9 | nit | `report_settings` needs `manage_reporter_project_page` but not `view_reporter_project_page` | **Kept**, recorded: consistent with `update_page`/`add_block`, and the lists are actor-scoped |
| 10 | nit | The falsifier comparison could not be reproduced: the script was not committed, and the "family removed" file still showed Noto | **Fixed.** `falsify-in-frame.mjs` committed; each line records `chart_family`. Re-measured: at 640 px the plot area is identical with both faces; the 2.10% left edge (over the 2% tolerance) is pre-existing |

## Attacks that did not work (the reviewer's evidence)

- **The font route never redirected**, live, no `Location` in any case: 200 for a trailing slash,
  `?x=1`, `//` in either position, a `%4E`-encoded name; 404 for `.json`, the directory with and
  without slash, `..%2F..%2Fconfig%2Fdatabase.yml`, `%2F` suffix, `;x`, an upper-case path, `%00`.
  HEAD 200; OPTIONS, POST, PUT, DELETE, PATCH 404.
- `Access-Control-Allow-Origin: *` only on the font 200s, never on their 404s. With a logged-in
  cookie: no `Set-Cookie`, response public-cacheable. `ActionController::Base` with
  `default_protect_from_forgery`: GETs are verified, and `font/woff2` is not a JavaScript type.
- **No CSP syntax injection through the Host header** (Rails 8.1 / Rack 3.2.9): `;`, space,
  userinfo, a leading-hyphen label, a trailing dot, an underscore, an IPv6 zone id are all
  refused; a quoted `Forwarded: host=` is ignored by Rack. `policy()` re-validates; `srcdoc` is
  escaped by `content_tag`; the source alphabet has no quote.
- **`report_settings` authorization**, live: manager XHR 200; viewer, reporter, outsider 403;
  anonymous 401; a non-XHR JS request 422 (Rails' cross-origin JS protection); injected,
  off-tab and non-report blocks 404; the spent-time block without `view_time_entries` 404.
- **The PDF is unchanged (2d)**: `ReportRun#pdf_document` uses the print stylesheet; the
  emitter omits `family` when printing; `bind_charts(output: :pdf)` unchanged; no other print
  caller of `ReportFrame`.

## Not verified

Redirect behaviour under `force_ssl`, nginx `X-Accel-Redirect`, or a proxy that normalises
`%2F` (no such deployment here); CSP behaviour in Firefox and Safari (only Chrome measured).
