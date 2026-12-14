# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'

require_relative 'spec_helper'
require_relative '../lib/redmine_reporter_dashboards/report_frame'

# BUILD H3 (2026-12-14) — REDMINE'S OWN ISSUE CONTEXT MENU, THE PARENT HALF, WITH HOSTILE INPUT.
#
# A report cannot run core's `context_menu.js` (opaque origin, no jQuery, no session), so it
# posts `{ rrdContextMenu: { ids, x, y } }` and the PAGE shows the menu. The page is the
# control: the frame can say which issues and roughly where, and nothing else. The examples
# that matter most are the ones a browser would never send on its own: a string id, 201 ids, a
# URL of the report's own choosing, a point far outside the frame, a flood, a window that is
# not one of ours.
#
# Node and a stub DOM, as `frame_link_bridge_spec.rb` does it and for its reason. The browser
# runs are recorded in `docs/template-support-2026-12/h3-context-menu/` and the system test.
#
# NAMESPACED: a constant inside `RSpec.describe` lands on `Object`.
module FrameContextMenuSpecSupport
  PARENT_PATH = File.expand_path('../assets/javascripts/redmine_reporter_dashboards.js', __dir__)
  ORIGIN = 'http://redmine.example.net'
end

RSpec.describe 'the report frame context menu bridge' do
  before do
    unless system('command -v node > /dev/null 2>&1')
      skip 'node is not on PATH, so the context menu bridge is UNVERIFIED here rather than green'
    end
  end

  # `attributes` are the frame's `data-*` attributes (nil value: absent). `setup` runs before the
  # messages. `messages` is a JS array of messages, `{ advance: ms }` (move the clock and run
  # due timers), `{ finish: status }` (the pending menu request ends with this HTTP status and
  # the menu is filled) or `{ run: function }`.
  def parent(messages, attributes: {}, setup: '', menu: true, show: true)
    base = { 'data-rrd-root' => '/', 'data-rrd-context-menu' => '/issues/context_menu',
             'data-rrd-back-url' => '/projects/demo/reporter?tab=4' }
    attrs = base.merge(attributes).compact

    Dir.mktmpdir('rrd-context-menu') do |dir|
      path = File.join(dir, 'run.js')
      File.write(path, <<~JS, encoding: 'UTF-8')
        var listeners = {};
        var docListeners = {};
        var clock = 1000000;
        var timers = [];
        var ajaxHandlers = [];
        var out = { shows: [], posted: [], hides: 0, warns: [] };
        global.Date = function () { return { getTime: function () { return clock; } }; };

        function element(tag) {
          var el = { tagName: tag, style: {}, attributes: {}, children: [], className: '',
                     setAttribute: function (n, v) { this.attributes[n] = String(v); },
                     getAttribute: function (n) { return this.attributes.hasOwnProperty(n) ? this.attributes[n] : null; },
                     appendChild: function (c) { c.parentNode = this; this.children.push(c); return c; },
                     querySelector: function () { return this.children[0] || null; } };
          return el;
        }

        var frame = element('iframe');
        frame.attributes = #{JSON.generate(attrs)};
        frame.contentWindow = { postMessage: function (m) { out.posted.push(m); } };
        frame.blur = function () { out.frameBlurs = (out.frameBlurs || 0) + 1; };
        frame.getBoundingClientRect = function () { return { left: 100, top: 50, width: 800, height: 400 }; };
        var other = { postMessage: function () {} };

        var menuEl = element('div');
        menuEl.id = 'context-menu';
        menuEl.style.display = 'none';
        menuEl.innerHTML = '';
        menuEl.contains = function (n) { return n === menuEl || n === menuInside; };
        var menuInside = element('a');
        var forms = [];
        var body = element('body');
        body.appendChild = function (c) { c.parentNode = body; forms.push(c); return c; };
        body.removeChild = function (c) { forms = forms.filter(function (f) { return f !== c; }); };

        global.document = {
          querySelectorAll: function () { return [frame]; },
          createElement: element,
          activeElement: frame,
          body: body,
          getElementById: function (id) {
            if (id === 'context-menu') { return #{menu ? 'menuEl' : 'null'}; }
            return forms.filter(function (f) { return f.id === id; })[0] || null;
          },
          addEventListener: function (name, fn) { (docListeners[name] = docListeners[name] || []).push(fn); }
        };
        body.removeChild = function (c) { forms = forms.filter(function (f) { return f !== c; }); };

        var location = { origin: '#{FrameContextMenuSpecSupport::ORIGIN}', assign: function () {} };
        global.window = {
          addEventListener: function (name, fn) { (listeners[name] = listeners[name] || []).push(fn); },
          setTimeout: function (fn, ms) { timers.push({ fn: fn, at: clock + ms }); return timers.length; },
          clearTimeout: function (id) { if (timers[id - 1]) { timers[id - 1].done = true; } },
          location: location,
          URL: URL,
          navigator: {},
          console: { warn: function (t) { out.warns.push(t); } },
          focus: function () { out.pageFocuses = (out.pageFocuses || 0) + 1; },
          pageXOffset: 7,
          pageYOffset: 300,
          innerWidth: 1440,
          innerHeight: 1000
        };
        #{show ? <<~SHOW : ''}
        var pending = null;
        global.window.contextMenuShow = function (event) {
          var form = event.target.parentNode;
          out.shows.push({
            pageX: event.pageX, pageY: event.pageY, clientX: event.clientX, clientY: event.clientY,
            url: form.attributes['data-cm-url'], formId: form.id, hidden: form.hidden,
            ids: form.children.filter(function (c) { return c.name === 'ids[]'; }).map(function (c) { return c.value; }),
            back: (form.children.filter(function (c) { return c.name === 'back_url'; })[0] || {}).value,
            targetIsInput: event.target.tagName === 'input'
          });
          pending = { url: form.attributes['data-cm-url'] };
          menuEl.innerHTML = '';
        };
        global.window.contextMenuHide = function () { out.hides += 1; menuEl.style.display = 'none'; };
        SHOW
        var modal = { length: 0, on: function () {} };
        global.jQuery = function (subject) {
          return {
            ready: function () {}, length: 0, val: function () {},
            on: function (name, fn) { if (subject === global.document && name === 'ajaxComplete') { ajaxHandlers.push(fn); } return this; },
            off: function (name, fn) { if (name === 'ajaxComplete') { ajaxHandlers = ajaxHandlers.filter(function (h) { return h !== fn; }); } return this; }
          };
        };
        global.jQuery.fn = {};

        #{File.read(FrameContextMenuSpecSupport::PARENT_PATH, encoding: 'UTF-8')}

        #{setup}

        var F = frame.contentWindow;
        (#{messages}).forEach(function (message) {
          if (message.advance) {
            clock += message.advance;
            timers.filter(function (t) { return t.at <= clock && !t.done; })
                  .forEach(function (t) { t.done = true; t.fn(); });
            return;
          }
          if (message.finish !== undefined) {
            // core's `success` has filled and shown the menu by the time `ajaxComplete` runs.
            if (message.finish < 300) { menuEl.innerHTML = '<ul></ul>'; menuEl.style.display = 'block'; }
            ajaxHandlers.slice().forEach(function (h) { // As jQuery reports it: a GET has the serialised form appended to the URL, a POST
            // has not, and another request on the page (not ours) has another URL.
            var style = message.style || 'query';
            var url = style === 'bare' ? pending.url
                    : style === 'other' ? '#{FrameContextMenuSpecSupport::ORIGIN}/somewhere/else'
                    : pending.url + '?ids%5B%5D=1&ids%5B%5D=3&back_url=%2Fprojects%2Fdemo%23x';
            h({}, { status: message.finish }, { url: pending && url }); });
            return;
          }
          if (message.run) { message.run(); return; }
          if (message.fire) {
            ((message.fire.on === 'window' ? listeners : docListeners)[message.fire.name] || [])
              .forEach(function (fn) { fn(message.fire.event || {}); });
            return;
          }
          (listeners.message || []).forEach(function (fn) { fn(message); });
        });

        out.forms = forms.length;
        out.results = out.posted.filter(function (m) { return m.rrdContextMenuResult; })
                                .map(function (m) { return m.rrdContextMenuResult.shown; });
        console.log(JSON.stringify(out));
      JS
      stdout, stderr, status = Open3.capture3('node', path)
      raise "node failed: #{stderr}" unless status.success?

      JSON.parse(stdout.lines.last)
    end
  end

  def menu_message(ids, x: 120, y: 30, source: 'F', extra: '')
    "{ source: #{source}, data: { rrdContextMenu: { ids: #{ids}, x: #{x}, y: #{y} }#{extra} } }"
  end

  # --- accepted ---

  it 'shows the menu for the selected issues, next to the cursor, and answers shown: true' do
    out = parent("[#{menu_message('[3, 1, 3]')}, { finish: 200 }]")

    expect(out['shows'].length).to eq(1)
    shown = out['shows'].first
    # 100 + 120 + 7 scroll left; 50 + 30 + 300 scroll top; clientY without scroll.
    expect(shown).to include('pageX' => 227, 'pageY' => 380, 'clientX' => 220, 'clientY' => 80)
    expect(shown['url']).to eq("#{FrameContextMenuSpecSupport::ORIGIN}/issues/context_menu")
    expect(shown['ids']).to eq(%w[3 1])
    expect(shown['back']).to eq('/projects/demo/reporter?tab=4')
    expect(shown['hidden']).to be(true)
    expect(shown['targetIsInput']).to be(true)
    expect(out['results']).to eq([true])
    expect(out['forms']).to eq(1)
  end

  # Focus stays in the frame after a right-click in it, so Escape would never reach the page.
  it 'moves keyboard focus to the page when it shows the menu, so Escape reaches the page' do
    out = parent("[#{menu_message('[1]')}, { finish: 200 }]")

    expect(out['frameBlurs']).to eq(1)
    expect(out['pageFocuses']).to eq(1)
  end

  it 'does not touch focus when it refuses' do
    out = parent("[#{menu_message('[]')}]")

    expect(out['frameBlurs']).to be_nil
  end

  # core's request carries the ids in the query when it is a GET (jQuery appends them to
  # `settings.url`), and not when it is a POST. Either way it is OUR request.
  it 'recognises its own request however core sends it' do
    %w[query bare].each do |style|
      out = parent("[#{menu_message('[1]')}, { finish: 200, style: '#{style}' }]")

      expect(out['results']).to eq([true]), style
    end
  end

  it 'does not take another request on the page for its own' do
    out = parent("[#{menu_message('[1]')}, { finish: 200, style: 'other' }, { advance: 9000 }]")

    expect(out['results']).to eq([false])
  end

  it 'sets the owner and the guard from a request answered with a query string' do
    out = parent("[#{menu_message('[1]')}, { finish: 200 }, { run: function () { out.during = menuEl.style.pointerEvents; } }, " \
                 "{ source: F, data: { rrdContextMenuHide: true } }]")

    expect(out['during']).to eq('none')
    expect(out['hides']).to eq(1)
  end

  it 'replaces the hidden form on the next request rather than adding one' do
    out = parent("[#{menu_message('[1]')}, { finish: 200 }, #{menu_message('[2, 4]')}, { finish: 200 }]")

    expect(out['shows'].map { |s| s['ids'] }).to eq([%w[1], %w[2 4]])
    expect(out['forms']).to eq(1)
    expect(out['results']).to eq([true, true])
  end

  it 'accepts exactly 200 ids' do
    ids = (1..200).to_a.to_json
    out = parent("[#{menu_message(ids)}, { finish: 200 }]")

    expect(out['shows'].first['ids'].length).to eq(200)
    expect(out['results']).to eq([true])
  end

  it 'clamps a point outside the frame to the frame, so a report cannot place the menu elsewhere' do
    out = parent("[#{menu_message('[1]', x: 99_999, y: -40)}, { finish: 200 }]")

    # width 800 at left 100; top 50.
    expect(out['shows'].first).to include('clientX' => 900, 'clientY' => 50)
  end

  it 'takes the URL from the frame element and never from the message' do
    out = parent("[#{menu_message('[1]', extra: ", url: 'http://evil.example/x', cmUrl: '/admin'")}, { finish: 200 }]")

    expect(out['shows'].first['url']).to eq("#{FrameContextMenuSpecSupport::ORIGIN}/issues/context_menu")
  end

  # --- refused: answered shown: false, and core's function is never called ---

  {
    'no ids' => '[]',
    'ids that are not a list' => '"1,2"',
    'a string id' => '["5"]',
    'a float id' => '[1.5]',
    'zero' => '[0]',
    'a negative id' => '[-3]',
    'a boolean' => '[true]',
    'an id past a 32-bit integer' => '[2147483648]',
    'null in the list' => '[1, null]',
    'an object' => '[{"id": 1}]',
    '201 ids, refused whole and not cut' => (1..201).to_a.to_json
  }.each do |label, ids|
    it "refuses #{label}" do
      out = parent("[#{menu_message(ids)}]")

      expect(out['shows']).to be_empty
      expect(out['results']).to eq([false])
    end
  end

  it 'refuses a point that is not a number' do
    out = parent("[#{menu_message('[1]', x: 'NaN', y: 3)}, #{menu_message('[1]', x: 5, y: 'Infinity')}, " \
                 "#{menu_message('[1]', x: '"5"', y: 7)}, #{menu_message('[1]', x: 'undefined', y: 7)}]")

    expect(out['shows']).to be_empty
    expect(out['results']).to eq([false, false, false, false])
  end

  it 'refuses a message with no payload' do
    out = parent('[{ source: F, data: { rrdContextMenu: null } }, { source: F, data: { rrdContextMenu: "x" } }]')

    expect(out['shows']).to be_empty
    expect(out['results']).to eq([false, false])
  end

  {
    'a frame without the URL attribute (a share link, the preview, a signed-out reader)' => { 'data-rrd-context-menu' => nil },
    'a protocol-relative URL' => { 'data-rrd-context-menu' => '//evil.example/issues/context_menu' },
    'a URL outside Redmine\'s root' => { 'data-rrd-root' => '/redmine/', 'data-rrd-context-menu' => '/other/issues/context_menu' },
    'a frame without a root' => { 'data-rrd-root' => nil },
    'an encoded separator in the path' => { 'data-rrd-context-menu' => '/issues%2f..%2fadmin' }
  }.each do |label, attributes|
    it "answers shown: false for #{label}" do
      out = parent("[#{menu_message('[1]')}]", attributes: attributes)

      expect(out['shows']).to be_empty
      expect(out['results']).to eq([false])
    end
  end

  it 'answers shown: false when core\'s context menu is not on the page' do
    expect(parent("[#{menu_message('[1]')}]", show: false)['results']).to eq([false])
    expect(parent("[#{menu_message('[1]')}]", menu: false)['results']).to eq([false])
  end

  it 'drops an unusable back_url and still shows the menu' do
    out = parent("[#{menu_message('[1]')}, { finish: 200 }]",
                 attributes: { 'data-rrd-back-url' => '//evil.example/' })

    expect(out['shows'].first['back']).to be_nil
    expect(out['results']).to eq([true])
  end

  it 'needs the reader to be working in the report' do
    out = parent("[{ run: function () { document.activeElement = null; } }, #{menu_message('[1]')}]")

    expect(out['shows']).to be_empty
    expect(out['results']).to eq([false])
  end

  it 'ignores a window that is not one of the report frames, without a word' do
    out = parent("[#{menu_message('[1]', source: 'other')}]")

    expect(out['shows']).to be_empty
    expect(out['posted']).to be_empty
  end

  it 'bounds the rate: a flood is a few menus and the rest are answered false' do
    messages = Array.new(10) { menu_message('[1]') }.join(', ')
    out = parent("[#{messages}]")

    expect(out['shows'].length).to be <= 4
    expect(out['shows'].length).to be >= 1
    expect(out['results'].count(false)).to be >= 6
  end

  # --- the answer follows the request ---

  it 'answers shown: false when core\'s request fails' do
    out = parent("[#{menu_message('[1]')}, { finish: 500 }]")

    expect(out['results']).to eq([false])
  end

  it 'answers shown: false when the request never ends, and only once' do
    out = parent("[#{menu_message('[1]')}, { advance: 9000 }, { finish: 200 }]")

    expect(out['results']).to eq([false])
  end

  # One request at a time (independent review): core's request cannot be aborted, so a second
  # one would let a late first answer repaint the menu at the wrong place for the wrong ids.
  it 'refuses a second request while one is being fetched, and answers the first when it ends' do
    out = parent("[#{menu_message('[1]')}, { advance: 600 }, #{menu_message('[2]')}, { finish: 200 }]")

    expect(out['shows'].length).to eq(1)
    expect(out['results']).to eq([false, true])
  end

  it 'takes the next request once the first has ended' do
    out = parent("[#{menu_message('[1]')}, { finish: 200 }, #{menu_message('[2]')}, { finish: 200 }]")

    expect(out['shows'].length).to eq(2)
  end

  it 'takes the next request after a timeout freed the first' do
    out = parent("[#{menu_message('[1]')}, { advance: 9000 }, #{menu_message('[2]')}, { finish: 200 }]")

    expect(out['shows'].length).to eq(2)
    expect(out['results']).to eq([false, true])
  end

  # Click-through guard (independent review): a report can put the menu under the pointer at a
  # moment of its choosing, so for a moment the menu does not take the pointer.
  it 'makes the menu ignore the pointer for a moment after it appears' do
    out = parent("[#{menu_message('[1]')}, { finish: 200 }, { run: function () { out.during = menuEl.style.pointerEvents; } }, " \
                 "{ advance: 600 }, { run: function () { out.after = menuEl.style.pointerEvents; } }]")

    expect(out['during']).to eq('none')
    expect(out['after']).to eq('')
  end

  it 'leaves the pointer alone when the menu was not shown' do
    out = parent("[#{menu_message('[1]')}, { finish: 500 }, { run: function () { out.during = menuEl.style.pointerEvents || ''; } }]")

    expect(out['during']).to eq('')
  end

  # --- hiding ---

  it 'hides the menu on rrdContextMenuHide from the frame' do
    out = parent("[#{menu_message('[1]')}, { finish: 200 }, { source: F, data: { rrdContextMenuHide: true } }]")

    expect(out['hides']).to eq(1)
  end

  # Only the report that opened the menu closes it (independent review): any report could
  # otherwise keep every other menu on the page shut.
  it 'does not let a report close a menu it did not open' do
    out = parent("[{ run: function () { menuEl.innerHTML = '<ul></ul>'; menuEl.style.display = 'block'; } }, " \
                 "{ source: F, data: { rrdContextMenuHide: true } }]")

    expect(out['hides']).to eq(0)
  end

  it 'does not call core\'s hide when no menu is showing' do
    out = parent('[{ source: F, data: { rrdContextMenuHide: true } }]')

    expect(out['hides']).to eq(0)
  end

  it 'hides on a click in the page, but not on a click inside the menu' do
    out = parent(<<~JS.strip)
      [#{menu_message('[1]')}, { finish: 200 },
       { fire: { name: 'click', event: { target: menuInside } } },
       { fire: { name: 'click', event: { target: {} } } }]
    JS

    expect(out['hides']).to eq(1)
  end

  it 'hides on Escape, and not on another key' do
    out = parent(<<~JS.strip)
      [#{menu_message('[1]')}, { finish: 200 },
       { fire: { name: 'keydown', event: { key: 'a' } } },
       { fire: { name: 'keydown', event: { key: 'Escape' } } }]
    JS

    expect(out['hides']).to eq(1)
  end

  it 'hides on a scroll of the page or a resize, and not on a scroll inside the menu' do
    out = parent(<<~JS.strip)
      [#{menu_message('[1]')}, { finish: 200 },
       { fire: { on: 'window', name: 'scroll', event: { target: menuInside } } },
       { fire: { on: 'window', name: 'scroll', event: { target: {} } } },
       #{menu_message('[1]')}, { finish: 200 },
       { fire: { on: 'window', name: 'resize' } }]
    JS

    expect(out['hides']).to eq(2)
  end
end
