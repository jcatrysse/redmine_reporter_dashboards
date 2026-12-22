/*
 * Project dashboard behaviour for redmine_reporter_dashboards.
 *
 * Widget placement is driven entirely by server-side move buttons (POST +
 * redirect), so there is no drag-and-drop or sortable wiring here — only the
 * settings panel toggle needs JavaScript.
 */
(function ($) {
  'use strict';

  function initSettingsToggle() {
    var $settings = $('#reporter-dashboard-settings');
    if (!$settings.length) {
      return;
    }

    $('#reporter-dashboard-settings-toggle').on('click', function (event) {
      event.preventDefault();
      $settings.toggle();
    });

    $('.reporter-dashboard-settings-cancel').on('click', function (event) {
      event.preventDefault();
      $settings.toggle();
    });

    if (window.location.hash === '#reporter-dashboard-settings') {
      $settings.show();
    }
  }

  // T-44, §Findings M-5 — THE PARENT HALF OF THE FRAME'S OWN MEASUREMENT.
  //
  // The document inside `iframe.reporter-report-frame` posts its content height; this sets
  // it. Everything that makes it safe is here rather than in a comment:
  //
  //   * THE SENDER IS AUTHENTICATED BY OBJECT IDENTITY, not by origin. The frame has no
  //     `allow-same-origin`, so its origin is the string "null" and EVERY sandboxed frame
  //     on the page shares it — an origin check would let any one of them resize any other.
  //     `event.source === frame.contentWindow` is the only identification that means
  //     anything here, and it is why the frames are re-queried per message rather than
  //     captured once: a widget saved over AJAX inserts a new frame after page load.
  //   * THE VALUE IS TYPED AND BOUNDED. A finite positive number, ceilinged, and clamped
  //     to MAX_HEIGHT — a frame is a box on somebody's dashboard, not a scrollbar the
  //     report gets to control.
  //   * NOTHING IS READ ACROSS THE BOUNDARY. The parent never touches
  //     `contentWindow.document`; that is what it cannot do, and it does not need to.
  //   * THE RATE OF WRITES PER FRAME IS BOUNDED, AND A CYCLE IS STOPPED. See HEIGHT_BURST.
  //
  // `min-height` is cleared on the element at the same time, because the CSS floor is the
  // no-message fallback and a measured frame must be able to SHRINK below it. With scripts
  // off, or if no message ever arrives, the stylesheet answers exactly as it did before.
  var MAX_HEIGHT = 20000;

  // THE CONVERGENCE BOUND, AND THE CLAMP ABOVE IS NOT ONE.
  //
  // This is a feedback loop by construction: the child observes `document.body` and posts
  // when it resizes, the parent writes the value to the frame's height, and writing the
  // height changes the child's viewport — which can change `body.scrollHeight` again. The
  // child's `last` memo damps a value that repeats, and a memo of one step does not damp a
  // CYCLE. Two media queries in a report's own CSS produce one:
  //
  //     @media (max-height: 500px) { .x { height: 2000px } }
  //     @media (min-height: 501px) { .x { height:  100px } }
  //
  // 2000 → 100 → 2000 → …, at ResizeObserver frequency, for as long as the dashboard is
  // open. Found by the T-44 independent review.
  //
  // BUILD A REPLACED A FIXED BUDGET OF TWENTY WRITES WITH A RATE, because an interactive list
  // is a legitimate document that changes height a hundred times: dragging a column wider
  // grows and shrinks the list on every pointer move, and the twentieth write froze the frame
  // half-way through the first drag. Three bounds now, each answering one failure:
  //
  //   * A RATE. A burst of HEIGHT_BURST writes, then HEIGHT_PER_SECOND. A value that arrives
  //     over the rate is not dropped: it is kept and written when the next write is due, so
  //     the height at the END of a drag is always the one applied.
  //   * A CYCLE STOPS THE FRAME. A write that goes back to the value of two writes ago, after
  //     MAX_FLIPS such writes in a row, is the two-cycle above and nothing else produces it
  //     at that regularity; the frame keeps its last height and is written no more. A real
  //     drag changes the height monotonically, or at least not as A B A B A B A.
  //   * A CEILING. MAX_HEIGHT_WRITES per frame for the life of the page, for a cycle longer
  //     than two that the rule above does not recognise: about two minutes at the rate.
  //
  // A write is spent only by a CHANGE, so a frame re-answering the parent's request with the
  // height it already has costs nothing. The state lives on the element rather than in a
  // `Map`, because a frame removed from the DOM has to take it along and `Map` is not ES5.
  var HEIGHT_BURST = 20;
  var HEIGHT_PER_SECOND = 5;
  var MAX_FLIPS = 6;
  // A write back to the value of two writes ago counts towards MAX_FLIPS only when it comes
  // within FLIP_WINDOW_MS of the write before it. A layout cycle runs at frame rate (and at
  // the rate bound once throttled, 200 ms); a reader opening and closing a section does not,
  // and the first version froze a report whose reader toggled one seven times (independent
  // review). A slow cycle is left to the lifetime ceiling.
  var FLIP_WINDOW_MS = 300;
  var MAX_HEIGHT_WRITES = 600;
  // Never reset by a refresh: a document gets MAX_HEIGHT_WRITES, a frame for the life of the page
  // five times that (independent review: 50 refreshes x 600 was 30000).
  var MAX_LIFETIME_WRITES = 3000;
  var WRITES_ATTRIBUTE = 'data-rrd-height-writes';

  // INCLUDED FROM MORE THAN ONE PLACE, SO IT GUARDS ITSELF. The project dashboard puts this
  // file in `header_tags`; a my-page block cannot — its partial renders inside `#content`,
  // long after the head has been emitted — so it includes the same file in body position,
  // and a page with three report widgets would otherwise install three listeners. One file,
  // three call sites, one listener.
  var FRAME_SELECTOR = 'iframe.reporter-report-frame';

  function reportFrames() {
    return document.querySelectorAll(FRAME_SELECTOR);
  }

  // THE ONE WAY A MESSAGE IS ATTRIBUTED, used by the height protocol and the bridge alike:
  // object identity, never origin (every sandboxed frame's origin is "null").
  function frameFor(source) {
    if (!source) { return null; }
    var frames = reportFrames();
    for (var index = 0; index < frames.length; index += 1) {
      if (frames[index].contentWindow === source) { return frames[index]; }
    }
    return null;
  }

  // Ask every frame for its height. Needed because the ordering cannot be relied on: a
  // frame can load and post before this listener exists. The frames answer this on `message`; see `ReportFrame::AUTO_HEIGHT_SCRIPT`.
  function requestHeights() {
    var frames = reportFrames();
    for (var index = 0; index < frames.length; index += 1) {
      if (frames[index].contentWindow) {
        frames[index].contentWindow.postMessage({ rrdFrameHeightRequest: true }, '*');
      }
    }
  }

  function now() {
    return new Date().getTime();
  }

  // A token bucket, kept on the element under `name`. Answers true when one is taken.
  function take(frame, name, burst, perSecond) {
    var buckets = frame.rrdBuckets || (frame.rrdBuckets = {});
    var at = now();
    var bucket = buckets[name] || (buckets[name] = { tokens: burst, at: at });
    bucket.tokens = Math.min(burst, bucket.tokens + ((at - bucket.at) / 1000) * perSecond);
    bucket.at = at;
    if (bucket.tokens < 1) { return false; }
    bucket.tokens -= 1;
    return true;
  }

  function heightState(frame) {
    return frame.rrdHeight || (frame.rrdHeight = { history: [], flips: 0, stopped: false,
                                                   writes: 0, timer: null, pending: null });
  }

  function writeHeight(frame, state, wanted) {
    var history = state.history;
    var at = now();
    var fast = state.lastWriteAt !== undefined && at - state.lastWriteAt < FLIP_WINDOW_MS;
    var back = fast && history.length >= 2 && wanted === history[history.length - 2] &&
               wanted !== history[history.length - 1];
    state.flips = back ? state.flips + 1 : 0;
    if (state.flips >= MAX_FLIPS || state.writes >= MAX_HEIGHT_WRITES ||
        (state.lifetime || 0) >= MAX_LIFETIME_WRITES) {
      state.stopped = true;
      return;
    }

    history.push(wanted);
    if (history.length > 2) { history.shift(); }
    state.writes += 1;
    state.lifetime = (state.lifetime || 0) + 1;
    state.lastWriteAt = at;
    frame.setAttribute(WRITES_ATTRIBUTE, state.writes);
    frame.style.minHeight = '0';
    frame.style.height = wanted;
  }

  // One write, rate-bounded. Separate from the listener so the bounds are visible beside the
  // thing they bound.
  function applyHeight(frame, height) {
    var state = heightState(frame);
    var wanted = Math.min(Math.ceil(height), MAX_HEIGHT) + 'px';
    state.pending = null;
    if (state.stopped || frame.style.height === wanted) {
      return;
    }

    if (take(frame, 'height', HEIGHT_BURST, HEIGHT_PER_SECOND)) {
      writeHeight(frame, state, wanted);
      return;
    }

    // Over the rate: keep the latest value and write it when the next write is due.
    state.pending = height;
    if (state.timer === null) {
      state.timer = window.setTimeout(function () {
        state.timer = null;
        if (state.pending !== null) { applyHeight(frame, state.pending); }
      }, Math.ceil(1000 / HEIGHT_PER_SECOND));
    }
  }

  // ------------------------------------------------------------------------------------
  // BUILD A (2026-12-12) — THE LINK BRIDGE, THE PARENT HALF.
  //
  // The report frame is `sandbox="allow-scripts"` and stays that way: no `allow-popups`, no
  // `allow-top-navigation`, no `allow-same-origin` (Jan's decision; `ReportFrame::SANDBOX`).
  // So a link cannot leave the frame on its own, and the frame ASKS instead:
  //
  //   { rrdOpen: <url>, newTab: <bool> }   open a Redmine page, or a mailto:
  //   { rrdDialog: <url> }                 open a Redmine page in core's modal
  //   { rrdRefresh: true }                 render this report again
  //   (build H3 adds the context menu, below)
  //
  // and gets `{ rrdDialogClosed: true }` back when its dialog closes.
  //
  // THIS IS THE SECURITY CONTROL, NOT THE IN-FRAME SCRIPT. A template is code (INV-9) and can
  // post any message, so every rule is enforced here, on the parent's side of the boundary:
  //
  //   * WHO. The sender is one of OUR frames, by `event.source === frame.contentWindow`.
  //     A message from any other window (another iframe, a browser extension's frame, a
  //     window this page opened) matches no frame and is ignored without a word.
  //   * WHERE. `allowedUrl`: an absolute http(s) URL whose ORIGIN is this page's origin —
  //     scheme, host and port — with no user name or password in it, and whose PATH is under
  //     Redmine's own root (`data-rrd-root`, from the server; `/redmine/` refuses
  //     `/redmine-evil/`), or a `mailto:` URL. Parsed with the browser's URL parser, never
  //     matched as a string, so `java\nscript:`, `//host`, `https://host@evil`, `%2e%2e`
  //     and a backslash all meet the same parser the navigation would. Everything else is
  //     refused, and a refused link says so under the frame.
  //   * WHEN. A navigation, a dialog or a refresh needs the reader to be working in THIS
  //     report: it holds the keyboard focus and the page has a fresh user activation (see
  //     `activated`). A click inside the frame activates its ancestors too, which is also
  //     what lets `window.open` here succeed. A refresh is also allowed just after this
  //     report's own dialog closed.
  //   * HOW OFTEN. A token bucket per frame and per kind (refresh: one for the page), spent
  //     before the activation check, so a flood is a few calls.
  //
  // WHAT IS OPENED is the URL as the parser serialised it, never the string that arrived.
  var MAX_URL_LENGTH = 8192;
  var OPEN_BURST = 3;
  var OPEN_PER_SECOND = 1;
  var DIALOG_BURST = 2;
  var DIALOG_PER_SECOND = 0.5;
  var REFRESH_BURST = 2;
  var REFRESH_PER_SECOND = 0.2;
  var MAX_REFRESHES = 50;
  var AFTER_DIALOG_MS = 10000;
  // The server's own rule for the root (`ReportFrame::FONT_SCRIPT_NAME`): plain segments, no
  // `.` or `..`, which a browser would normalise away so the path checked would not be the
  // path meant. A spec found the first version of this line accepting `/x/../`.
  var ROOT_PATTERN = /^\/(?:(?!\.{1,2}\/)[A-Za-z0-9._~-]+\/)*$/;
  var LOG_PREFIX = '[redmine_reporter_dashboards] ';

  // At most MAX_WARNINGS per frame, then one line saying so: a refused report on a timer
  // must not fill the reader's console.
  var MAX_WARNINGS = 20;

  function warn(text, frame) {
    if (!window.console || typeof window.console.warn !== 'function') { return; }
    if (frame) {
      frame.rrdWarnings = (frame.rrdWarnings || 0) + 1;
      if (frame.rrdWarnings > MAX_WARNINGS + 1) { return; }
      if (frame.rrdWarnings === MAX_WARNINGS + 1) {
        window.console.warn(LOG_PREFIX + 'further refusals from this report are not logged');
        return;
      }
    }
    window.console.warn(LOG_PREFIX + text);
  }

  // Redmine's root path for this frame, or null. Written by the server; a frame without a
  // valid one gets every link refused (fail closed).
  function siteRoot(frame) {
    var root = frame.getAttribute('data-rrd-root');
    return typeof root === 'string' && ROOT_PATTERN.test(root) ? root : null;
  }

  // { href: <serialised URL>, mailto: <bool> } or { refused: <reason> }.
  function allowedUrl(raw, root) {
    if (typeof raw !== 'string' || raw === '') { return { refused: 'not a URL' }; }
    if (raw.length > MAX_URL_LENGTH) { return { refused: 'longer than ' + MAX_URL_LENGTH }; }
    // Whitespace, control characters and backslashes are never in a URL the frame's own
    // script sends (the browser serialises them away), and they are the characters the URL
    // parser silently strips or rewrites, which is how `java\tscript:` becomes a scheme.
    if (/[\u0000- \u007f-\u009f\\]/.test(raw)) {
      return { refused: 'whitespace, a control character or a backslash' };
    }
    if (typeof window.URL !== 'function') { return { refused: 'this browser has no URL parser' }; }

    var url;
    try {
      url = new window.URL(raw);
    } catch (e) {
      return { refused: 'not an absolute URL' };
    }

    if (url.protocol === 'mailto:') { return { href: url.href, mailto: true }; }
    if (url.protocol !== 'http:' && url.protocol !== 'https:') {
      return { refused: 'the scheme ' + url.protocol };
    }
    if (url.username !== '' || url.password !== '') { return { refused: 'credentials in the URL' }; }
    if (url.origin !== window.location.origin) { return { refused: 'another site (' + url.origin + ')' }; }
    if (root === null) { return { refused: 'no Redmine root on this frame' }; }
    if (url.pathname.indexOf(root) !== 0 && url.pathname + '/' !== root) {
      return { refused: 'outside Redmine (' + root + ')' };
    }
    // An ENCODED slash, backslash or dot, or a `;`, in the path. The browser's parser leaves
    // them alone, so `/redmine/..%2fother` passes the prefix test above, and a proxy that
    // decodes before it routes (nginx documents that it does) can send it outside Redmine.
    // No Redmine route needs one in the path (found by the independent review).
    if (/%2f|%5c|%2e|;/i.test(url.pathname)) {
      return { refused: 'an encoded separator in the path' };
    }
    return { href: url.href, mailto: false };
  }

  // THE READER IS WORKING IN THIS REPORT: it holds the keyboard focus (a click or a Tab into
  // a cross-origin frame makes the frame element the page's `activeElement`) AND the page has
  // a fresh user activation (a click or key press in the last few seconds; a click inside a
  // frame activates its ancestors). Both, because each alone is not enough — an independent
  // review measured it: with the activation check alone, a report posting on a timer moved
  // the whole tab the moment the reader clicked an EMPTY part of the dashboard. Where the
  // browser has no `navigator.userActivation`, only the focus half applies.
  function activated(frame) {
    if (document.activeElement !== frame) { return false; }
    var activation = window.navigator && window.navigator.userActivation;
    return !activation || activation.isActive === true;
  }

  // What the note names: the SITE a parseable link leads to, or the scheme, never the
  // report's own string — that would let a report print 200 characters of its own text in
  // Redmine's warning style under the frame (independent review).
  function refusalLabel(raw) {
    try {
      var url = new window.URL(String(raw));
      return url.host ? url.protocol + '//' + url.host : url.protocol;
    } catch (e) {
      return '';
    }
  }

  // The sentence under the frame. `textContent`, so nothing in it is ever parsed.
  function showRefusal(frame, raw) {
    var text = frame.getAttribute('data-rrd-refused');
    if (!text || !frame.parentNode || typeof document.createElement !== 'function') { return; }

    var note = frame.rrdRefusalNote;
    if (!note || !note.parentNode) {
      note = document.createElement('p');
      note.className = 'warning reporter-link-refused';
      note.setAttribute('role', 'status');
      frame.parentNode.insertBefore(note, frame.nextSibling);
      frame.rrdRefusalNote = note;
    }
    note.textContent = (text + ' ' + refusalLabel(raw)).replace(/\s+$/, '');
  }

  function hideRefusal(frame) {
    var note = frame.rrdRefusalNote;
    if (note && note.parentNode) { note.parentNode.removeChild(note); }
    frame.rrdRefusalNote = null;
  }

  // A checked URL, or null after saying why.
  function checkedTarget(frame, raw, kind) {
    var target = allowedUrl(raw, siteRoot(frame));
    if (target.refused) {
      warn(kind + ' refused, ' + target.refused + ': ' + String(raw).slice(0, 200), frame);
      showRefusal(frame, raw);
      return null;
    }
    hideRefusal(frame);
    return target;
  }

  // The token is spent FIRST, so a report posting on a timer until the reader happens to
  // touch it drains its own budget rather than polling for free.
  function gate(frame, kind, burst, perSecond) {
    if (!take(frame, kind, burst, perSecond)) {
      warn(kind + ' refused: too many in a short time', frame);
      return false;
    }
    if (!activated(frame)) {
      warn(kind + ' refused: it did not follow a click or a key press in the report', frame);
      return false;
    }
    return true;
  }

  // A new tab with no opener, or the same tab. `window.open` with the `noopener` feature
  // always answers null, so the tab is opened blank, cut loose, then sent on its way — the
  // one spelling that both drops the opener and says whether a tab was opened at all. When
  // none was (a popup blocker, or activation that did not reach this page), the same tab.
  function navigate(target, newTab) {
    if (target.mailto) {
      window.location.href = target.href;
      return;
    }
    if (newTab) {
      var opened = window.open('', '_blank');
      if (opened) {
        try { opened.opener = null; } catch (e) { /* already detached */ }
        opened.location.href = target.href;
        return;
      }
    }
    window.location.assign(target.href);
  }

  function handleOpen(frame, data) {
    if (!gate(frame, 'open', OPEN_BURST, OPEN_PER_SECOND)) { return; }
    var target = checkedTarget(frame, data.rrdOpen, 'link');
    if (target) { navigate(target, data.newTab === true); }
  }

  // --- the dialog: core's own `#ajax-modal` and `showModal`, holding an iframe of the page.
  //
  // The iframe is NOT sandboxed and needs no sandbox: its URL passed `allowedUrl`, so it is a
  // page of this Redmine, served to this reader under their own session — exactly what
  // following the same link would show. The report cannot reach into it: the report is an
  // opaque origin, the dialog is not its window, and nothing is posted to it.
  function dialogLoaded(iframe, $modal) {
    // THE DIALOG SHOWS PAGES OF THIS REDMINE AND NOTHING ELSE. A Redmine page can link out,
    // and an outside page inside a dialog that looks like Redmine's, under an address bar
    // that still says Redmine, is the setting for a phishing form (independent review). When
    // the dialog's page is no longer same-origin, the dialog closes.
    var doc;
    try {
      doc = iframe.contentDocument;
      if (!doc || iframe.contentWindow.location.origin !== window.location.origin) { doc = null; }
    } catch (e) {
      doc = null;
    }
    if (!doc) {
      warn('dialog closed: its page left this Redmine');
      $modal.dialog('close');
      return;
    }
    if (!doc.body) { return; }

    if (doc.title) {
      $modal.dialog('option', 'title', doc.title);
      iframe.setAttribute('title', doc.title);
    }
    // Core's page furniture is the page around the dialog already; inside it, only the
    // content. Hidden by `display`, nothing is removed, and a page without them is unchanged.
    var chrome = ['top-menu', 'header', 'main-menu', 'sidebar', 'footer'];
    for (var index = 0; index < chrome.length; index += 1) {
      var element = doc.getElementById(chrome[index]);
      if (element) { element.style.display = 'none'; }
    }
    var main = doc.getElementById('main');
    if (main) { main.className += ' nosidebar'; }

    // Escape closes the dialog when the focus is INSIDE its page too: a key event in the
    // iframe never reaches jQuery UI's handler on the parent.
    doc.addEventListener('keydown', function (event) {
      if (event.key === 'Escape' || event.keyCode === 27) { $modal.dialog('close'); }
    });
  }

  function openDialog(frame, target) {
    var $modal = $('#ajax-modal');
    if (!$modal.length || typeof window.showModal !== 'function' || !$.fn.dialog) {
      navigate(target, true);
      return;
    }
    if ($modal.is(':visible')) {
      warn('dialog refused: one is already open', frame);
      return;
    }

    var iframe = document.createElement('iframe');
    iframe.className = 'reporter-dialog-frame';
    iframe.setAttribute('frameborder', '0');
    iframe.setAttribute('title', frame.getAttribute('title') || '');
    iframe.style.display = 'block';
    iframe.style.width = '100%';
    iframe.style.height = Math.max(300, Math.round(window.innerHeight * 0.7)) + 'px';
    $modal.empty().append(iframe);
    window.showModal('ajax-modal', Math.min(Math.round(window.innerWidth * 0.9), 1100) + 'px', ' ');
    // The source is set AFTER `showModal`: jQuery UI moves the element into its dialog, and an
    // iframe that is moved reloads, so a source set before cost every dialog a second request.
    $(iframe).on('load', function () {
      if (iframe.src) { dialogLoaded(iframe, $modal); }
    });
    iframe.src = target.href;
    $modal.one('dialogclose', function () {
      $modal.empty();
      frame.rrdDialogClosedAt = now();
      if (frame.contentWindow) { frame.contentWindow.postMessage({ rrdDialogClosed: true }, '*'); }
    });
  }

  function handleDialog(frame, data) {
    if (!gate(frame, 'dialog', DIALOG_BURST, DIALOG_PER_SECOND)) { return; }
    var target = checkedTarget(frame, data.rrdDialog, 'dialog');
    if (!target) { return; }
    if (target.mailto) {
      warn('dialog refused: a mailto: link has no page to show', frame);
      showRefusal(frame, data.rrdDialog);
      return;
    }
    openDialog(frame, target);
  }

  // --- refresh: the frame's document again, from the server where there is a URL to ask.
  //
  // `data-rrd-refresh="page"` (a widget, the template's page): GET the page this frame is on
  // — the reader's own request, the same permissions, nothing new on the server — parse it
  // inert with DOMParser, find THIS frame in it, and take its `srcdoc`. Only the attribute is
  // copied: the element, its sandbox and its title stay the ones already on the page. A
  // frame is found again by the identity the server put on it (`data-rrd-key`), so a page
  // whose reports changed since it loaded refreshes nothing rather than the wrong one. A preview has no URL (it is a POST result), so its document is run again
  // from the copy it has. Gated like a link (see `handleRefresh`), one at a time, at most one
  // per five seconds after a burst of two, fifty per page.
  var KEY_ATTRIBUTE = 'data-rrd-key';

  // The frames of `scope` that carry `key`: compared as attribute values, never put into a
  // selector, so no key can change what is selected.
  function framesWithKey(scope, key) {
    var frames = scope.querySelectorAll(FRAME_SELECTOR);
    var found = [];
    for (var index = 0; index < frames.length; index += 1) {
      if (frames[index].getAttribute(KEY_ATTRIBUTE) === key) { found.push(frames[index]); }
    }
    return found;
  }

  // THE NEW DOCUMENT STARTS FROM A CLEAN LAYOUT STATE, and only that. The per-document height
  // state (writes, history, flips, a pending value, the stopped flag) is reset; what bounds a
  // template that asks for refresh in a loop is the page's refresh budget, which this does
  // not touch: at most MAX_REFRESHES of these per page, so at most MAX_HEIGHT_WRITES for
  // each of them. Without the reset a report that had used its writes legitimately stayed
  // clipped after a refresh (independent review).
  function resetDocumentState(frame) {
    var state = heightState(frame);
    state.stopped = false;
    state.flips = 0;
    state.writes = 0;
    state.history = [];
    state.pending = null;
    state.lastWriteAt = undefined;
    if (frame.getAttribute(WRITES_ATTRIBUTE) !== null) { frame.setAttribute(WRITES_ATTRIBUTE, 0); }
  }

  // ------------------------------------------------------------------------------------
  // TRUSTED TEMPLATES (Jan, 2026-12-18; `RedmineReporterDashboards::Trust`).
  //
  // The server decides whether a frame is trusted; this file never makes a frame trusted on
  // its own. Two things happen here:
  //
  //   * AN ADMINISTRATOR'S "RUN WITH MY RIGHTS". Their frame arrives untrusted, with the
  //     trusted document and its sandbox in two data attributes. The button puts those in
  //     place, for this page visit only: nothing is stored, a reload starts untrusted again.
  //     The sandbox is set BEFORE the document, because a frame takes new sandbox flags at
  //     its next navigation, and setting `srcdoc` is that navigation.
  //   * A REFRESH TAKES THE FRAME AS THE SERVER NOW DRAWS IT, sandbox included. Without this
  //     a refresh after a revocation would load the untrusted document into a frame still
  //     carrying the trusted sandbox, which is the one combination that must not exist.
  //     A frame an administrator chose to run trusted stays so while the server still offers it.
  //   * A REFRESH THAT FINDS ANOTHER TRUST RELOADS THE PAGE. `data-rrd-trust` is the digest
  //     the trust is pinned to; when the fresh page has another one, or none where there was
  //     one, or one where there was none, an administrator's consent was given to other
  //     content and the shield in the heading is wrong, so the page is drawn anew.
  var TRUSTED_SRCDOC = 'data-rrd-trusted-srcdoc';
  var TRUSTED_SANDBOX = 'data-rrd-trusted-sandbox';
  var TRUST_DIGEST = 'data-rrd-trust';

  function adoptTrust(frame, fresh) {
    var offered = fresh.getAttribute(TRUSTED_SRCDOC);
    if (offered !== null) {
      frame.setAttribute(TRUSTED_SRCDOC, offered);
      frame.setAttribute(TRUSTED_SANDBOX, fresh.getAttribute(TRUSTED_SANDBOX) || '');
    } else {
      frame.removeAttribute(TRUSTED_SRCDOC);
      frame.removeAttribute(TRUSTED_SANDBOX);
      frame.rrdTrustedRun = false;
    }
    var sandbox = frame.rrdTrustedRun ? frame.getAttribute(TRUSTED_SANDBOX)
                                      : (fresh.getAttribute('sandbox') || 'allow-scripts');
    frame.setAttribute('sandbox', sandbox);
  }

  function runTrusted(button) {
    var wrapper = button.closest ? button.closest('.reporter-trusted-report') : null;
    var frame = wrapper ? wrapper.querySelector(FRAME_SELECTOR) : null;
    if (!frame || frame.getAttribute(TRUSTED_SRCDOC) === null) { return; }
    frame.rrdTrustedRun = true;
    resetDocumentState(frame);
    frame.setAttribute('sandbox', frame.getAttribute(TRUSTED_SANDBOX));
    frame.setAttribute('srcdoc', frame.getAttribute(TRUSTED_SRCDOC));
    wrapper.removeChild(button.parentNode);
    // The shield is in the heading of this frame's block, or of the template's page. A page
    // with a frame per issue keeps the bar on each frame that does not run yet.
    var shield = (wrapper.closest('.mypage-box') || document).querySelector('.reporter-trust-shield[hidden]');
    if (shield) { shield.hidden = false; }
  }

  $(document).on('click', 'button.reporter-trusted-run', function (event) {
    event.preventDefault();
    runTrusted(this);
  });

  // Core gives a `title` its tooltip when the page loads. A block that is drawn again, after a
  // change of its settings, comes later: its shield gets one when it is first pointed at.
  $(document).on('mouseenter focusin', '.reporter-trust-shield', function () {
    if ($(this).tooltip('instance')) { return; }
    window.setupHoverTooltips(this.parentNode);
    $(this).tooltip('open');
  });

  // A touch screen has no pointing at something: there a tap shows the text, and on a shield
  // that is a link the next tap follows it. The text stays until the focus leaves the shield:
  // a browser sends the pointer away right after a tap, which would close it unread.
  $(document).on('touchstart', '.reporter-trust-shield', function () {
    $(this).data('rrdTold', this.hasAttribute('aria-describedby'));
  });
  $(document).on('click', '.reporter-trust-shield', function (event) {
    if ((event.originalEvent || {}).pointerType !== 'touch' || $(this).data('rrdTold')) { return; }
    event.preventDefault();
    this.focus();
    $(this).tooltip('open').off('mouseleave');
  });

  function rerun(frame) {
    resetDocumentState(frame);
    frame.setAttribute('srcdoc', frame.getAttribute('srcdoc') || '');
  }

  // A frame is found again by the identity the SERVER put on it (`data-rrd-key`: the template
  // and the record it shows), never by where it sits. Position cannot tell that the first of
  // three per-issue sections stopped matching: the second moves up, and a position match hands
  // its document to the first. Anything but exactly one frame with that key, here and in the
  // fetched page, refuses the refresh; the reader reloads the page.
  function refreshFromPage(frame, state) {
    var key = frame.getAttribute(KEY_ATTRIBUTE);
    if (!key) { warn('refresh refused: this report has no identity; reload the page', frame); return; }
    if (framesWithKey(document, key).length !== 1) {
      warn('refresh refused: this report is not the only one with its identity; reload the page', frame);
      return;
    }
    if (typeof window.DOMParser !== 'function') { rerun(frame); return; }

    state.busy = true;
    var request = new window.XMLHttpRequest();
    request.open('GET', window.location.href.split('#')[0], true);
    request.timeout = 30000;
    request.ontimeout = function () { state.busy = false; warn('refresh failed: the page did not answer', frame); };
    request.setRequestHeader('Accept', 'text/html');
    request.onload = function () {
      state.busy = false;
      if (request.status !== 200) { warn('refresh failed: the page answered ' + request.status, frame); return; }
      var doc = new window.DOMParser().parseFromString(request.responseText, 'text/html');
      var matches = framesWithKey(doc, key);
      var srcdoc = matches.length === 1 ? matches[0].getAttribute('srcdoc') : null;
      if (srcdoc === null || srcdoc === undefined) {
        warn('refresh failed: this report is no longer on the page; reload the page', frame);
        return;
      }
      if (frame.getAttribute(TRUST_DIGEST) !== matches[0].getAttribute(TRUST_DIGEST)) {
        window.location.reload();
        return;
      }
      resetDocumentState(frame);
      adoptTrust(frame, matches[0]);
      frame.setAttribute('srcdoc', frame.rrdTrustedRun ? frame.getAttribute(TRUSTED_SRCDOC) : srcdoc);
    };
    request.onerror = function () {
      state.busy = false;
      warn('refresh failed: the page could not be reached');
    };
    request.send();
  }

  // ONE BUDGET FOR THE PAGE, not one per frame: a refresh re-renders the whole page on the
  // server, so per-frame budgets made N widgets cost up to 50 x N page renders (independent
  // review). The state lives on the window object this script already guards itself with.
  //
  // AND A REFRESH NEEDS THE READER, like a link, or a dialog of this report that closed in
  // the last ten seconds (the edit-then-refresh flow). The first version allowed a timer: an
  // XHR every few minutes is activity to Redmine, so a dashboard left open would have kept an
  // idle session alive past the administrator's session timeout.
  function pageRefreshState() {
    return window.rrdRefreshState || (window.rrdRefreshState = { busy: false, count: 0 });
  }

  function handleRefresh(frame) {
    var state = pageRefreshState();
    if (state.busy) { warn('refresh refused: one is already running', frame); return; }
    if (state.count >= MAX_REFRESHES) {
      warn('refresh refused: ' + MAX_REFRESHES + ' already on this page', frame);
      return;
    }
    if (!take(window.rrdRefreshState, 'refresh', REFRESH_BURST, REFRESH_PER_SECOND)) {
      warn('refresh refused: too many in a short time', frame);
      return;
    }
    var afterDialog = frame.rrdDialogClosedAt && now() - frame.rrdDialogClosedAt <= AFTER_DIALOG_MS;
    if (!afterDialog && !activated(frame)) {
      warn('refresh refused: it did not follow a click or a key press in the report', frame);
      return;
    }
    state.count += 1;
    if (frame.getAttribute('data-rrd-refresh') === 'page') {
      refreshFromPage(frame, state);
    } else {
      rerun(frame);
    }
  }

  // ------------------------------------------------------------------------------------
  // BUILD H1 (2026-12-14) — PER-USER STATE, THE PARENT HALF.
  //
  // The frame is an opaque origin: no cookies, no localStorage, and that stays. A template
  // that wants to remember something for this reader (a column layout, starred rows) ASKS:
  //
  //   { rrdState: { op: 'get'|'set'|'delete'|'list', key: <string>, value: <JSON>, id: <id> } }
  //
  // and gets exactly one answer, posted to THAT frame's window and no other:
  //
  //   { rrdStateResult: { id: <id>, ok: <bool>, value: <JSON>, error: <code> } }
  //
  // WHAT MAKES IT SAFE, all of it on this side of the boundary:
  //
  //   * WHO. `frameFor` (object identity), as for every other bridge message.
  //   * WHICH BLOCK. The frame element's `data-rrd-state`, the endpoint URL with the block's
  //     identity in its query, written by the SERVER into this page. The report can neither
  //     read nor change it. No attribute (a share link, a PDF, the preview, an anonymous
  //     reader) answers `unavailable` without a request. The server derives the scope again
  //     from that identity and checks the reader may see the block; nothing the frame sends
  //     names a scope, a user or a URL.
  //   * WHAT. `op` from a closed list; `key` matches the server's own pattern; `value` is
  //     whatever `JSON.stringify` makes of it, at most STATE_MAX_VALUE characters. It is
  //     DATA: stored as JSON, returned as JSON, never put into the page.
  //   * HOW OFTEN. A token bucket per frame for reads and another for writes, and at most
  //     STATE_MAX_PENDING requests in flight per frame. The server limits writes per user too.
  //   * CSRF. Writes carry the page's own token; the frame never sees it.
  var STATE_OPS = { get: 'GET', set: 'PUT', 'delete': 'DELETE', list: 'GET' };
  var STATE_KEY = /^[a-z0-9][a-z0-9_.-]{0,63}$/;
  var STATE_MAX_VALUE = 16 * 1024;
  var STATE_MAX_ID = 64;
  var STATE_READ_BURST = 20;
  var STATE_READ_PER_SECOND = 10;
  var STATE_WRITE_BURST = 10;
  var STATE_WRITE_PER_SECOND = 2;
  var STATE_MAX_PENDING = 8;
  var STATE_TIMEOUT_MS = 15000;
  var STATE_PATH = 'reporter_dashboards/user_state';

  function replyState(frame, id, ok, value, error) {
    if (!frame.contentWindow) { return; }
    var result = { id: id, ok: ok };
    if (ok) { result.value = value === undefined ? null : value; } else { result.error = error; }
    frame.contentWindow.postMessage({ rrdStateResult: result }, '*');
  }

  // The endpoint for this frame, or null. Re-checked rather than trusted, although the server
  // wrote it: same origin, under Redmine's root, exactly the state path.
  function stateUrl(frame) {
    var raw = frame.getAttribute('data-rrd-state');
    var root = siteRoot(frame);
    if (!raw || !root || typeof window.URL !== 'function') { return null; }
    var url;
    try {
      url = new window.URL(raw, window.location.href);
    } catch (e) {
      return null;
    }
    if (url.origin !== window.location.origin || url.pathname !== root + STATE_PATH) { return null; }
    return url;
  }

  function stateId(id) {
    if (typeof id === 'number' && isFinite(id)) { return id; }
    if (typeof id === 'string' && id.length <= STATE_MAX_ID) { return id; }
    return undefined;
  }

  function csrfToken() {
    var meta = document.querySelector('meta[name="csrf-token"]');
    return meta ? meta.getAttribute('content') : null;
  }

  function sendState(frame, id, op, url, body) {
    var state = frame.rrdState || (frame.rrdState = { pending: 0 });
    state.pending += 1;
    var done = false;
    function finish(ok, value, error) {
      if (done) { return; }
      done = true;
      state.pending -= 1;
      replyState(frame, id, ok, value, error);
    }

    var request = new window.XMLHttpRequest();
    request.open(STATE_OPS[op], url.href, true);
    request.timeout = STATE_TIMEOUT_MS;
    request.setRequestHeader('Accept', 'application/json');
    request.setRequestHeader('X-Requested-With', 'XMLHttpRequest');
    if (STATE_OPS[op] !== 'GET') {
      var token = csrfToken();
      if (token) { request.setRequestHeader('X-CSRF-Token', token); }
    }
    if (body !== null) { request.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded'); }
    request.ontimeout = function () { finish(false, null, 'timeout'); };
    request.onerror = function () { finish(false, null, 'failed'); };
    request.onload = function () {
      var answer = null;
      try {
        answer = JSON.parse(request.responseText);
      } catch (e) {
        answer = null;
      }
      if (answer && answer.ok === true) {
        finish(true, answer.value, null);
      } else if (answer && typeof answer.error === 'string') {
        finish(false, null, answer.error);
      } else {
        finish(false, null, request.status === 401 || request.status === 403 || request.status === 404 ? 'unavailable' : 'failed');
      }
    };
    request.send(body);
  }

  function handleState(frame, message) {
    if (!message || typeof message !== 'object') { return; }
    var id = stateId(message.id);
    var op = message.op;
    if (typeof op !== 'string' || !Object.prototype.hasOwnProperty.call(STATE_OPS, op)) {
      replyState(frame, id, false, null, 'invalid_request');
      return;
    }

    var url = stateUrl(frame);
    if (!url) { replyState(frame, id, false, null, 'unavailable'); return; }

    var write = op === 'set' || op === 'delete';
    var allowed = write ? take(frame, 'state-write', STATE_WRITE_BURST, STATE_WRITE_PER_SECOND)
                        : take(frame, 'state-read', STATE_READ_BURST, STATE_READ_PER_SECOND);
    if (!allowed) { replyState(frame, id, false, null, 'rate_limited'); return; }
    if (frame.rrdState && frame.rrdState.pending >= STATE_MAX_PENDING) {
      replyState(frame, id, false, null, 'rate_limited');
      return;
    }

    var body = null;
    if (op !== 'list') {
      if (typeof message.key !== 'string' || !STATE_KEY.test(message.key)) {
        replyState(frame, id, false, null, 'invalid_key');
        return;
      }
      url.pathname += '/value';
      url.searchParams.set('state_key', message.key);
    }
    if (op === 'set') {
      var json;
      try {
        json = JSON.stringify(message.value);
      } catch (e) {
        json = undefined;
      }
      if (typeof json !== 'string') { replyState(frame, id, false, null, 'invalid_value'); return; }
      if (json.length > STATE_MAX_VALUE) { replyState(frame, id, false, null, 'value_too_large'); return; }
      body = 'value=' + encodeURIComponent(json);
    }
    sendState(frame, id, op, url, body);
  }

  // BUILD H3 (2026-12-14) — REDMINE'S OWN ISSUE CONTEXT MENU, ON A RIGHT-CLICK IN A REPORT.
  //
  // core's `context_menu.js` cannot run in the frame (opaque origin, no jQuery, no session), so
  // the PAGE shows it:
  //
  //   { rrdContextMenu: { ids: [<issue ids>], x: <clientX>, y: <clientY> } }   open it
  //   { rrdContextMenuHide: true }                                            close it
  //
  // and the report gets `{ rrdContextMenuResult: { shown: <bool> } }` back once the menu is
  // up, or is not going to be, so it can fall back to its own menu or the browser's.
  //
  // WHAT THE FRAME CONTROLS: the issue ids, and a point INSIDE ITS OWN RECTANGLE (clamped to
  // it, so a report cannot place the menu over the rest of the page). WHAT IT DOES NOT:
  //   * the URL: server-rendered on the frame (`data-rrd-context-menu`, written by
  //     `ReportFrame.frame` for a signed-in reader on a surface that can show the menu) and
  //     checked again with `allowedUrl`; a frame without it gets `shown: false`;
  //   * what is offered: Redmine's `ContextMenus::IssuesController` decides, for the reader,
  //     from the ids (it refuses ids the reader cannot see). Nothing here widens that.
  //   * the way back: `back_url` is the server-rendered page (`data-rrd-back-url`).
  // Same gate as a link: the reader must be working in THIS report (focus plus a fresh
  // activation; a right-click is a mouse press) and the rate is bounded. More than
  // MENU_MAX_IDS ids is refused whole, never cut, so the menu never offers a bulk action on a
  // set the report did not mean.
  var MENU_MAX_IDS = 200;
  var MENU_MAX_ID = 2147483647;
  var MENU_BURST = 4;
  var MENU_PER_SECOND = 2;
  var MENU_HIDE_BURST = 20;
  var MENU_HIDE_PER_SECOND = 10;
  var MENU_TIMEOUT_MS = 8000;
  var MENU_FORM_ID = 'rrd-context-menu-form';
  // The menu ignores the pointer for this long after it appears; see `showContextMenu`.
  var MENU_GUARD_MS = 500;

  function menuReply(frame, shown) {
    if (frame.contentWindow) {
      frame.contentWindow.postMessage({ rrdContextMenuResult: { shown: shown === true } }, '*');
    }
  }

  // The ids as a list of distinct positive integers, or null (not a list, empty, too many,
  // or an element that is not a plain positive integer: a string, a float, 0, NaN, a boolean).
  function menuIds(raw) {
    if (!Array.isArray(raw) || raw.length === 0 || raw.length > MENU_MAX_IDS) { return null; }
    var seen = {};
    var ids = [];
    for (var index = 0; index < raw.length; index += 1) {
      var id = raw[index];
      if (typeof id !== 'number' || id % 1 !== 0 || id < 1 || id > MENU_MAX_ID) { return null; }
      if (!seen[id]) { seen[id] = true; ids.push(id); }
    }
    return ids;
  }

  function menuMenuElement() {
    return document.getElementById('context-menu');
  }

  function menuVisible() {
    var menu = menuMenuElement();
    return !!menu && menu.style.display !== 'none' && menu.innerHTML !== '';
  }

  function hideMenu() {
    if (menuVisible() && typeof window.contextMenuHide === 'function') { window.contextMenuHide(); }
  }

  // A fresh form each time: jQuery caches `.data('cm-url')` on first read, so reusing one
  // would keep an old URL, and rebuilding it costs nothing. The page has at most one.
  function menuForm(url, backUrl, ids) {
    var old = document.getElementById(MENU_FORM_ID);
    if (old && old.parentNode) { old.parentNode.removeChild(old); }
    var form = document.createElement('form');
    form.id = MENU_FORM_ID;
    form.hidden = true;
    form.setAttribute('data-cm-url', url);
    function field(name, value) {
      var input = document.createElement('input');
      input.type = 'hidden';
      input.name = name;
      input.value = String(value);
      form.appendChild(input);
      return input;
    }
    for (var index = 0; index < ids.length; index += 1) { field('ids[]', ids[index]); }
    if (backUrl) { field('back_url', backUrl); }
    document.body.appendChild(form);
    return form.querySelector('input');
  }

  function menuBackUrl(frame, root) {
    var raw = frame.getAttribute('data-rrd-back-url');
    if (typeof raw !== 'string' || raw.length > MAX_URL_LENGTH || raw.charAt(0) !== '/' || raw.charAt(1) === '/') {
      return null;
    }
    return allowedUrl(window.location.origin + raw, root).refused ? null : raw;
  }

  function showContextMenu(frame, spec) {
    var root = siteRoot(frame);
    var raw = frame.getAttribute('data-rrd-context-menu');
    var ids = spec && typeof spec === 'object' ? menuIds(spec.ids) : null;
    var x = spec ? spec.x : undefined;
    var y = spec ? spec.y : undefined;

    if (!raw || raw.charAt(0) !== '/' || raw.charAt(1) === '/') {
      warn('context menu refused: this report cannot show it here', frame);
      return false;
    }
    var target = allowedUrl(window.location.origin + raw, root);
    if (target.refused) {
      warn('context menu refused, ' + target.refused, frame);
      return false;
    }
    if (!ids) {
      warn('context menu refused: ids must be 1 to ' + MENU_MAX_IDS + ' positive integers', frame);
      return false;
    }
    if (typeof x !== 'number' || typeof y !== 'number' || !isFinite(x) || !isFinite(y)) {
      warn('context menu refused: x and y must be numbers', frame);
      return false;
    }
    if (typeof window.contextMenuShow !== 'function' || !menuMenuElement()) {
      warn('context menu refused: Redmine\'s context menu is not on this page', frame);
      return false;
    }
    var rect = frame.getBoundingClientRect();
    if (!(rect.width > 0 && rect.height > 0)) { return false; }

    var clientX = rect.left + Math.min(Math.max(x, 0), rect.width);
    var clientY = rect.top + Math.min(Math.max(y, 0), rect.height);
    var input = menuForm(target.href, menuBackUrl(frame, root), ids);
    var synthetic = {
      pageX: clientX + (window.pageXOffset || 0),
      pageY: clientY + (window.pageYOffset || 0),
      clientX: clientX,
      clientY: clientY,
      target: input,
      preventDefault: function () {},
      stopPropagation: function () {}
    };

    // One answer per request, whichever comes first: the request finishing (core's `success`
    // has already filled and positioned the menu by the time `ajaxComplete` runs), or the
    // timeout. A newer request answers the older one `false`.
    var state = pageMenuState();
    // ONE REQUEST AT A TIME for the whole page (independent review): core's request cannot be
    // aborted, so a second one would let a late first answer repaint the menu at the wrong
    // place and for the wrong ids. A refused one is answered `false` like any other.
    if (state.finish) {
      warn('context menu refused: one is already being fetched', frame);
      return false;
    }
    var done = false;
    var timer = null;
    function finish(shown) {
      if (done) { return; }
      done = true;
      window.clearTimeout(timer);
      $(document).off('ajaxComplete', onComplete);
      if (state.finish === finish) { state.finish = null; }
      if (shown) {
        state.owner = frame;
        guardMenu();
      }
      menuReply(frame, shown);
    }
    function onComplete(event, xhr, settings) {
      // The URL WITHOUT ITS QUERY. A `get` request has the serialised form appended to
      // `settings.url` by jQuery (`...context_menu?ids%5B%5D=1`), a `post` does not, and which
      // one core's `contextMenuShow` sends is core's business. The path stays strict.
      if (!settings || String(settings.url).split(/[?#]/)[0] !== target.href) { return; }
      finish(xhr.status >= 200 && xhr.status < 300 && menuVisible());
    }
    $(document).on('ajaxComplete', onComplete);
    timer = window.setTimeout(function () { finish(false); }, MENU_TIMEOUT_MS);
    state.finish = finish;

    try {
      window.contextMenuShow(synthetic);
      // Keyboard focus stays in the frame after a right-click in it, and then Escape goes to
      // the frame and never reaches this page. The menu belongs to the page, so focus goes
      // there. A later click in the report takes it back (`activated` asks for that).
      if (typeof frame.blur === 'function') { frame.blur(); }
      if (typeof window.focus === 'function') { window.focus(); }
    } catch (e) {
      warn('context menu failed: ' + (e && e.message ? e.message : e), frame);
      finish(false);
    }
    return true;
  }

  // CLICK-THROUGH GUARD (independent review). A report can place the menu at a point of its
  // choosing under the reader's pointer, at a moment of its choosing (a reader who has just
  // clicked anywhere in the report holds a fresh activation), and a menu entry is a one-click
  // change to issues. So for MENU_GUARD_MS after it appears the menu does not take the pointer:
  // a reader who meant to open it sees it before a click can land on an entry. A real
  // right-click is not slowed down.
  function guardMenu() {
    var menu = menuMenuElement();
    if (!menu || !menu.style) { return; }
    menu.style.pointerEvents = 'none';
    window.setTimeout(function () { menu.style.pointerEvents = ''; }, MENU_GUARD_MS);
  }

  function pageMenuState() {
    return window.rrdContextMenuState || (window.rrdContextMenuState = { finish: null, owner: null });
  }

  function handleContextMenuMessage(frame, data) {
    if (data.rrdContextMenuHide === true) {
      // Only the report that opened the menu closes it (independent review): any report could
      // otherwise keep every other menu on the page shut, core's own on the time-log block
      // included.
      var state = pageMenuState();
      if (state.owner === frame && take(frame, 'menu-hide', MENU_HIDE_BURST, MENU_HIDE_PER_SECOND)) {
        hideMenu();
      }
      return;
    }
    var started = gate(frame, 'menu', MENU_BURST, MENU_PER_SECOND) &&
                  showContextMenu(frame, data.rrdContextMenu);
    // Started: `showContextMenu` answers when the request ends. Otherwise answer now.
    if (!started) { menuReply(frame, false); }
  }

  // The page's own ways to close it. core already hides it on a click in the page; the rest
  // is added here, once. Clicks and keys INSIDE the frame never reach this page, which is why
  // a report sends `rrdContextMenuHide` on its own clicks (docs/template-authoring.md).
  function initContextMenuHiding() {
    if (!window.addEventListener || !document || typeof document.addEventListener !== 'function' ||
        window.rrdContextMenuHidingReady) {
      return;
    }
    window.rrdContextMenuHidingReady = true;

    function inMenu(node) {
      var menu = menuMenuElement();
      return !!menu && !!node && typeof menu.contains === 'function' && menu.contains(node);
    }
    document.addEventListener('click', function (event) {
      if (!inMenu(event.target)) { hideMenu(); }
    }, true);
    document.addEventListener('keydown', function (event) {
      if (event.key === 'Escape' || event.key === 'Esc') { hideMenu(); }
    }, true);
    window.addEventListener('scroll', function (event) {
      if (!inMenu(event.target)) { hideMenu(); }
    }, true);
    window.addEventListener('resize', hideMenu);
  }
  initContextMenuHiding();

  function initReportFrameMessages() {
    if (!window.addEventListener || window.rrdFrameAutoHeightReady) {
      return;
    }
    window.rrdFrameAutoHeightReady = true;

    window.addEventListener('message', function (event) {
      var data = event.data;
      if (!data || typeof data !== 'object') {
        return;
      }

      var frame = frameFor(event.source);
      if (!frame) {
        return;
      }

      if (data.rrdFrameHeight !== undefined) {
        var height = data.rrdFrameHeight;
        if (typeof height === 'number' && isFinite(height) && height > 0) {
          applyHeight(frame, height);
        }
      } else if (data.rrdOpen !== undefined) {
        handleOpen(frame, data);
      } else if (data.rrdDialog !== undefined) {
        handleDialog(frame, data);
      } else if (data.rrdRefresh === true) {
        handleRefresh(frame);
      } else if (data.rrdState !== undefined) {
        handleState(frame, data.rrdState);
      } else if (data.rrdContextMenu !== undefined || data.rrdContextMenuHide === true) {
        handleContextMenuMessage(frame, data);
      }
    });
  }

  // THE LISTENER IS INSTALLED AT PARSE TIME, not on ready. Waiting for ready is what made
  // the first version lose the dashboard's message about half the time: the frame's own
  // document finishes first often enough for it to be a coin toss, and a lost message is a
  // frame stuck at its CSS floor with nothing in any log.
  initReportFrameMessages();

  // UX DECISION 4 — THE OPTIONS TOGGLE OF A REPORT WIDGET fetches its form over
  // XHR (`report_settings.js.erb` inserts it, or shows/hides it once it is there). Two guards
  // the server cannot give (independent review of build 2):
  //   * ONE REQUEST AT A TIME per toggle. A double click sent two; the second answer found the
  //     form the first had just inserted and hid it again.
  //   * A REFUSAL IS NOT SILENT. A 403/404 (the widget was removed, the permission withdrawn,
  //     the tab deleted) used to do nothing at all; the page is reloaded instead, so the reader
  //     sees the dashboard as it now is.
  // INSTALLED ONCE: My page includes this file per report block and again after a save, and a
  // second copy of the first guard would take the first one's mark for a request and stop it.
  function initOptionsToggle() {
    if (window.rrdOptionsToggleReady) {
      return;
    }
    window.rrdOptionsToggleReady = true;

    var OPTIONS = 'a.reporter-report-options';
    $(document).on('ajax:beforeSend', OPTIONS, function () {
      var $link = $(this);
      if ($link.data('rrdLoading')) { return false; }
      $link.data('rrdLoading', true);
      return true;
    });
    $(document).on('ajax:complete', OPTIONS, function () {
      $(this).removeData('rrdLoading');
    });
    $(document).on('ajax:error', OPTIONS, function () {
      window.location.reload();
    });
  }
  initOptionsToggle();

  $(document).ready(function () {
    initSettingsToggle();
    requestHeights();
  });

  // And once more after everything has loaded: a frame inserted by the settings form's AJAX
  // save has no message of its own that this page has heard.
  $(window).on('load', requestHeights);
}(jQuery));
