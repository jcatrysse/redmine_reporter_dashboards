# Build A: links out of the report frame

Jan's decisions of 2026-12-12 after the template review: a link bridge instead of sandbox
tokens (A1), dialog and refresh messages plus a rate-bounded height (A2), and the `query` and
`site` drops (A3). Synthetic data only: `../../ux-review-2026-11/mockup/seed.rb` plus
`seed-links.rb` (one template "Links demo", one dashboard tab "Links").

Upstream **Redmine 7.0-stable**, production mode, PostgreSQL, Chromium 158 (Playwright),
1440 wide, deviceScaleFactor 2, element shots after scrolling into view (a full-page shot
leaves an `srcdoc` frame blank). No CSS injected and no CSP bypass. Only Redmine 7.0 and only
Chromium were run.

    ./.codex/start_server.sh
    (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/ux-review-2026-11/mockup/seed.rb)
    (cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/template-support-2026-12/a-links/seed-links.rb)
    node docs/template-support-2026-12/a-links/capture.mjs before   # on 67ad48d
    node docs/template-support-2026-12/a-links/capture.mjs after    # on this build

`console-before.txt` and `console-after.txt` are the browser's own log of each run: every
navigation of the page and of the frame, every new tab, and every console line.

| Shot | What it proves |
|---|---|
| `widget-{before,after}.png` | the "Links" widget as the manager sees it: a drill chart, a table of drill links, a new-tab link, a `mailto:`, an outside link, a fragment link, a dialog button and a refresh button. After: the line "Built on the query UX open issues (1 filter) on Redmine" comes from the new `query` and `site` drops |
| `table-link-click-before.png` | before: clicking "In Progress" in the table loaded the issue list INSIDE the small frame, as a signed-out user (the header says "Sign in", because the opaque origin carries no cookie) |
| `table-link-target-after.png` | after: the same click opens the issue list in the page, signed in, filtered to that status (`console-after.txt`: `navigated TOP .../issues?...status_id...`) |
| `chart-drill-click-before.png` | before: clicking a bar did nothing (`console-before.txt`: "Blocked opening ... in a new window because the request was made in a sandboxed frame whose 'allow-popups' permission is not set") |
| `chart-drill-target-after.png` | after: the same click opens a new tab on the bar's issue list |
| `dialog-after.png` | after: "Open the first issue in a dialog" opens the issue in Redmine's own modal, without its menus; Escape closes it and the report receives `rrdDialogClosed` (the report then shows "Dialog closed.", recorded in `console-after.txt` as `[frame state] Dialog closed.`) |
| `refused-after.png` | after: "An outside site" is refused, with a yellow line under the report naming the SITE it leads to (never the report's own text), and a console line naming the reason (`another site (https://www.example.org)`) |

The refresh button is exercised by the same run (`console-after.txt`: the frame reloads
`about:srcdoc`, the page stays on the tab) and by the system test, which proves the data is
fetched anew. The dialog's page is loaded once (`console-after.txt`: one `/issues/2`).

The "after" shots were taken after the independent review's fixes
(`docs/reviews/independent-2026-12-12-ts-a.md`): links, dialogs and refreshes need the reader
to be working in the report (focus plus a recent click or key press).

## What was not verified

- **Firefox and Safari were not run.** The bridge uses `postMessage`, `URL`,
  `navigator.userActivation` (where absent, only the focus half of the click requirement
  applies) and core's jQuery UI dialog. Whether a click inside a
  sandboxed frame activates the parent so that `window.open` succeeds (Chromium: yes,
  measured) is unverified on both; where it does not, a new-tab link falls back to the same
  tab.
- **`mailto:`** is asserted in the node spec (the page's location is set to the URL); a
  headless browser has no mail program, so the hand-off itself was not observed.
- **A sub-URI install** (`/redmine`) was not run in a browser; the rule is covered by the
  node spec and the root attribute by the unit tests.
