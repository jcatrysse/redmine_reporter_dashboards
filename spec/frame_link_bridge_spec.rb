# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'

require_relative 'spec_helper'
require_relative '../lib/redmine_reporter_dashboards/report_frame'

# BUILD A (2026-12-12) — THE LINK BRIDGE, BOTH HALVES, DRIVEN WITH HOSTILE INPUT.
#
# The report frame is `sandbox="allow-scripts"` and cannot open anything itself. It posts
# `{ rrdOpen }`, `{ rrdDialog }` or `{ rrdRefresh }` to the page, and the page decides. The
# PAGE is the control, because a template is code (INV-9) and can post any message it likes;
# so the examples that matter most here are the ones a browser would never send on its own:
# `javascript:`, another host, a lookalike host, a sub-URI escape, encoded dot segments, a
# message from a window that is not one of ours, a flood.
#
# Node and a stub DOM, as `frame_auto_height_spec.rb` does it and for its reason: a system
# test proves the happy path in one browser and cannot send a forged message. URLs are parsed
# by node's WHATWG `URL`, the same standard the browser's parser implements; the browser runs
# are recorded in `docs/template-support-2026-12/a-links/` and the system test.
#
# NAMESPACED: a constant inside `RSpec.describe` lands on `Object`.
module FrameLinkBridgeSpecSupport
  PARENT_PATH = File.expand_path('../assets/javascripts/redmine_reporter_dashboards.js', __dir__)
  CHART_BOOT_PATH = File.expand_path('../assets/javascripts/chart_boot.js', __dir__)

  def self.child_script
    RedmineReporterDashboards::ReportFrame::LINK_BRIDGE_SCRIPT
      .sub(/\A\s*<script>/, '').sub(%r{</script>\s*\z}, '')
  end
end

RSpec.describe 'the report frame link bridge' do
  before do
    unless system('command -v node > /dev/null 2>&1')
      skip 'node is not on PATH, so the link bridge is UNVERIFIED here rather than green'
    end
  end

  def node(script)
    Dir.mktmpdir('rrd-link-bridge') do |dir|
      path = File.join(dir, 'run.js')
      File.write(path, script, encoding: 'UTF-8')
      out, err, status = Open3.capture3('node', path)
      raise "node failed: #{err}" unless status.success?

      JSON.parse(out.lines.last)
    end
  end

  # ------------------------------------------------------------------ the parent half

  ORIGIN = 'http://redmine.example.net'

  # `root:` is the frame's `data-rrd-root` (nil: absent). `setup` runs before the messages,
  # `messages` is a JS array whose entries are messages, or `{ advance: ms }`.
  def parent(messages, root: '/', setup: '', refresh: nil, opened: 'window', key: 'template-7:combined')
    attributes = { 'data-rrd-refused' => 'Not opened:' }
    attributes['data-rrd-root'] = root if root
    attributes['data-rrd-refresh'] = refresh if refresh
    attributes['data-rrd-key'] = key if key

    node(<<~JS)
      var listeners = {};
      var clock = 1000000;
      var timers = [];
      var out = { nav: [], opens: [], warns: [], posted: [], modal: [], notes: [], xhr: [] };
      global.Date = function () { return { getTime: function () { return clock; } }; };

      function element(tag) {
        return { tagName: tag, style: {}, attributes: {}, className: '',
                 setAttribute: function (n, v) { if (n === 'srcdoc') { out.srcdocWrites = (out.srcdocWrites || 0) + 1; } this.attributes[n] = String(v); },
                 getAttribute: function (n) { return this.attributes.hasOwnProperty(n) ? this.attributes[n] : null; },
                 removeAttribute: function (n) { delete this.attributes[n]; } };
      }

      var frame = element('iframe');
      frame.attributes = #{JSON.generate(attributes.merge('srcdoc' => '<p>old</p>', 'title' => 'Report output'))};
      frame.contentWindow = { postMessage: function (m) { out.posted.push(m); } };
      frame.parentNode = {
        insertBefore: function (node) { node.parentNode = this; out.notes.push(node); },
        removeChild: function (node) { node.parentNode = null; }
      };
      frame.nextSibling = null;
      frame.parentNode.nodeType = 1;
      frame.parentNode.id = 'reporter-block-report_by_issues';
      frame.parentNode.querySelectorAll = function () { return [frame]; };
      var other = { postMessage: function () {} };

      // The reader is working in the report unless an example says otherwise: it holds the
      // focus. (`activated` also asks `navigator.userActivation`, absent here unless set.)
      global.document = {
        querySelectorAll: function () { return [frame]; },
        createElement: element,
        activeElement: frame
      };
      var location = { origin: '#{ORIGIN}', assign: function (u) { out.nav.push(['assign', u]); } };
      Object.defineProperty(location, 'href', {
        get: function () { return '#{ORIGIN}/projects/demo/reporter?tab=4#x'; },
        set: function (u) { out.nav.push(['href', u]); }
      });
      var openedWindow = { opener: 'parent', location: {} };
      Object.defineProperty(openedWindow.location, 'href', { set: function (u) { out.nav.push(['tab', u, openedWindow.opener]); } });

      function FakeXHR() { out.xhr.push(this); this.headers = {}; }
      FakeXHR.prototype.open = function (method, url) { this.method = method; this.url = url; };
      FakeXHR.prototype.setRequestHeader = function (n, v) { this.headers[n] = v; };
      FakeXHR.prototype.send = function () { this.sent = true; };

      global.window = {
        addEventListener: function (name, fn) { (listeners[name] = listeners[name] || []).push(fn); },
        setTimeout: function (fn, ms) { timers.push({ fn: fn, at: clock + ms }); return timers.length; },
        location: location,
        URL: URL,
        navigator: {},
        console: { warn: function (t) { out.warns.push(t); } },
        open: function (url, target) {
          out.opens.push([url, target]);
          return #{opened == 'window' ? 'openedWindow' : 'null'};
        },
        innerWidth: 1440,
        innerHeight: 1000,
        XMLHttpRequest: FakeXHR,
        DOMParser: function () {
          // The fetched page: one fake frame per `data-srcdoc="..."` and optional
          // `data-key="..."` pair, in order.
          this.parseFromString = function (html) {
            var found = [];
            var pattern = /<i( data-key="([^"]*)")? data-srcdoc="([^"]*)"/g;
            var match;
            while ((match = pattern.exec(html))) {
              found.push((function (key, srcdoc) {
                // As a DOM element: an attribute the fake page does not carry is null.
                return { getAttribute: function (n) {
                  if (n === 'data-rrd-key') { return key === undefined ? null : key; }
                  return n === 'srcdoc' ? srcdoc : null;
                } };
              })(match[2], match[3]));
            }
            var plain = /data-srcdoc="([^"]*)"/.exec(html);
            if (!found.length && plain) {
              found.push({ getAttribute: function (n) {
                if (n === 'data-rrd-key') { return 'template-7:combined'; }
                return n === 'srcdoc' ? plain[1] : null;
              } });
            }
            return { querySelectorAll: function () { return found; } };
          };
        },
        showModal: function (id, width, title) { out.modal.push(['show', id, width]); modal.visible = true; }
      };

      var modal = { length: 1, visible: false, content: null, handlers: {},
                    is: function () { return this.visible; },
                    empty: function () { this.content = null; return this; },
                    append: function (el) { this.content = el; return this; },
                    one: function (name, fn) { this.handlers[name] = fn; return this; },
                    calls: [],
                    dialog: function (a, b) { this.calls.push([a, b]); if (a === 'close') { this.visible = false; } return this; } };
      var iframeLoads = [];
      global.jQuery = function (subject) {
        if (subject === '#ajax-modal') { return modal; }
        return { ready: function () {}, length: 0, val: function () {},
                 on: function (name, fn) { if (name === 'load') { iframeLoads.push(fn); } return this; } };
      };
      global.jQuery.fn = { dialog: function () {} };

      #{File.read(FrameLinkBridgeSpecSupport::PARENT_PATH, encoding: 'UTF-8')}

      #{setup}

      var F = frame.contentWindow;
      (#{messages}).forEach(function (message) {
        if (message.advance) {
          clock += message.advance;
          timers.filter(function (t) { return t.at <= clock && !t.done; })
                .forEach(function (t) { t.done = true; t.fn(); });
          return;
        }
        if (message.run) { message.run(); return; }
        (listeners.message || []).forEach(function (fn) { fn(message); });
      });

      out.notes = out.notes.map(function (n) { return { className: n.className, text: n.textContent, role: n.attributes.role }; });
      out.srcdoc = frame.getAttribute('srcdoc');
      out.dialogSrc = modal.content ? modal.content.src : null;
      out.modalCalls = modal.calls;
      out.xhr = out.xhr.map(function (x) { return { method: x.method, url: x.url, sent: !!x.sent }; });
      console.log(JSON.stringify(out));
    JS
  end

  def open_message(url, new_tab: false, source: 'F')
    "{ source: #{source}, data: { rrdOpen: #{JSON.generate(url)}, newTab: #{new_tab} } }"
  end

  # --- accepted ---

  it 'opens a same-origin Redmine URL in the same tab' do
    out = parent("[#{open_message("#{ORIGIN}/projects/demo/issues?set_filter=1")}]")

    expect(out['nav']).to eq([['assign', "#{ORIGIN}/projects/demo/issues?set_filter=1"]])
    expect(out['opens']).to be_empty
    expect(out['notes']).to be_empty
  end

  it 'opens a new tab with the opener cut, when the link asks for one' do
    out = parent("[#{open_message("#{ORIGIN}/issues/1", new_tab: true)}]")

    expect(out['opens']).to eq([['', '_blank']])
    expect(out['nav']).to eq([['tab', "#{ORIGIN}/issues/1", nil]])
  end

  it 'falls back to the same tab when no tab could be opened' do
    out = parent("[#{open_message("#{ORIGIN}/issues/1", new_tab: true)}]", opened: nil)

    expect(out['opens']).to eq([['', '_blank']])
    expect(out['nav']).to eq([['assign', "#{ORIGIN}/issues/1"]])
  end

  it 'opens a mailto: link through the location, never a tab' do
    out = parent("[#{open_message('mailto:team@example.net?subject=Open%20work', new_tab: true)}]")

    expect(out['nav']).to eq([['href', 'mailto:team@example.net?subject=Open%20work']])
    expect(out['opens']).to be_empty
  end

  it 'opens what the parser serialised, not the string that arrived' do
    out = parent("[#{open_message("HTTP://REDMINE.example.net:80/issues/../issues/1")}]")

    expect(out['nav']).to eq([['assign', "#{ORIGIN}/issues/1"]])
  end

  it 'accepts the root itself and paths under it on a sub-URI install' do
    out = parent("[#{open_message("#{ORIGIN}/redmine")}, { advance: 2000 }, " \
                 "#{open_message("#{ORIGIN}/redmine/issues/1")}]", root: '/redmine/')

    expect(out['nav']).to eq([['assign', "#{ORIGIN}/redmine"], ['assign', "#{ORIGIN}/redmine/issues/1"]])
  end

  # --- refused: every form the security review was asked to try ---

  REFUSED = [
    'javascript:alert(document.cookie)',
    'JavaScript:alert(1)',
    ' javascript:alert(1)',
    "java\tscript:alert(1)",
    "java\nscript:alert(1)",
    'jav&#x09;ascript:alert(1)',
    'data:text/html,<script>alert(1)</script>',
    "blob:#{ORIGIN}/0b8e6c2a-1d1f-4f53-9c6f-3f3a0a3d4e1b",
    'vbscript:msgbox(1)',
    'file:///etc/passwd',
    'ftp://redmine.example.net/x',
    'about:blank',
    'https://evil.example/',
    'https://redmine.example.net/',            # another scheme is another origin
    'http://redmine.example.net:8080/',        # another port
    '//evil.example/x',                        # protocol-relative
    '/issues',                                 # relative: the frame always sends absolute
    'issues/1',
    'http://redmine.example.net.evil.example/',
    'http://redmine.example.net@evil.example/',
    'http://user:secret@redmine.example.net/issues',
    'http://user@redmine.example.net/issues',
    'http://evil.example\\@redmine.example.net/',
    'http:\\\\evil.example/',
    'http://rеdmine.example.net/',             # Cyrillic е: punycode, another host
    'http://redmine.example.net%2f@evil.example/',
    "http://redmine.example.net/#{'a' * 9000}",
    ''
  ].freeze

  REFUSED.each do |url|
    it "refuses #{url[0, 60].inspect}, and says so under the frame" do
      out = parent("[#{open_message(url, new_tab: true)}]")

      expect(out['nav']).to be_empty
      expect(out['opens']).to be_empty
      expect(out['warns'].join).to include('refused')
      expect(out['notes'].size).to eq(1)
      expect(out['notes'].first['className']).to eq('warning reporter-link-refused')
      expect(out['notes'].first['text']).to start_with('Not opened:')
    end
  end

  it 'refuses a value that is not a string at all' do
    out = parent('[{ source: F, data: { rrdOpen: { toString: function () { return "' + ORIGIN + '/x"; } } } },' \
                 ' { source: F, data: { rrdOpen: 42 } }, { source: F, data: { rrdOpen: null } }]')

    expect(out['nav']).to be_empty
    expect(out['opens']).to be_empty
    expect(out['warns'].count { |w| w.include?('not a URL') }).to eq(3)
  end

  SUB_URI_ESCAPES = [
    'http://redmine.example.net/redmine-evil/x',
    'http://redmine.example.net/redmineevil',
    'http://redmine.example.net/other/issues',
    'http://redmine.example.net/',
    'http://redmine.example.net/redmine/../admin',
    'http://redmine.example.net/redmine/%2e%2e/admin',
    'http://redmine.example.net/redmine/%2E%2E/admin',
    'http://redmine.example.net/redmine/.%2e/admin',
    'http://redmine.example.net/REDMINE/issues',
    # Review F-2: encoded separators the URL parser leaves alone and a proxy may decode.
    'http://redmine.example.net/redmine/..%2fother/x',
    'http://redmine.example.net/redmine/..%2Fother/x',
    'http://redmine.example.net/redmine/..%5cother/x',
    'http://redmine.example.net/redmine/..;/other/x',
    'http://redmine.example.net/redmine/x%2e%2e/y'
  ].freeze

  SUB_URI_ESCAPES.each do |url|
    it "refuses #{url.sub('http://redmine.example.net', '')} when Redmine lives under /redmine/" do
      out = parent("[#{open_message(url)}]", root: '/redmine/')

      expect(out['nav']).to be_empty
      expect(out['notes'].size).to eq(1)
    end
  end

  # FAIL CLOSED. A frame whose page could not say where Redmine is opens nothing, not
  # "everything on this origin".
  it 'refuses a same-origin URL when the frame names no root, or a root that is not a path' do
    [nil, '', 'redmine/', '/redmine', '/a b/', '/x/../'].each do |root|
      attrs = root.nil? ? { root: nil } : { root: root }
      out = parent("[#{open_message("#{ORIGIN}/issues/1")}]", **attrs)
      expect(out['nav']).to be_empty, root.inspect
      expect(out['warns'].join).to include('no Redmine root'), root.inspect
    end
  end

  # WHO. Only one of our frames. Not a word in the console either: an unrelated window's
  # traffic is none of this page's business.
  it 'ignores a message from a window that is not one of our frames' do
    out = parent("[#{open_message("#{ORIGIN}/issues/1", source: 'other')}, " \
                 "#{open_message("#{ORIGIN}/issues/1", source: 'null')}, " \
                 "{ source: other, data: { rrdDialog: '#{ORIGIN}/issues/1' } }, " \
                 "{ source: other, data: { rrdRefresh: true } }]")

    expect(out['nav']).to be_empty
    expect(out['modal']).to be_empty
    expect(out['xhr']).to be_empty
    expect(out['warns']).to be_empty

    # THE SAME RUN, FROM OUR FRAME, DOES OPEN: without it this example passes on a page that
    # listens to nothing at all (it did, on the code before this build).
    out = parent("[#{open_message("#{ORIGIN}/issues/1", source: 'other')}, #{open_message("#{ORIGIN}/issues/1")}]")
    expect(out['nav']).to eq([['assign', "#{ORIGIN}/issues/1"]])
  end

  # WHEN. Where the browser can say there was no click, a report cannot move the page.
  it 'refuses to navigate or open a dialog without a recent user activation' do
    setup = 'window.navigator.userActivation = { isActive: false };'
    out = parent("[#{open_message("#{ORIGIN}/issues/1")}, { source: F, data: { rrdDialog: '#{ORIGIN}/issues/1' } }]",
                 setup: setup)

    expect(out['nav']).to be_empty
    expect(out['modal']).to be_empty
    expect(out['warns'].join).to include('did not follow a click')
  end

  # REVIEW F-1, THE MAJOR. The page's activation is the page's, not the report's: a click on an
  # empty part of the dashboard activated it, and a report posting on a timer moved the tab.
  # The report must also hold the focus.
  it 'refuses when the page was clicked but the report does not have the focus' do
    setup = 'window.navigator.userActivation = { isActive: true }; document.activeElement = { other: true };'
    out = parent("[#{open_message("#{ORIGIN}/issues/1")}, { source: F, data: { rrdDialog: '#{ORIGIN}/issues/1' } }, " \
                 '{ source: F, data: { rrdRefresh: true } }]', setup: setup, refresh: 'page')

    expect(out['nav']).to be_empty
    expect(out['modal']).to be_empty
    expect(out['xhr']).to be_empty
    expect(out['warns'].count { |w| w.include?('did not follow a click') }).to eq(3)
  end

  # And a report polling on a timer pays for every refused attempt, so the moment the reader
  # touches it the budget is already spent.
  it 'spends the budget on a refused attempt, so a timer cannot poll for free' do
    setup = 'document.activeElement = null;'
    poll = Array.new(10) { open_message("#{ORIGIN}/issues/1") }.join(',')
    out = parent("[#{poll}, { run: function () { document.activeElement = frame; } }, " \
                 "#{open_message("#{ORIGIN}/issues/1")}]", setup: setup)

    expect(out['nav']).to be_empty
    expect(out['warns'].join).to include('too many')
  end

  it 'navigates when the browser reports a user activation' do
    setup = 'window.navigator.userActivation = { isActive: true };'
    out = parent("[#{open_message("#{ORIGIN}/issues/1")}]", setup: setup)

    expect(out['nav']).to eq([['assign', "#{ORIGIN}/issues/1"]])
  end

  # HOW OFTEN. A flood is three navigations, then one a second.
  it 'bounds a flood of open requests per frame' do
    flood = Array.new(50) { |n| open_message("#{ORIGIN}/issues/#{n}") }.join(',')
    out = parent("[#{flood}, { advance: 2000 }, #{open_message("#{ORIGIN}/issues/99")}]")

    expect(out['nav'].size).to eq(4) # the burst of three, then one after two seconds
    # Twenty refusals are logged, then one line says the rest are not (review F-11).
    expect(out['warns'].count { |w| w.include?('too many') }).to eq(20)
    expect(out['warns'].last).to include('further refusals from this report are not logged')
    expect(out['warns'].size).to eq(21)
  end

  # REVIEW F-9: the note names the site, never the report's own string.
  it "names only the refused link's site under the frame, never the report's text" do
    out = parent("[#{open_message('https://evil.example/Your%20session%20expired%20call%20us')}, { advance: 2000 }, " \
                 "#{open_message('javascript:alert("Your session expired")')}]")

    expect(out['notes'].first['text']).to eq('Not opened: javascript:')
    out = parent("[#{open_message('https://evil.example/Your%20session%20expired%20call%20us')}]")
    expect(out['notes'].first['text']).to eq('Not opened: https://evil.example')
  end

  it 'clears the refusal note once a later link is opened' do
    out = parent("[#{open_message('https://evil.example/')}, " \
                 "{ run: function () { out.firstNote = out.notes[0].parentNode !== null; } }, " \
                 "#{open_message("#{ORIGIN}/issues/1")}]")

    expect(out['firstNote']).to be(true)
    expect(out['nav']).to eq([['assign', "#{ORIGIN}/issues/1"]])
  end

  # --- the dialog ---

  it "opens a Redmine page in core's modal, and tells the frame when it closes" do
    out = parent("[{ source: F, data: { rrdDialog: '#{ORIGIN}/issues/1' } }, " \
                 '{ run: function () { out.openSrc = modal.content.src; modal.handlers.dialogclose(); } }]')

    expect(out['modal']).to eq([['show', 'ajax-modal', '1100px']])
    expect(out['openSrc']).to eq("#{ORIGIN}/issues/1")
    expect(out['dialogSrc']).to be_nil # emptied on close: the page stops
    expect(out['posted']).to include({ 'rrdDialogClosed' => true })
    expect(out['nav']).to be_empty
  end

  it 'refuses a dialog of anything the link rule refuses, and of a mailto:' do
    ['javascript:alert(1)', 'https://evil.example/', "#{ORIGIN}.evil.example/", 'mailto:a@example.net',
     'data:text/html,x'].each do |url|
      out = parent("[{ source: F, data: { rrdDialog: #{JSON.generate(url)} } }]")
      expect(out['modal']).to be_empty, url
      expect(out['dialogSrc']).to be_nil, url
      expect(out['warns'].join).to include('dialog refused'), url
      expect(out['notes'].size).to eq(1), url
    end
  end

  # REVIEW F-6: an outside page must not sit in a dialog that looks like Redmine's.
  it 'closes the dialog when its page leaves this Redmine' do
    out = parent("[{ source: F, data: { rrdDialog: '#{ORIGIN}/issues/1' } }, " \
                 "{ run: function () { var f = modal.content; f.contentDocument = { body: {}, title: 'x', " \
                 "getElementById: function () { return null; }, addEventListener: function () {} }; " \
                 "f.contentWindow = { location: { origin: 'https://evil.example' } }; iframeLoads.forEach(function (h) { h(); }); } }]")

    expect(out['modalCalls']).to include(['close', nil])
    expect(out['warns'].join).to include('left this Redmine')
  end

  it 'keeps the dialog open on a page of this Redmine, titled by it' do
    out = parent("[{ source: F, data: { rrdDialog: '#{ORIGIN}/issues/1' } }, " \
                 "{ run: function () { var f = modal.content; f.contentDocument = { body: {}, title: 'Bug #1', " \
                 "getElementById: function () { return null; }, addEventListener: function () {} }; " \
                 "f.contentWindow = { location: { origin: '#{ORIGIN}' } }; iframeLoads.forEach(function (h) { h(); }); } }]")

    expect(out['modalCalls']).to eq([['option', 'title']])
    expect(out['warns']).to be_empty
  end

  # The edit-then-refresh flow: the dialog's own close is what lets the report refresh without
  # the focus, for ten seconds.
  it 'lets a report refresh just after its own dialog closed, and not later' do
    flow = "{ source: F, data: { rrdDialog: '#{ORIGIN}/issues/1' } }, " \
           '{ run: function () { modal.handlers.dialogclose(); document.activeElement = null; } }, ' \
           '{ advance: %d }, { source: F, data: { rrdRefresh: true } }'

    expect(parent("[#{format(flow, 2000)}]", refresh: 'page')['xhr'].size).to eq(1)
    expect(parent("[#{format(flow, 11_000)}]", refresh: 'page')['xhr'].size).to eq(0)
  end

  it 'opens one dialog at a time' do
    out = parent("[{ source: F, data: { rrdDialog: '#{ORIGIN}/issues/1' } }, { advance: 3000 }, " \
                 "{ source: F, data: { rrdDialog: '#{ORIGIN}/issues/2' } }]")

    expect(out['modal'].size).to eq(1)
    expect(out['dialogSrc']).to eq("#{ORIGIN}/issues/1")
    expect(out['warns'].join).to include('already open')
  end

  # --- refresh ---

  it 'runs the document again on a surface with no URL to ask (the preview)' do
    out = parent('[{ source: F, data: { rrdRefresh: true } }]')

    expect(out['xhr']).to be_empty
    expect(out['srcdoc']).to eq('<p>old</p>')
    expect(out['srcdocWrites']).to eq(1) # re-set, which is what makes the browser run it again
  end

  it 'fetches the page this frame is on and takes the same frame from it' do
    out = parent('[{ source: F, data: { rrdRefresh: true } }, ' \
                 '{ run: function () { var x = out.xhr[0]; x.status = 200; ' \
                 'x.responseText = \'<div data-srcdoc="&lt;p&gt;new&lt;/p&gt;"></div>\'.replace(/&lt;/g, "<").replace(/&gt;/g, ">"); ' \
                 'x.onload(); } }]', refresh: 'page')

    expect(out['xhr']).to eq([{ 'method' => 'GET', 'url' => "#{ORIGIN}/projects/demo/reporter?tab=4", 'sent' => true }])
    expect(out['srcdoc']).to eq('<p>new</p>')
  end

  it 'changes nothing when the page no longer holds this frame' do
    out = parent('[{ source: F, data: { rrdRefresh: true } }, ' \
                 '{ run: function () { var x = out.xhr[0]; x.status = 200; x.responseText = "<p>login</p>"; x.onload(); } }]',
                 refresh: 'page')

    expect(out['srcdoc']).to eq('<p>old</p>')
    expect(out['warns'].join).to include('no longer on the page')
  end

  # REVIEW (a96e0a8, part 1): a frame is found again by the identity the server put on it,
  # never by its position. Three sections, the first stops matching: the page now holds only
  # the second and third, and a position match would give the second one's document to the
  # first frame.
  def refreshed_page(html)
    "[{ source: F, data: { rrdRefresh: true } }, { run: function () { var x = out.xhr[0]; x.status = 200; " \
      "x.responseText = #{JSON.generate(html)}; x.onload(); } }]"
  end

  it 'takes the document of the frame with the same identity, wherever it now sits' do
    page = '<i data-key="template-7:Issue-2" data-srcdoc="two"></i><i data-key="template-7:combined" data-srcdoc="new"></i>'
    out = parent(refreshed_page(page), refresh: 'page')

    expect(out['srcdoc']).to eq('new')
  end

  it 'refuses to hand another section its document when this one is gone' do
    page = '<i data-key="template-7:Issue-2" data-srcdoc="two"></i><i data-key="template-7:Issue-3" data-srcdoc="three"></i>'
    out = parent(refreshed_page(page), refresh: 'page', key: 'template-7:Issue-1')

    expect(out['srcdoc']).to eq('<p>old</p>')
    expect(out['warns'].join).to include('no longer on the page')
  end

  it 'refuses when two frames of the fetched page claim the identity' do
    page = '<i data-key="template-7:combined" data-srcdoc="a"></i><i data-key="template-7:combined" data-srcdoc="b"></i>'
    out = parent(refreshed_page(page), refresh: 'page')

    expect(out['srcdoc']).to eq('<p>old</p>')
  end

  it 'refuses, without asking the server, a frame that carries no identity' do
    out = parent('[{ source: F, data: { rrdRefresh: true } }]', refresh: 'page', key: nil)

    expect(out['xhr']).to be_empty
    expect(out['srcdoc']).to eq('<p>old</p>')
    expect(out['warns'].join).to include('no identity')
  end

  # Coordinator follow-up: two widgets, one template. Their keys differ by place, so the second
  # one refreshes, and only the second takes the new document.
  it 'refreshes the second of two widgets that show one template, and only it' do
    setup = 'var second = element("iframe"); second.contentWindow = { postMessage: function () {} }; ' \
            'second.attributes = { "data-rrd-root": "/", "data-rrd-refresh": "page", srcdoc: "second-old", ' \
            '"data-rrd-key": "template-7@report_by_issues__2:combined" }; ' \
            'frame.attributes["data-rrd-key"] = "template-7@report_by_issues:combined"; ' \
            'global.document.querySelectorAll = function () { return [frame, second]; }; ' \
            'document.activeElement = second;'
    page = '<i data-key="template-7@report_by_issues:combined" data-srcdoc="first-new"></i>' \
           '<i data-key="template-7@report_by_issues__2:combined" data-srcdoc="second-new"></i>'
    out = parent("[{ source: second.contentWindow, data: { rrdRefresh: true } }, { run: function () { " \
                 "var x = out.xhr[0]; x.status = 200; x.responseText = #{JSON.generate(page)}; x.onload(); " \
                 'out.second = second.getAttribute("srcdoc"); } }]', refresh: 'page', setup: setup)

    expect(out['second']).to eq('second-new')
    expect(out['srcdoc']).to eq('<p>old</p>') # the first widget's frame is untouched
  end

  it 'refuses when two frames of this page share the identity' do
    setup = 'var twin = element("iframe"); twin.attributes = { "data-rrd-key": "template-7:combined" }; ' \
            'global.document.querySelectorAll = function () { return [frame, twin]; };'
    out = parent('[{ source: F, data: { rrdRefresh: true } }]', refresh: 'page', setup: setup)

    expect(out['xhr']).to be_empty
    expect(out['warns'].join).to include('not the only one')
  end

  # REVIEW (a96e0a8, part 1): a refreshed document starts from a clean layout state. The
  # lifetime write ceiling belongs to one document; the page's refresh budget (fifty) is what
  # bounds a template that refreshes in a loop.
  it 'lets the refreshed document resize again after the old one used its writes' do
    exhaust = 'frame.rrdHeight = { history: ["1px", "2px"], flips: 0, stopped: true, writes: 600, timer: null, pending: 9 };'
    page = '<i data-key="template-7:combined" data-srcdoc="new"></i>'
    out = parent("[#{refreshed_page(page).delete_prefix('[').delete_suffix(']')}, " \
                 '{ run: function () { out.state = JSON.parse(JSON.stringify(frame.rrdHeight)); } }]',
                 refresh: 'page', setup: exhaust)

    expect(out['state']).to include('stopped' => false, 'writes' => 0, 'flips' => 0, 'history' => [], 'pending' => nil)
  end

  it 'keeps a lifetime write ceiling that a refresh does not reset' do
    spent = 'frame.rrdHeight = { history: [], flips: 0, stopped: false, writes: 0, lifetime: 3000, timer: null, pending: null };'
    page = '<i data-key="template-7:combined" data-srcdoc="new"></i>'
    out = parent("[#{refreshed_page(page).delete_prefix('[').delete_suffix(']')}, " \
                 '{ source: F, data: { rrdFrameHeight: 500 } }, ' \
                 '{ run: function () { out.state = JSON.parse(JSON.stringify(frame.rrdHeight)); } }]',
                 refresh: 'page', setup: spent)

    expect(out['state']).to include('stopped' => true, 'writes' => 0)
  end

  it 'keeps the page-wide refresh limit when the height state is reset' do
    exhaust = 'frame.rrdHeight = { history: [], flips: 0, stopped: true, writes: 600, timer: null, pending: null };'
    paced = Array.new(60) { '{ advance: 6000 }, { source: F, data: { rrdRefresh: true } }' }.join(',')
    out = parent("[#{paced}]", setup: exhaust)

    expect(out['warns'].count { |w| w.include?('50 already') }).to eq(10)
  end

  it 'changes nothing on an error answer' do
    out = parent('[{ source: F, data: { rrdRefresh: true } }, ' \
                 '{ run: function () { var x = out.xhr[0]; x.status = 403; x.responseText = \'<i data-srcdoc="evil"></i>\'; x.onload(); } }]',
                 refresh: 'page')

    expect(out['srcdoc']).to eq('<p>old</p>')
  end

  # REVIEW F-3: one budget for the page, not one per frame.
  it 'shares one refresh budget between every report on the page' do
    setup = 'var second = element("iframe"); second.contentWindow = { postMessage: function () {} }; ' \
            'second.attributes = { "data-rrd-root": "/" }; document.activeElement = null; ' \
            'global.document.querySelectorAll = function () { return [frame, second]; };'
    focus = ->(f) { "{ run: function () { document.activeElement = #{f}; } }" }
    out = parent("[#{focus.call('frame')}, { source: F, data: { rrdRefresh: true } }, " \
                 "#{focus.call('second')}, { source: second.contentWindow, data: { rrdRefresh: true } }, " \
                 "#{focus.call('frame')}, { source: F, data: { rrdRefresh: true } }]", setup: setup)

    expect(out['srcdocWrites']).to eq(2) # two re-runs from the burst of two; the third waits
    expect(out['warns'].join).to include('too many')
  end

  it 'runs one refresh at a time, and bounds them' do
    flood = Array.new(20) { '{ source: F, data: { rrdRefresh: true } }' }.join(',')
    out = parent("[#{flood}]", refresh: 'page')
    expect(out['xhr'].size).to eq(1)

    out = parent("[#{flood}]")
    expect(out['warns'].count { |w| w.include?('too many') }).to eq(18)
  end

  it 'stops refreshing after fifty on one page' do
    paced = Array.new(60) { '{ advance: 6000 }, { source: F, data: { rrdRefresh: true } }' }.join(',')
    out = parent("[#{paced}]")

    expect(out['warns'].count { |w| w.include?('50 already') }).to eq(10)
  end

  it 'does not refresh on anything but the literal true' do
    out = parent('[{ source: F, data: { rrdRefresh: "true" } }, { source: F, data: { rrdRefresh: 1 } }, ' \
                 '{ source: F, data: { rrdRefresh: true } }]', refresh: 'page')

    expect(out['xhr'].size).to eq(1) # the literal true, and only it
  end

  # ------------------------------------------------------------------- the child half

  BASE = 'http://redmine.example.net/projects/demo/reporter?tab=4'

  # `html` builds the link under test with `link(attrs, parent)`; `events` fires events at it.
  def child(build, events, parent_window: true)
    node(<<~JS)
      var posted = [];
      var handlers = {};
      var scrolled = [];
      function link(attrs, parentNode) {
        return {
          nodeType: 1, nodeName: attrs.nodeName || 'A', parentNode: parentNode || null,
          hasAttribute: function (n) { return attrs.hasOwnProperty(n); },
          getAttribute: function (n) { return attrs.hasOwnProperty(n) ? attrs[n] : null; }
        };
      }
      var documentHandlers = {};
      global.window = {
        addEventListener: function (name, fn) { (handlers[name] = handlers[name] || []).push(fn); },
        scrollTo: function (x, y) { scrolled.push(['top', x, y]); }
      };
      global.window.parent = #{parent_window ? '{ postMessage: function (m, t) { posted.push([m, t]); } }' : 'global.window'};
      global.document = {
        addEventListener: function (name, fn) { (documentHandlers[name] = documentHandlers[name] || []).push(fn); },
        createElement: function () {
          var a = {};
          Object.defineProperty(a, 'href', {
            set: function (v) { try { this._h = new URL(v, '#{BASE}').href; } catch (e) { this._h = v; } },
            get: function () { return this._h; }
          });
          return a;
        },
        getElementById: function (id) {
          return id === 'end' ? { scrollIntoView: function () { scrolled.push(['into', id]); } } : null;
        },
        getElementsByName: function () { return []; }
      };

      #{FrameLinkBridgeSpecSupport.child_script}

      var target = (function () { #{build} }());
      var results = [];
      (#{events}).forEach(function (e) {
        var event = { type: e.type || 'click', button: e.button || 0, ctrlKey: !!e.ctrl, metaKey: !!e.meta,
                      shiftKey: !!e.shift, target: target, defaultPrevented: !!e.prevented,
                      preventDefault: function () { this.defaultPrevented = true; } };
        // The order a browser runs them in: the document's listeners, then the window's.
        (documentHandlers[event.type] || []).forEach(function (fn) { fn(event); });
        (handlers[event.type] || []).forEach(function (fn) { fn(event); });
        results.push(event.defaultPrevented);
      });
      console.log(JSON.stringify({ posted: posted, prevented: results, scrolled: scrolled,
                                   listening: Object.keys(handlers).concat(Object.keys(documentHandlers)).sort() }));
    JS
  end

  it 'posts an absolute URL for a plain link and stops the frame navigating itself' do
    out = child("return link({ href: '/projects/demo/issues?set_filter=1' });", '[{}]')

    expect(out['posted']).to eq([[{ 'rrdOpen' => 'http://redmine.example.net/projects/demo/issues?set_filter=1',
                                     'newTab' => false }, '*']])
    expect(out['prevented']).to eq([true])
  end

  # `href="{{ issue.url }}"` of an issue the reader may not open: resolved, an empty address
  # is the page the report stands on.
  it 'does nothing for a link without an address' do
    out = child("return link({ href: '' });", "[{}, { type: 'auxclick', button: 1 }]")

    expect(out['posted']).to eq([])
    expect(out['scrolled']).to eq([])
    expect(out['prevented']).to eq([true, true])
  end

  it 'asks for a new tab for target=_blank, a named target, ctrl, meta, shift and the middle button' do
    [["{ href: '/x', target: '_blank' }", '{}'],
     ["{ href: '/x', target: 'report' }", '{}'],
     ["{ href: '/x' }", '{ ctrl: true }'],
     ["{ href: '/x' }", '{ meta: true }'],
     ["{ href: '/x' }", '{ shift: true }'],
     ["{ href: '/x' }", "{ type: 'auxclick', button: 1 }"]].each do |attrs, event|
      out = child("return link(#{attrs});", "[#{event}]")
      expect(out['posted'].first.first['newTab']).to be(true), "#{attrs} #{event}"
    end
  end

  it 'keeps the same tab for _top, _self and _parent' do
    %w[_top _self _parent].each do |target|
      out = child("return link({ href: '/x', target: '#{target}' });", '[{}]')
      expect(out['posted'].first.first['newTab']).to be(false), target
    end
  end

  it 'finds the link from a child element, and handles <area> and an SVG xlink:href' do
    out = child("return { nodeType: 1, nodeName: 'SPAN', parentNode: link({ href: '/a' }) };", '[{}]')
    expect(out['posted'].first.first['rrdOpen']).to eq('http://redmine.example.net/a')

    out = child("return link({ nodeName: 'AREA', href: '/b' });", '[{}]')
    expect(out['posted'].first.first['rrdOpen']).to eq('http://redmine.example.net/b')

    out = child("return link({ nodeName: 'a', 'xlink:href': '/c' });", '[{}]')
    expect(out['posted'].first.first['rrdOpen']).to eq('http://redmine.example.net/c')
  end

  it 'posts a mailto: link' do
    out = child("return link({ href: 'mailto:team@example.net' });", '[{}]')
    expect(out['posted'].first.first['rrdOpen']).to eq('mailto:team@example.net')
  end

  # A fragment link resolves against the PARENT page in an srcdoc and used to navigate the
  # frame there. It scrolls within the document instead and posts nothing.
  it 'keeps a #fragment link inside the document' do
    out = child("return link({ href: '#end' });", '[{}]')
    expect(out['posted']).to be_empty
    expect(out['prevented']).to eq([true])
    expect(out['scrolled']).to eq([%w[into end]])

    out = child("return link({ href: '#' });", '[{}]')
    expect(out['scrolled']).to eq([['top', 0, 0]])
  end

  it "leaves a javascript: link to the template's own code" do
    out = child("return link({ href: 'javascript:void(0)' });", '[{}]')
    expect(out['posted']).to be_empty
    expect(out['prevented']).to eq([false])
  end

  # Review F-4: these used to do nothing at all, silently. They reach the parent now, which
  # refuses them with the note under the frame.
  it 'posts every other scheme, so the parent can refuse it visibly' do
    ['data:text/plain,x', 'tel:+3200', 'ftp://example.net/x'].each do |href|
      out = child("return link({ href: #{JSON.generate(href)} });", '[{}]')
      expect(out['posted'].size).to eq(1), href
      expect(out['prevented']).to eq([true]), href
    end
  end

  it "leaves a click the template already handled alone" do
    out = child("return link({ href: '/x' });", '[{ prevented: true }]')
    expect(out['posted']).to be_empty
  end

  # The interactive-list case: the template's DELEGATED handler on the document, added after
  # the bridge (whose script is in the head), says no. The bridge must hear it.
  it "lets a template's delegated document handler, added later, cancel the link" do
    build = "document.addEventListener('click', function (e) { e.preventDefault(); }); " \
            "return link({ href: '/x' });"
    out = child(build, '[{}]')

    expect(out['posted']).to be_empty
  end

  it 'ignores the right button and a link with no href' do
    out = child("return link({ href: '/x' });", "[{ type: 'auxclick', button: 2 }]")
    expect(out['posted']).to be_empty

    out = child("return link({ name: 'anchor' });", '[{}]')
    expect(out['posted']).to be_empty
  end

  it 'installs nothing in a document that has no parent' do
    out = child("return link({ href: '/x' });", '[{}]', parent_window: false)
    expect(out['listening']).to be_empty
  end

  it 'is ES5, like every other script this plugin puts inside a document' do
    code = FrameLinkBridgeSpecSupport.child_script.gsub(%r{//[^\n]*}, '')

    expect(code).not_to match(/=>/)
    expect(code).not_to match(/\b(?:const|let|class)\s/)
    expect(code).not_to include('`')
    expect(code).not_to include('...')
  end

  # ------------------------------------------------------------------ the chart drill

  def chart_click(parent_window: true)
    node(<<~JS)
      var posted = [];
      var opened = [];
      var clickHandler = null;
      var canvas = { style: {}, addEventListener: function (n, fn) { clickHandler = fn; } };
      var config = { type: 'bar', data: {}, options: {}, output: 'html',
                     drill: [['/projects/demo/issues?f%5B%5D=status_id']] };
      var block = { textContent: JSON.stringify(config), parentNode: { querySelector: function () { return canvas; } } };
      global.window = global;
      global.parent = #{parent_window ? '{ postMessage: function (m, t) { posted.push([m, t]); } }' : 'global'};
      global.open = function () { opened.push(Array.prototype.slice.call(arguments)); };
      global.Chart = function () {
        this.getElementsAtEventForMode = function () { return [{ datasetIndex: 0, index: 0 }]; };
        this.update = function () {};
      };
      global.document = {
        readyState: 'complete',
        querySelectorAll: function () { return [block]; },
        createElement: function () {
          var a = {};
          Object.defineProperty(a, 'href', {
            set: function (v) { this._h = new URL(v, '#{BASE}').href; }, get: function () { return this._h; }
          });
          return a;
        }
      };

      #{File.read(FrameLinkBridgeSpecSupport::CHART_BOOT_PATH, encoding: 'UTF-8')}

      clickHandler({});
      console.log(JSON.stringify({ posted: posted, opened: opened }));
    JS
  end

  # The defect this build exists for: `window.open` from inside the sandbox is refused by the
  # browser, so every drill-through bar was dead. The old code called it unconditionally.
  it "posts a chart element's drill URL to the parent instead of calling window.open" do
    out = chart_click

    expect(out['opened']).to be_empty
    expect(out['posted']).to eq([[{ 'rrdOpen' => 'http://redmine.example.net/projects/demo/issues?f%5B%5D=status_id',
                                     'newTab' => true }, '*']])
  end

  it 'keeps window.open for a chart document that has no parent' do
    out = chart_click(parent_window: false)

    expect(out['posted']).to be_empty
    expect(out['opened'].first.first).to eq('http://redmine.example.net/projects/demo/issues?f%5B%5D=status_id')
  end

  it 'chart_boot.js stays ES5' do
    code = File.read(FrameLinkBridgeSpecSupport::CHART_BOOT_PATH, encoding: 'UTF-8')
               .gsub(%r{/\*.*?\*/}m, '').gsub(%r{//[^\n]*}, '')
    expect(code).not_to match(/=>/)
    expect(code).not_to match(/\b(?:const|let|class)\s/)
  end
end
