# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'
require 'uri'

require_relative 'spec_helper'

# BUILD H1 (2026-12-14) — THE PARENT HALF OF `{ rrdState }`, DRIVEN WITH HOSTILE INPUT.
#
# The report frame asks the page to remember something for this reader; the PAGE decides
# whether, where and how often, because a template is code (INV-9) and can post anything.
# Node and a stub DOM, as `frame_link_bridge_spec.rb` does it, because a system test cannot
# send a forged message.
#
# Every example fails on e83f926: its dispatcher has no `rrdState` branch, so no request is
# made and no `rrdStateResult` is ever posted.
module FrameUserStateSpecSupport
  PARENT_PATH = File.expand_path('../assets/javascripts/redmine_reporter_dashboards.js', __dir__)
  ORIGIN = 'http://redmine.example.net'
  STATE = "#{ORIGIN}/reporter_dashboards/user_state?block=report_by_issues&tab=4"
end

RSpec.describe 'the report frame user-state bridge' do
  include FrameUserStateSpecSupport

  before do
    unless system('command -v node > /dev/null 2>&1')
      skip 'node is not on PATH, so the user-state bridge is UNVERIFIED here rather than green'
    end
  end

  # `messages` is a JS array of steps: a message event, `{ respond: [status, body] }` to answer
  # the oldest unanswered request, or `{ advance: ms }`.
  def run(messages, state: FrameUserStateSpecSupport::STATE, root: '/')
    attributes = { 'title' => 'Report output' }
    attributes['data-rrd-root'] = root if root
    attributes['data-rrd-state'] = state if state

    script = <<~JS
      var listeners = {};
      var clock = 1000000;
      var out = { posted: [], otherPosted: [], xhr: [] };
      global.Date = function () { return { getTime: function () { return clock; } }; };

      function element(attributes) {
        return { style: {}, attributes: attributes,
                 setAttribute: function (n, v) { this.attributes[n] = String(v); },
                 getAttribute: function (n) { return this.attributes.hasOwnProperty(n) ? this.attributes[n] : null; } };
      }
      var frame = element(#{JSON.generate(attributes)});
      frame.contentWindow = { postMessage: function (m, target) { out.posted.push([m, target]); } };
      var second = element({ 'title': 'Report output', 'data-rrd-root': '/', 'data-rrd-state': '#{FrameUserStateSpecSupport::STATE}' });
      second.contentWindow = { postMessage: function (m) { out.otherPosted.push(m); } };
      var stranger = { postMessage: function () {} };

      global.document = {
        querySelectorAll: function () { return [frame, second]; },
        querySelector: function (s) { return s === 'meta[name="csrf-token"]' ? { getAttribute: function () { return 'TOKEN'; } } : null; },
        createElement: function () { return element({}); },
        activeElement: null
      };

      var pending = [];
      function FakeXHR() { this.headers = {}; out.xhr.push(this); }
      FakeXHR.prototype.open = function (method, url) { this.method = method; this.url = url; };
      FakeXHR.prototype.setRequestHeader = function (n, v) { this.headers[n] = v; };
      FakeXHR.prototype.send = function (body) { this.body = body; pending.push(this); };

      global.window = {
        addEventListener: function (name, fn) { (listeners[name] = listeners[name] || []).push(fn); },
        setTimeout: function () { return 1; },
        clearTimeout: function () {},
        location: { origin: '#{FrameUserStateSpecSupport::ORIGIN}', href: '#{FrameUserStateSpecSupport::ORIGIN}/projects/demo/reporter?tab=4' },
        URL: URL,
        navigator: {},
        console: { warn: function () {} },
        XMLHttpRequest: FakeXHR
      };
      global.jQuery = function () { return { ready: function () {}, on: function () { return this; }, length: 0 }; };
      global.jQuery.fn = {};

      #{File.read(FrameUserStateSpecSupport::PARENT_PATH, encoding: 'UTF-8')}

      var F = frame.contentWindow;
      var S = second.contentWindow;
      (#{messages}).forEach(function (step) {
        if (step.advance) { clock += step.advance; return; }
        if (step.respond) {
          var x = pending.shift();
          x.status = step.respond[0];
          x.responseText = step.respond[1];
          if (step.respond[0] === 0) { x.onerror(); } else { x.onload(); }
          return;
        }
        (listeners.message || []).forEach(function (fn) { fn(step); });
      });

      out.xhr = out.xhr.map(function (x) {
        return { method: x.method, url: x.url, body: x.body === undefined ? null : x.body,
                 csrf: x.headers['X-CSRF-Token'] || null, accept: x.headers['Accept'] };
      });
      console.log(JSON.stringify(out));
    JS

    Dir.mktmpdir('rrd-user-state') do |dir|
      path = File.join(dir, 'run.js')
      File.write(path, script, encoding: 'UTF-8')
      stdout, stderr, status = Open3.capture3('node', path)
      raise "node failed: #{stderr}" unless status.success?

      JSON.parse(stdout.lines.last)
    end
  end

  def msg(request, source: 'F')
    "{ source: #{source}, data: { rrdState: #{request} } }"
  end

  def results(out)
    out['posted'].map { |message, _target| message['rrdStateResult'] }
  end

  # ------------------------------------------------------------------ the happy path

  it 'asks the endpoint for one key and replies to the frame with the value' do
    out = run("[#{msg("{ op: 'get', key: 'starred', id: 'r1' }")},
               { respond: [200, '{\"ok\":true,\"value\":[3,5]}'] }]")

    expect(out['xhr'].size).to eq(1)
    expect(out['xhr'][0]['method']).to eq('GET')
    expect(out['xhr'][0]['url']).to eq(
      "#{FrameUserStateSpecSupport::ORIGIN}/reporter_dashboards/user_state/value?block=report_by_issues&tab=4&state_key=starred"
    )
    expect(results(out)).to eq([{ 'id' => 'r1', 'ok' => true, 'value' => [3, 5] }])
    expect(out['otherPosted']).to be_empty
  end

  it 'writes with PUT, the page CSRF token, and the value as JSON in the body' do
    out = run("[#{msg("{ op: 'set', key: 'cols', value: { w: [1, 2], name: 'a&b' }, id: 7 }")},
               { respond: [200, '{\"ok\":true}'] }]")

    request = out['xhr'][0]
    expect(request['method']).to eq('PUT')
    expect(request['csrf']).to eq('TOKEN')
    expect(URI.decode_www_form(request['body']).to_h['value']).to eq('{"w":[1,2],"name":"a&b"}')
    expect(results(out)).to eq([{ 'id' => 7, 'ok' => true, 'value' => nil }])
  end

  it 'lists the keys without a key in the URL, and deletes with DELETE' do
    out = run("[#{msg("{ op: 'list', id: 1 }")}, #{msg("{ op: 'delete', key: 'k', id: 2 }")}]")

    expect(out['xhr'].map { |x| [x['method'], x['url']] }).to eq(
      [['GET', FrameUserStateSpecSupport::STATE],
       ['DELETE', "#{FrameUserStateSpecSupport::ORIGIN}/reporter_dashboards/user_state/value?block=report_by_issues&tab=4&state_key=k"]]
    )
  end

  it 'replies ONLY to the frame that asked' do
    out = run("[#{msg("{ op: 'get', key: 'k', id: 'a' }", source: 'S')},
               { respond: [200, '{\"ok\":true,\"value\":1}'] }]")

    expect(out['posted']).to be_empty
    expect(out['otherPosted'].map { |m| m['rrdStateResult']['id'] }).to eq(['a'])
  end

  # ------------------------------------------------------------------ refused without a request

  # With a real message after it, so the example cannot pass on a page that answers nothing.
  it 'ignores a message from a window that is not one of our frames' do
    out = run("[#{msg("{ op: 'get', key: 'stolen', id: 1 }", source: 'stranger')},
               #{msg("{ op: 'get', key: 'mine', id: 2 }")}]")

    expect(out['xhr'].map { |x| x['url'] }).to eq(
      ["#{FrameUserStateSpecSupport::ORIGIN}/reporter_dashboards/user_state/value?block=report_by_issues&tab=4&state_key=mine"]
    )
  end

  it 'answers unavailable, without a request, when the frame has no state URL' do
    out = run("[#{msg("{ op: 'get', key: 'k', id: 1 }")}]", state: nil)

    expect(out['xhr']).to be_empty
    expect(results(out)).to eq([{ 'id' => 1, 'ok' => false, 'error' => 'unavailable' }])
  end

  it 'answers unavailable when the state URL is on another origin or another path' do
    ['https://evil.example/reporter_dashboards/user_state?block=x',
     "#{FrameUserStateSpecSupport::ORIGIN}/projects/demo/issues?block=x",
     "#{FrameUserStateSpecSupport::ORIGIN}/reporter_dashboards/user_state/value?block=x"].each do |url|
      out = run("[#{msg("{ op: 'get', key: 'k', id: 1 }")}]", state: url)

      expect(out['xhr']).to be_empty, url
      expect(results(out).first['error']).to eq('unavailable'), url
    end
  end

  it 'answers unavailable when the frame has no valid root' do
    out = run("[#{msg("{ op: 'get', key: 'k', id: 1 }")}]", root: nil)

    expect(out['xhr']).to be_empty
    expect(results(out).first['error']).to eq('unavailable')
  end

  it 'refuses an unknown op, including the reset the frame is not offered' do
    out = run("[#{msg("{ op: 'reset', id: 1 }")}, #{msg("{ op: 'constructor', id: 2 }")},
               #{msg("{ op: 'toString', id: 3 }")}]")

    expect(out['xhr']).to be_empty
    expect(results(out).map { |r| r['error'] }).to eq(%w[invalid_request invalid_request invalid_request])
  end

  it 'refuses a malformed key, and accepts one at the 64-character limit' do
    out = run("[#{msg("{ op: 'get', key: '#{'a' * 64}', id: 1 }")}, #{msg("{ op: 'get', key: '#{'a' * 65}', id: 2 }")},
               #{msg("{ op: 'get', key: 'Upper', id: 3 }")}, #{msg("{ op: 'get', key: '../x', id: 4 }")},
               #{msg("{ op: 'get', key: 42, id: 5 }")}]")

    expect(out['xhr'].size).to eq(1)
    expect(results(out).map { |r| [r['id'], r['error']] }).to eq(
      [[2, 'invalid_key'], [3, 'invalid_key'], [4, 'invalid_key'], [5, 'invalid_key']]
    )
  end

  it 'refuses a value JSON cannot represent' do
    out = run("[#{msg("{ op: 'set', key: 'k', value: undefined, id: 1 }")},
               #{msg("{ op: 'set', key: 'k', value: function () {}, id: 2 }")},
               #{msg("{ op: 'set', key: 'k', value: (function () { var a = {}; a.a = a; return a; }()), id: 3 }")}]")

    expect(out['xhr']).to be_empty
    expect(results(out).map { |r| r['error'] }).to eq(%w[invalid_value invalid_value invalid_value])
  end

  it 'sends a value of exactly 16 KB of JSON and refuses one character more' do
    at_limit = "'#{'x' * (16 * 1024 - 2)}'"
    over = "'#{'x' * (16 * 1024 - 1)}'"
    out = run("[#{msg("{ op: 'set', key: 'k', value: #{at_limit}, id: 1 }")},
               #{msg("{ op: 'set', key: 'k', value: #{over}, id: 2 }")}]")

    expect(out['xhr'].size).to eq(1)
    expect(results(out)).to eq([{ 'id' => 2, 'ok' => false, 'error' => 'value_too_large' }])
  end

  it 'drops an id that is not a short string or a finite number, and keeps one that is' do
    out = run("[#{msg("{ op: 'reset', id: { evil: 1 } }")}, #{msg("{ op: 'reset', id: '#{'x' * 65}' }")},
               #{msg("{ op: 'reset', id: '#{'x' * 64}' }")}]")

    expect(results(out).map { |r| r['id'] }).to eq([nil, nil, 'x' * 64])
  end

  # ------------------------------------------------------------------ how often

  it 'limits writes per frame: a burst of ten, then rate_limited' do
    sets = (1..11).map { |i| msg("{ op: 'set', key: 'k', value: #{i}, id: #{i} }") }
    responses = (1..10).map { "{ respond: [200, '{\"ok\":true}'] }" }
    out = run("[#{sets.zip(responses).flatten.compact.join(', ')}]")

    expect(out['xhr'].size).to eq(10)
    expect(results(out).last).to eq({ 'id' => 11, 'ok' => false, 'error' => 'rate_limited' })
  end

  it 'refills the write bucket over time' do
    sets = (1..10).map { |i| [msg("{ op: 'set', key: 'k', value: #{i}, id: #{i} }"), "{ respond: [200, '{\"ok\":true}'] }"] }
    out = run("[#{sets.flatten.join(', ')}, { advance: 1000 }, #{msg("{ op: 'set', key: 'k', value: 0, id: 99 }")}]")

    expect(out['xhr'].size).to eq(11)
  end

  it 'holds at most eight requests in flight per frame' do
    gets = (1..9).map { |i| msg("{ op: 'get', key: 'k', id: #{i} }") }
    out = run("[#{gets.join(', ')}]")

    expect(out['xhr'].size).to eq(8)
    expect(results(out)).to eq([{ 'id' => 9, 'ok' => false, 'error' => 'rate_limited' }])
  end

  # ------------------------------------------------------------------ server answers

  it 'forwards the server error code, and maps a bare refusal to unavailable' do
    out = run("[#{msg("{ op: 'set', key: 'k', value: 1, id: 1 }")},
               { respond: [422, '{\"ok\":false,\"error\":\"too_many_keys\"}'] },
               #{msg("{ op: 'get', key: 'k', id: 2 }")}, { respond: [404, '<html>gone</html>'] },
               #{msg("{ op: 'get', key: 'k', id: 3 }")}, { respond: [500, 'boom'] },
               #{msg("{ op: 'get', key: 'k', id: 4 }")}, { respond: [0, ''] }]")

    expect(results(out).map { |r| [r['id'], r['error']] }).to eq(
      [[1, 'too_many_keys'], [2, 'unavailable'], [3, 'failed'], [4, 'failed']]
    )
  end
end
