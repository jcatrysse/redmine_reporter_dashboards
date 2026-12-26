# frozen_string_literal: true

require_relative 'report_document'

module RedmineReporterDashboards
  # The sandboxed frame a rendered report is displayed in — ONE construction site.
  #
  # --- WHY THIS IS A MODULE AND NOT (ONLY) A HELPER ---
  #
  # It used to live entirely in `ReporterDashboards::TemplatesHelper`, which is correct for
  # the template editor and unreachable from anywhere else: Redmine sets
  # `include_all_helpers = false` (`config/application.rb:73`), so a controller sees its
  # OWN helper and nothing more, and `MyController` declares five core helpers and none of
  # ours. A my-page widget therefore cannot call `reporter_report_frame`, and neither can a
  # partial it renders, because a partial runs in the CALLING controller's view context.
  #
  # Two ways out of that. Declaring our helper onto `MyController` is one line and a normal
  # Redmine technique — and it patches a core controller for what is presentation plumbing,
  # with no precedent for such a patch in this plugin. The other is this: move the markup
  # somewhere both surfaces can reach.
  #
  # **The objection to moving it was that the CSP and the body must not be separable, and
  # `templates_helper.rb:289` says so in as many words.** That objection is answered by
  # construction rather than by a comment: this module is the ONLY place that assembles the
  # document or names the sandbox, and `TemplatesHelper` now DELEGATES here. There is one
  # copy used twice, not two copies that can drift — which is the property the original
  # comment was protecting, kept while making it reachable.
  #
  # No `html_safe` anywhere in this file (INV-9), and since T-27 that is ENFORCED rather
  # than merely true: `script/gates/no_html_safe.sh` fails on `html_safe` applied to a
  # value anywhere under `app/` or `lib/`, and runs in CI's `gates` job. This comment used
  # to cite that gate while it did not exist, which a review correctly called out as
  # reading like coverage that was not there. The
  # frame is
  # built with `content_tag`, whose `srcdoc:` value is escaped as an attribute by Rails, and
  # the document string is deliberately NOT marked safe: it is attribute DATA, not markup
  # the page parses. The frame's own document is parsed by the browser inside an opaque
  # origin under the policy below, which is the whole mechanism.
  module ReportFrame
    # THE OPAQUE-ORIGIN SANDBOX — `technical-spec.md` §4, and INV-9's third mechanism.
    #
    # NO `allow-same-origin`. That one token is the difference between a sandbox and a
    # decoration: with it, template JavaScript reads the viewer's session cookie and calls
    # the API as them. It is written here once, next to the reason.
    SANDBOX = 'allow-scripts'

    # `default-src 'none'` with deliberate holes, and no `connect-src`, so no FETCH in a
    # report can call home. A NAVIGATION of the frame itself is not a fetch and CSP does not
    # govern it: a template can set `location` to an outside address with data in the query
    # string, and the sandbox (`allow-scripts` alone) permits a frame to navigate itself.
    # That is older than the link bridge and was measured by build A's independent review
    # (2026-12-12). This line used to say "nothing in a report can call home".
    #
    # DECIDED 2026-12-12 (Jan): accepted as residual risk FOR TEMPLATE AUTHORS, who already run
    # code as the application (INV-9), and NOT for ticket data: every `{{ }}` is now escaped by
    # default (`Liquid::OutputEscaping`), which closes the measured path where a subject with an
    # `onerror` handler did exactly this navigation in every viewer's frame. No navigation guard:
    # it cannot stop the first request. Written down for administrators in
    # `docs/admin-guide.md`, "Two permissions that deserve a second look".
    #
    # --- `data:` ON SCRIPT AND STYLE, AND THIS POLICY REFUSED ITS OWN ASSET BINDING
    #     WITHOUT IT (T-41, §Findings M-2, MEASURED 2026-09-16) ---
    #
    # `Assets::Resolver` embeds every subresource a report references. It has two ways to
    # do that: RESTRUCTURE the element — `<script src=…>` becomes `<script>…</script>` —
    # or, when it cannot, rewrite the attribute to a `data:` URI. It cannot restructure a
    # file above `inline_max_bytes`, and Mermaid is 3.5 MB, so every `{% mermaid %}`
    # document reached this frame carrying
    # `<script src="data:text/javascript;base64,…">` — which `script-src 'unsafe-inline'`
    # does not permit. The browser refused the plugin's own vendored library and the
    # reader saw the diagram's SOURCE as text, while the same document rendered correctly
    # as a PDF, where no CSP is involved. The srcdoc was 4.7 MB of refused script.
    #
    # So this is not a widening of what a template may do; it is this policy agreeing with
    # the binding that feeds it. The author's privilege is unchanged, and saying why is the
    # point of this paragraph: `'unsafe-inline'` is ALREADY here, because INV-9 makes
    # template authoring a code-execution privilege by design, and the frame is an opaque
    # origin with no `allow-same-origin`, so script that runs here cannot reach the
    # viewer's session whatever URL it arrived under. `data:` adds a second spelling of a
    # capability an author already has — it does not add the capability.
    #
    # `style-src` gets it for the identical reason: a stylesheet above the threshold is
    # rewritten the same way, and a refused stylesheet is a report that silently loses its
    # layout.
    #
    # What is still absent is what matters: no `'self'` and no host source anywhere, and no
    # `connect-src`, so `default-src 'none'` still denies every fetch this policy does not
    # name. An opaque origin's `'self'` is nothing, and a host source would let a template
    # pull code from anywhere that host serves — which IS a widening, and is not needed,
    # because the binding has already embedded everything the document uses.
    #
    # An earlier version of this paragraph said *"no `default-src`"*, which is the opposite
    # of the line below it, and an independent review was right to call it the worst kind of
    # comment: a false statement about a security-bearing directive is what the next reader
    # checks instead of the policy.
    #
    # --- `worker-src 'none'; child-src 'none'`, AND THE REVIEW FOUND THE REASON ---
    #
    # `data:` on `script-src` does add one capability that `'unsafe-inline'` does not, and
    # it is not the main thread: CSP 3's fallback chain for a worker is
    # `worker-src → child-src → script-src`, so with neither of the first two present,
    # `new Worker('data:text/javascript,…')` became permitted where `default-src 'none'`
    # had denied it. The delta is background CPU rather than disclosure — a worker inherits
    # the sandbox and this policy, so it has no network either — but "it does not add the
    # capability" was very slightly wrong, and the honest fix is to stop the chain rather
    # than to reword the claim. Both are named because `child-src` is what an engine
    # implementing CSP 2 reads, and this document is parsed by whatever draws it.
    #
    # This is delivered as a `<meta>` rather than a response header, which is a deviation
    # from §4's wording and is reported rather than absorbed (CLAUDE.md §11.3): the
    # security property is the one §4 asks for; the delivery differs because one mechanism
    # has to serve both a saved report and an unsaved preview, and a second mechanism for
    # the second case is the "two ways of doing one thing" §6 forbids.
    CONTENT_SECURITY_POLICY =
      "default-src 'none'; img-src data:; style-src 'unsafe-inline' data:; " \
      "script-src 'unsafe-inline' data:; worker-src 'none'; child-src 'none'"

    # A TRUSTED template's document (Jan, 2026-12-18; `Trust`). The frame has the reader's
    # origin, and this policy lets the DOCUMENT'S OWN requests, frames, form posts and images
    # reach this Redmine ('self', and the origin by name for Firefox) and no other host.
    # Scripts and stylesheets stay inline, exactly as for every other report: an external
    # library still reaches the document only through the asset policy, which inlines it.
    # This policy is not a boundary for a trusted document: being same-origin, it can script
    # the page around it, which this policy does not govern (see `Trust::SANDBOX`).
    TRUSTED_CONTENT_SECURITY_POLICY =
      "default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline' data:; " \
      "script-src 'unsafe-inline' data:; connect-src 'self'; frame-src 'self'; " \
      "child-src 'self'; form-action 'self'; worker-src 'none'"

    # --- `font-src`, PER REQUEST, AND ONLY FOR ONE DIRECTORY — UX decision 2c ------------
    #
    # Jan, 2026-12-12: the report on screen is set in Redmine's own Noto Sans. The constant
    # above stays exactly as it was and is still the whole policy whenever there is no
    # request to build from (a DB-less caller, a document built outside a page). With a
    # request, ONE directive is appended:
    #
    #     font-src <request.base_url><request.script_name>/reporter_dashboards/fonts/
    #
    # What that does and does not open, each point tested in `spec/report_frame_spec.rb`:
    #
    #   * ONE DIRECTORY. A source with a path ending in `/` matches that directory (and,
    #     per CSP, anything below it, with any query string). `ReporterDashboards::FontsController`
    #     serves four fixed files there and answers 404 to everything else, and NEVER
    #     redirects — CSP ignores the path after a redirect, so a redirect would quietly widen
    #     this to the whole host.
    #   * FONTS ONLY. No `'self'` (an opaque origin's self is nothing), no `connect-src`, no
    #     `default-src` change: a template still cannot fetch, post or load script or images.
    #     A font request is a CORS GET with `Origin: null` and no cookies, to a handler that
    #     reads no session.
    #   * ONE RESIDUAL, ACCEPTED AND STATED RATHER THAN DENIED (independent review of build
    #     2): before this the frame had no network egress at all. Now template JavaScript can
    #     ask for `<dir>/x?<anything>` through `new FontFace(...)`, which puts that string in
    #     this host's access log and in any proxy log in front of it. It reaches whoever
    #     reads those logs, not the template's author, and the author already holds a
    #     code-execution privilege on this server (INV-9). Jan's decision 2c accepts a
    #     `font-src`; this is its cost.
    #   * THE ORIGIN COMES FROM THE REQUEST, NOT `Setting.host_name`, which can disagree with
    #     the real host behind a proxy — and then every font would be refused. The request's
    #     origin is the CLIENT's word, though: Rack takes `Host`, `X-Forwarded-Host` and
    #     `X-Forwarded-Proto` from anybody. So it is used in ONE place, the policy, and only
    #     after validation (a value that is not a plain `http(s)://name[:port]`, or a script
    #     name that is not a plain path, gives no `font-src` at all). The `@font-face` rules
    #     do NOT carry it: their `src` is a PATH, which a `srcdoc` document resolves against
    #     the page it is really on. A forged origin can therefore only make the policy name
    #     a host the fonts are not fetched from — the browser refuses them and the text falls
    #     back. Fail closed: it can never point the frame at another host's font file.

    # The sandbox is untouched: still `allow-scripts` alone, still no `allow-same-origin`.
    FONT_PATH = '/reporter_dashboards/fonts'

    # The files `FontsController` serves, with the `@font-face` each one answers. The
    # controller's fixed list IS this hash's keys, so the CSS here can never name a file the
    # route refuses.
    FONT_FACES = {
      'NotoSans-Regular.woff2' => [400, 'normal'],
      'NotoSans-Bold.woff2' => [700, 'normal'],
      'NotoSans-Italic.woff2' => [400, 'italic'],
      'NotoSans-BoldItalic.woff2' => [700, 'italic']
    }.freeze

    # `scheme://name[:port]`, a DNS name or an IPv4 address, nothing else: no whitespace, no
    # `;`, no quote, no path. Each of those would let a forged Host header write a second
    # directive or a second source into the policy. NO IPv6 LITERAL: CSP's host-source
    # grammar has no brackets, and Chrome ignores such a source and then blocks the font
    # (measured by the independent review of build 2), so an IPv6-literal install gets no
    # `font-src` and no `@font-face` rather than a console error per reader.
    FONT_ORIGIN = %r{\Ahttps?://[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*(?::[0-9]{1,5})?\z}.freeze

    # Redmine under a sub-URI (`/redmine`), or nothing. A `.` or `..` segment is refused: the
    # browser would normalise it away and the directory named would not be the one checked.
    FONT_SCRIPT_NAME = %r{\A(?:/(?!\.{1,2}(?:/|\z))[A-Za-z0-9._~-]+)*\z}.freeze

    # THE TWO SURFACES, SAID ONCE — T-38.
    #
    # These used to be string literals at three call sites (the helper's default and two
    # widget partials), which is the shape HANDOVER §1 records as "when you find the same
    # regexp in three files, the fourth copy is the bug". Only the HEIGHT differs between
    # them; every security token is on the element and comes from here.
    #
    # --- `box` IS NOT IN EITHER OF THEM, AND THE FIRST VERSION PUT IT IN ONE -------------
    #
    # `chrome_no_design_tokens.sh` took the frame's own `border` and `background` away, so
    # something else has to draw its edge, and Redmine's `box` is the native answer (§9b:
    # "adopts Redmine's own markup, classes and icon set per version" — it has carried a
    # padded, bordered container since 1.x, painted from `--oc-gray-*` on 7.0 and from hex
    # on the older branches). The first version put `box` ON THE IFRAME, and an independent
    # review rejected it with two reasons, both right:
    #
    #   * `templates/preview.html.erb:66` ALREADY wraps the frame in `<div class="box">`, so
    #     the preview became a box inside a box — the exact defect the widget variant exists
    #     to avoid, missed because the reasoning only considered `.mypage-box`.
    #   * `.box` carries `padding: 10px` and a `1px` border, and `.reporter-report-frame` is
    #     `width: 100%` with no `box-sizing` — and Redmine 7.0's stylesheet sets no universal
    #     `border-box`. Content-box arithmetic makes the used width overflow its container by
    #     22px.
    #
    # So `box` goes on a CONTAINER, which is what Redmine puts it on everywhere — never on a
    # replaced element. `templates/show.html.erb` wraps the frame in one; `preview` already
    # did; the widget surfaces are inside `.mypage-box`, which is the same container under
    # another name.
    PAGE_CHROME = 'reporter-report-frame'
    WIDGET_CHROME = 'reporter-report-frame reporter-report-frame--widget'
    # UX decision 8 (Jan, 2026-12-12): the template's own page shows the report "as in the
    # widget" — no `.box` around it and no resize grip — while keeping the page's taller
    # floor. The preview keeps `PAGE_CHROME`: it is an editor's tool inside its own boxes.
    BARE_PAGE_CHROME = 'reporter-report-frame reporter-report-frame--bare'

    # T-44 — THE FRAME MEASURES ITSELF, AND THE COMMENT THAT SAID IT COULD NOT WAS
    # REASONING FROM THE WRONG MECHANISM (§Findings M-5).
    #
    # `_report.html.erb` used to argue: a parent cannot read `contentWindow.document`
    # across an opaque origin, `allow-same-origin` is the only token that would let it,
    # that token turns the sandbox into a decoration — therefore the height is CSS. The
    # first three clauses are all true and the conclusion does not follow.
    # `postMessage` crosses an opaque origin BY DESIGN, `allow-scripts` is enough to send
    # one, and the parent authenticates the sender by OBJECT IDENTITY
    # (`event.source === frame.contentWindow`) rather than by origin — which is exactly the
    # check an opaque origin is meant to force, since its origin is the string `"null"` and
    # every sandboxed frame on the page shares it.
    #
    # So nothing here relaxes the sandbox. `allow-same-origin` is still absent, the parent
    # still never reads across the boundary, and what crosses it is one integer.
    #
    # `targetOrigin` IS `'*'`, and that is deliberate rather than lazy: a document inside an
    # opaque origin cannot name its parent's origin — it has no `location` it may read for
    # one — so a specific target is not available to it. What is disclosed to any listener
    # is a number of pixels, which is already visible to anybody looking at the page.
    #
    # ES5, like `chart_shell.js` and `mermaid_boot.js`, and for the same reason those two
    # are: this runs inside whatever engine renders the document, and one arrow function
    # would kill the whole script at parse time on the oldest of them.
    #
    # THE CSS SURVIVES AS THE FLOOR AND AS THE NO-JAVASCRIPT ANSWER. A reader with scripts
    # off, or an engine that never delivers the message, gets `min-height` and
    # `resize: vertical` exactly as before — which is why this is an enhancement rather
    # than a replacement.
    AUTO_HEIGHT_SCRIPT = <<~JS
      <script>
      (function () {
        'use strict';
        if (!window.parent || window.parent === window) { return; }

        var last = 0;

        function post() {
          var body = document.body;
          if (!body) { return; }
          var height = Math.max(body.scrollHeight, body.offsetHeight);
          if (height <= 0 || height === last) { return; }
          last = height;
          window.parent.postMessage({ rrdFrameHeight: height }, '*');
        }

        // THE HANDSHAKE, AND IT IS NOT DECORATION: it is what makes the ordering
        // irrelevant. This document can finish parsing and post its height BEFORE the
        // parent has installed its listener, and on `/my/page` that is the normal case
        // rather than a race: the parent's script is included in BODY position there,
        // because a my-page block renders long after the head was emitted, so it is
        // guaranteed to arrive after at least one frame has loaded. A one-way post loses
        // that message and the frame keeps its CSS floor for ever. So the parent asks, and
        // `last` is reset because the answer is the same number it already sent.
        window.addEventListener('message', function (event) {
          if (event.data && event.data.rrdFrameHeightRequest) { last = 0; post(); }
        });

        function watch() {
          post();
          if (typeof ResizeObserver === 'function' && document.body) {
            new ResizeObserver(post).observe(document.body);
          }
        }

        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', watch);
        } else {
          watch();
        }
        // A late web font or a chart that draws after load changes the height again.
        window.addEventListener('load', post);
      }());
      </script>
    JS

    # BUILD A (2026-12-12) — THE LINK BRIDGE, THE IN-FRAME HALF.
    #
    # Measured in Chromium against this frame (`sandbox="allow-scripts"`, an `srcdoc`): a
    # plain `<a href>` navigated the small frame itself to the Redmine page; `target=_blank`
    # and `window.open` were refused ("allow-popups permission is not set"); `target=_top`
    # was refused; `mailto:` did nothing. Every drill-through URL the plugin computes was
    # dead on screen. Jan chose a bridge over sandbox tokens: NO `allow-popups`, NO
    # `allow-top-navigation`, NO `allow-same-origin`. `SANDBOX` above is unchanged.
    #
    # So a LINK no longer navigates the frame. One delegated listener catches a click on a link, asks
    # the parent with `{ rrdOpen: <absolute URL>, newTab: <bool> }`, and the PARENT decides:
    # `redmine_reporter_dashboards.js` authenticates the sender by object identity and
    # accepts only a same-origin URL under Redmine's own path, or `mailto:`. NOTHING HERE IS
    # A SECURITY CONTROL. This script runs inside a document whose author can execute any
    # JavaScript (INV-9), so a template can post any message it likes with or without it,
    # and can still set its own `location` (see the note on `CONTENT_SECURITY_POLICY`);
    # the filtering below exists so that a link the parent would refuse anyway (a
    # `javascript:` handler, a `data:` download) keeps the behaviour it had before.
    #
    #   * `#fragment` links stay in the document. In an `srcdoc` the base URL is the
    #     PARENT's page, so the browser resolves `#x` to `<parent page>#x` and navigates
    #     the frame there — a fragment link was as broken as any other. It is scrolled to
    #     here instead.
    #   * `newTab` is what the reader asked for: `target` other than `_self`/`_parent`/
    #     `_top`, or ctrl/meta/shift, or the middle button (`auxclick`).
    #   * A template's own handler wins: a click it already `preventDefault`ed is left alone,
    #     which is what an interactive list's sort header or context menu needs. That is why
    #     the listener is on `window`: the event reaches it after every document handler.
    #   * Every link is posted except `javascript:`, which is the template's own code and keeps
    #     running in the frame. So `tel:`, `ftp:` or `data:` reach the parent and are refused
    #     there with the note under the frame, rather than doing nothing silently.
    #
    # `targetOrigin` is `'*'` for `AUTO_HEIGHT_SCRIPT`'s reason: an opaque origin cannot
    # name its parent. What crosses is a URL that is already in the document.
    #
    # ES5 for `AUTO_HEIGHT_SCRIPT`'s reason. The PDF never carries it (`document` only).
    LINK_BRIDGE_SCRIPT = <<~JS
      <script>
      (function () {
        'use strict';
        if (!window.parent || window.parent === window) { return; }

        function linkOf(node) {
          while (node && node.nodeType === 1) {
            var name = String(node.nodeName).toLowerCase();
            if ((name === 'a' || name === 'area') &&
                (node.hasAttribute('href') || node.hasAttribute('xlink:href'))) {
              return node;
            }
            node = node.parentNode;
          }
          return null;
        }

        // The browser's own resolution against the document's base URL, which for an
        // `srcdoc` is the parent page: `/issues?x` becomes `http(s)://<host>/issues?x`.
        function absolute(raw) {
          var anchor = document.createElement('a');
          anchor.href = raw;
          return anchor.href;
        }

        function scrollToFragment(fragment) {
          var id;
          try { id = decodeURIComponent(fragment); } catch (e) { id = fragment; }
          if (id === '' || id.toLowerCase() === 'top') { window.scrollTo(0, 0); return; }
          var target = document.getElementById(id) || document.getElementsByName(id)[0];
          if (target && target.scrollIntoView) { target.scrollIntoView(); }
        }

        function wantsNewTab(link, event) {
          var target = String(link.getAttribute('target') || '').toLowerCase();
          var named = target !== '' && target !== '_self' && target !== '_parent' && target !== '_top';
          return named || event.ctrlKey || event.metaKey || event.shiftKey || event.button === 1;
        }

        function onClick(event) {
          if (event.defaultPrevented) { return; }
          if (event.type === 'auxclick' ? event.button !== 1 : event.button !== 0) { return; }

          var link = linkOf(event.target);
          if (!link) { return; }

          var raw = String(link.getAttribute('href') || link.getAttribute('xlink:href') || '');
          // `href="{{ issue.url }}"` of an issue the reader may not open: no address, no link.
          // Resolved, it would be the parent page itself.
          if (!raw) {
            event.preventDefault();
            return;
          }
          if (raw.charAt(0) === '#') {
            event.preventDefault();
            scrollToFragment(raw.slice(1));
            return;
          }

          var href = absolute(raw);
          if (/^javascript:/i.test(href)) { return; }

          event.preventDefault();
          window.parent.postMessage({ rrdOpen: href, newTab: wantsNewTab(link, event) }, '*');
        }

        // On WINDOW, not document: a click bubbles to the window last, so every handler the
        // template put on the document or an element has run first and its
        // `preventDefault` is seen. On the document, this script (in the head) would have
        // been the FIRST document listener and posted before a template's delegated handler
        // could say no.
        window.addEventListener('click', onClick);
        window.addEventListener('auxclick', onClick);
      }());
      </script>
    JS

    # Where core's issue context menu lives, under Redmine's root (`config/routes.rb`:
    # `issues_context_menu`). A literal rather than a route helper: this module is also called
    # from a my-page view context, and the root it is joined to has been validated already.
    CONTEXT_MENU_PATH = 'issues/context_menu'
    MAX_BACK_PATH = 2000

    class << self
      # The frame element. `title:` is supplied by the caller so each surface can name it
      # in its own words while the security tokens stay here.
      #
      # `request:` is the page request, used for ONE thing: the font directory's origin (see
      # `FONT_PATH`). Without it the frame is exactly what it was before decision 2c.
      #
      # `frameborder="0"` IS THE FRAME'S EDGE GOING AWAY (UX decision 2b): the browser's
      # default `2px inset` border was the dark inner frame inside every report box. An
      # attribute on the element rather than a rule in the chrome stylesheet, because that
      # stylesheet declares no border (`chrome_no_design_tokens.sh`) and must not start.
      #
      # BUILD A — THREE DATA ATTRIBUTES FOR THE PARENT HALF OF THE LINK BRIDGE. None of them
      # is readable or writable by the report: they are on the element in the PARENT page,
      # and the frame is an opaque origin.
      #
      #   data-rrd-root     Redmine's own path, from `request.script_name` and validated
      #                     exactly as the font directory is (`FONT_SCRIPT_NAME`). The parent
      #                     opens only URLs under it. Absent without a valid request, and an
      #                     absent root makes the parent refuse every link: fail closed.
      #   data-rrd-refresh  `page` where a GET of the page the frame is on renders the same
      #                     frame again (a widget, the template's own page); absent on the
      #                     preview, which is a POST result with no URL to ask.
      #   data-rrd-key      which report this is: the template and the record it shows (see
      #                     `identity`). The parent finds the frame again in the refreshed page
      #                     by it, and refuses the refresh unless exactly one frame has it.
      #   data-rrd-refused  the sentence shown under the frame when a link is refused, in the
      #                     reader's locale. Passed in like `title:`, because the callers are
      #                     views and hold `l`; without it a refusal is logged to the console
      #                     only.
      #   data-rrd-state    build H1: the URL of this block's per-user state endpoint, with
      #                     the block's identity in its query. Written by the server, only
      #                     on a dashboard block shown to a logged-in reader. Absent on a
      #                     share link, a PDF, a mail, the preview and the template page, and
      #                     an absent URL makes the parent answer `unavailable`: fail closed.
      # `identity:` is `identity(template, section)`; absent, the frame cannot be refreshed
      # from the page (the parent has nothing to match on and refuses).
      #
      # BUILD H3 — TWO MORE, for Redmine's own issue context menu (`context_menu: true`):
      #
      #   data-rrd-context-menu  Redmine's issues context-menu URL, from the same validated
      #                          root. The parent posts the report's issue ids THERE and
      #                          nowhere else; the frame never supplies a URL. The caller passes
      #                          `context_menu: true` only for a signed-in reader on a surface
      #                          whose page carries core's context menu (the dashboard and a
      #                          my-page block). Absent, the parent answers `shown: false`.
      #   data-rrd-back-url      this page's own path and query, which core's menu uses as the
      #                          way back; absent unless the path is plainly a path.
      #
      # TRUSTED TEMPLATES — `trust:` is `Trust.frame_mode` for this reader and template:
      #
      #   nil     the frame above, unchanged
      #   :run    the trusted document under `Trust::SANDBOX`; the shield in the heading says so
      #           (`trust_shields`)
      #   :offer  (an administrator) the untrusted frame, with a bar whose button reruns it
      #           trusted for this page visit: the trusted document and its sandbox wait in
      #           `data-rrd-trusted-srcdoc` / `data-rrd-trusted-sandbox`
      #
      # Both carry the digest the trust is pinned to in `data-rrd-trust`, so a refresh that
      # finds another one (or none) reloads the page rather than carry a consent over.
      #
      # With `:offer`, the answer is the bar and the frame in one `div`, so the button finds its
      # own frame. `template` is needed then, for who trusted it and when.
      def frame(body, title:, css_class: PAGE_CHROME, request: nil, refresh: nil, refused: nil,
                identity: nil, context_menu: false, state: nil, trust: nil, template: nil)
        trusted = trust == :run
        attributes = {
          srcdoc: document(body, request: request, trusted: trusted),
          sandbox: trusted ? Trust::SANDBOX : SANDBOX,
          frameborder: '0',
          class: css_class,
          title: title,
          data: {}
        }
        attributes[:data][:rrd_refused] = refused if refused
        root = site_root(request)
        attributes[:data][:rrd_root] = root if root
        attributes[:data][:rrd_refresh] = 'page' if refresh == :page
        attributes[:data][:rrd_key] = identity if identity.present?
        if context_menu && root
          attributes[:data][:rrd_context_menu] = "#{root}#{CONTEXT_MENU_PATH}"
          back = back_path(request)
          attributes[:data][:rrd_back_url] = back if back
        end
        attributes[:data][:rrd_state] = state if state.present?
        attributes[:data][:rrd_trust] = template.trusted_digest if trust && template
        if trust == :offer
          attributes[:data][:rrd_trusted_srcdoc] = document(body, request: request, trusted: true)
          attributes[:data][:rrd_trusted_sandbox] = Trust::SANDBOX
        end
        iframe = view.content_tag(:iframe, '', **attributes)
        return iframe unless trust == :offer && template

        view.content_tag(:div, trust_offer(template) + iframe, class: 'reporter-trusted-report')
      end

      # `l` and `format_date` for the texts below, drawn outside any view's helpers. Built
      # on first use, so this file still loads where Redmine does not (the DB-less specs).
      def i18n
        @i18n ||= Object.new.extend(::Redmine::I18n)
      end

      # The bar above an administrator's untrusted frame: who trusted the template, and the
      # button that runs it with their rights. Escaped by `content_tag`.
      def trust_offer(template)
        view.content_tag(:p, class: 'warning reporter-trusted-notice') do
          view.safe_join([i18n.l(:text_reporter_trusted_template_offer, **trusted_by(template)), ' ',
                          view.button_tag(i18n.l(:button_reporter_trusted_run), type: 'button',
                                                                                class: 'reporter-trusted-run')])
        end
      end

      def trusted_by(template)
        { name: template.trusted_by&.name || i18n.l(:label_user_anonymous),
          date: template.trusted_at ? i18n.format_date(template.trusted_at) : '' }
      end

      # The shields for the heading above the frames of `sections` (Jan, 2026-12-22), one per
      # state they are in, so nearly always one or none: green where the template runs with the
      # reader's rights, red where its trust is not in force (of several frames that load other
      # unpinned files, the first tells). The whole sentence is the tooltip and the accessible
      # name. For an administrator who is offered the run the green one is there but hidden:
      # the script shows it when a frame runs. `context` is the view.
      def trust_shields(context, template, user, sections)
        states = sections.filter_map { |section| Trust.lapse(template, user, section) || Trust.frame_mode(template, user, section) }
        shields = states.uniq { |state| state.is_a?(Trust::Lapse) ? state.reason : state }.map do |state|
          next lapse_shield(context, state, lapse_url(context, template, state)) if state.is_a?(Trust::Lapse)

          shield(context, :in_force, i18n.l(:text_reporter_trusted_template, **trusted_by(template)), hidden: state == :offer)
        end
        context.safe_join(shields, ' ')
      end

      # The one shield, above a report and in the list of Administration » Reports: `text` is
      # its tooltip and its accessible name. Core's own colour classes for an icon, so no theme
      # needs a rule for it; the warning sign tells the red one (`:lapsed`) without the colour.
      def shield(context, state, text, url: nil, hidden: false)
        lapsed = state == :lapsed
        icon = context.sprite_icon('shield-check')
        icon += context.sprite_icon('warning', size: 14) if lapsed
        attributes = { class: "icon-only #{lapsed ? 'icon-error' : 'icon-ok'} reporter-trust-shield",
                       title: text, 'aria-label': text }
        return context.link_to(icon, url, **attributes) if url

        context.content_tag(:span, icon, **attributes, role: 'img', tabindex: 0, hidden: hidden)
      end

      # Where `context` (a view) sends a reader who may trust `template` to trust it again:
      # a project template's page, with its Trust button, or a global template's editor.
      # nil for a reader who may not, or who is on that page already.
      def lapse_url(context, template, lapse)
        return nil unless lapse&.editable

        url = if template.project
                context.project_reporter_template_path(template.project, template)
              else
                context.edit_reporter_dashboards_admin_template_path(template)
              end
        url unless context.current_page?(url)
      end

      # "Not running as trusted: <reason>"; a link to the template for a reader who may trust it.
      def lapse_shield(context, lapse, url)
        reason = i18n.l(:"text_reporter_trust_lapse_#{lapse.reason}",
                        detail: lapse.detail || i18n.l(:label_user_anonymous))
        text = i18n.l(:text_reporter_trust_not_running, reason: reason)
        text = "#{text} #{i18n.l(:label_reporter_trust_lapse_open)}" if url
        shield(context, :lapsed, text, url: url)
      end

      # The path and query of this request, or nil when it is not plainly one: a slash, no
      # second slash (a protocol-relative URL), no control character or backslash, bounded.
      def back_path(request)
        return nil unless request.respond_to?(:fullpath)
        # A page that is not a plain GET (a settings save answering with a script, a refresh over
        # XHR) has an address that is not a page to come back to: core then uses the Referer.
        return nil if request.respond_to?(:get?) && (!request.get? || (request.respond_to?(:xhr?) && request.xhr?))

        path = request.fullpath.to_s
        return nil unless path.start_with?('/') && !path.start_with?('//')
        return nil if path.length > MAX_BACK_PATH || path.match?(/[\u0000-\u001f\u007f\\]/)

        path
      end

      # What one frame shows, stable across requests: the template and the record of its
      # section (`combined` for a report over many). Not its position, which moves when a
      # record stops matching.
      #
      # `place:` is the widget or block the frame belongs to (a my-page block name, or the
      # project page's tab and block), so one template shown by two widgets on a page gives two
      # keys. Without it two such frames collide and the parent refuses to refresh either.
      def identity(template, section, place: nil)
        record = section.job&.record
        subject = record ? "#{record.class.name}-#{record.id}" : 'combined'
        "template-#{template.id}#{"@#{place}" if place.present?}:#{subject}"
      end

      # Redmine's path prefix with a trailing slash (`/` or `/redmine/`), or nil. The same
      # validation as the font directory's script name, for the same reason: a value that is
      # not plainly a path does not reach anything security-bearing.
      def site_root(request)
        return nil unless request.respond_to?(:script_name)

        script = request.script_name.to_s.chomp('/')
        return nil unless FONT_SCRIPT_NAME.match?(script)

        "#{script}/"
      end

      # The standalone document the frame parses. The POLICY is assembled here, and
      # nowhere else, so the sandbox and the body it constrains cannot be separated by
      # an edit to one of two files.
      #
      # T-38 MOVED THE REST OF THE DOCUMENT to `ReportDocument`, and the property this
      # comment used to protect is unchanged: that module never invents a `head`, it
      # only concatenates the one its caller owns. What it adds is the report
      # stylesheet — which the PDF binding needs identically, and a second assembler
      # is how the HTML view and the PDF stop being the same document (§9b.4).
      #
      # `style-src 'unsafe-inline'` is what makes the inlined stylesheet legal under
      # this policy; a `<link>`ed one would be a fetch `default-src 'none'` denies.
      # `AUTO_HEIGHT_SCRIPT` is added HERE and not in `ReportDocument`, which is the one
      # assembler both bindings share: a PDF has no parent to post to, and inlining a
      # no-op script into every page of every export would be bytes for nothing. The
      # frame is the surface that has a parent, so the frame is where it belongs.
      #
      # The SCREEN stylesheet (UX decisions 2d/2e) is chosen here for the same reason the
      # height script is: the frame is the screen surface. The PDF binding keeps the print one.
      def document(body, request: nil, trusted: false)
        source = font_source(request)
        ReportDocument.wrap(body,
                            head: csp_meta(source, trusted: trusted) + font_faces(source) + AUTO_HEIGHT_SCRIPT +
                                  LINK_BRIDGE_SCRIPT,
                            stylesheet: ReportStylesheet.screen_style_element)
      end

      # The whole policy for one frame: the fixed one, plus `font-src` for the font directory
      # when there is a valid one. `source` is re-checked here rather than trusted, because
      # this is the method that writes it into a security policy.
      def policy(source = nil, trusted: false)
        base = trusted ? trusted_policy(source) : CONTENT_SECURITY_POLICY
        return base unless valid_font_source?(source)

        "#{base}; font-src #{source}"
      end

      # The policy, as the element that carries it. One method so the string appears
      # once and the `document` above reads as what it is: a policy plus a body.
      def csp_meta(source = nil, trusted: false)
        %(<meta http-equiv="Content-Security-Policy" ) +
          %(content="#{policy(source, trusted: trusted)}">\n)
      end

      # `<base_url><script_name>/reporter_dashboards/fonts/` for this request, or nil when
      # there is no request or either half is not plainly a URL part (see `FONT_ORIGIN`).
      # Duck-typed on the two readers so a DB-less spec can pass a Struct.
      def font_source(request)
        return nil unless request.respond_to?(:base_url) && request.respond_to?(:script_name)

        origin = request.base_url.to_s
        script = request.script_name.to_s.chomp('/')
        return nil unless FONT_ORIGIN.match?(origin) && FONT_SCRIPT_NAME.match?(script)

        "#{origin}#{script}#{FONT_PATH}/"
      end

      # The four `@font-face` rules for Redmine's Noto Sans, pointing into the directory the
      # policy allows — by PATH, without the origin (see `FONT_PATH`, the third point). Nothing
      # when there is no valid source: a face whose file the policy refuses is a failed
      # request in the console for every reader, for nothing. The `<style>` element itself is
      # built by `ReportStylesheet`, the one place that emits one for a report document
      # (`spec/report_document_spec.rb` holds that).
      def font_faces(source)
        return '' unless valid_font_source?(source)

        directory = source.delete_prefix(source[%r{\Ahttps?://[^/]*}])
        ReportStylesheet.font_face_element(directory, FONT_FACES)
      end

      private

      # Firefox resolves `'self'` in an `about:srcdoc` document against `about:srcdoc`, not
      # against the origin the frame inherits, so the trusted policy also names this
      # Redmine's origin, taken from the request the same way the font directory is.
      def trusted_policy(source)
        return TRUSTED_CONTENT_SECURITY_POLICY unless valid_font_source?(source)

        TRUSTED_CONTENT_SECURITY_POLICY.gsub("'self'", "'self' #{source[%r{\Ahttps?://[^/]*}]}")
      end

      # The shape `font_source` builds and nothing else, so a value that did not come from it
      # cannot reach the policy or the CSS.
      def valid_font_source?(source)
        return false unless source.is_a?(String) && source.end_with?("#{FONT_PATH}/")

        prefix = source.delete_suffix("#{FONT_PATH}/")
        origin = prefix[%r{\Ahttps?://[^/]*}].to_s
        FONT_ORIGIN.match?(origin) && FONT_SCRIPT_NAME.match?(prefix.delete_prefix(origin))
      end

      # `ActionController::Base.helpers` rather than a passed-in view context: the callers
      # are a helper (which has one) and a my-page partial (whose view context cannot see
      # our helper at all), and the element does not depend on the request.
      def view
        ActionController::Base.helpers
      end
    end
  end
end
