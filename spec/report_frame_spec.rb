# frozen_string_literal: true

require_relative 'spec_helper'
require_relative '../lib/redmine_reporter_dashboards/report_frame'

# T-41 — the frame's Content-Security-Policy, and §Findings **M-2** is what it is for.
#
# The policy and the asset binding disagreed, and the disagreement was silent. Every
# report that references a subresource reaches this frame with that subresource EMBEDDED:
# `Assets::Resolver` either restructures the element (`<script src=…>` becomes
# `<script>…</script>`) or, when it cannot — a file above `inline_max_bytes`, which
# Mermaid's 3.5 MB always is — rewrites the attribute to a `data:` URI. `script-src
# 'unsafe-inline'` does not permit a `data:` URL, so the browser refused the plugin's own
# vendored library and the reader saw the diagram's source as text. Measured on a real
# install: a 4.7 MB srcdoc, entirely refused.
#
# There is no behavioural expression of "the browser accepted it" in a DB-less suite, so
# what is asserted here is the policy's SHAPE: the three sources the binding needs, and —
# more importantly — the four it must never grow. A CSP is one string, and a string is
# what a later session widens by one word without anybody noticing.
RSpec.describe RedmineReporterDashboards::ReportFrame do
  # A METHOD AND NOT A CONSTANT: a constant assigned inside `RSpec.describe` lands on
  # `Object`, and `POLICY` is about as general a name as could be put there.
  def policy
    RedmineReporterDashboards::ReportFrame::CONTENT_SECURITY_POLICY
  end

  def directive(name)
    policy.split(';').map(&:strip).find { |part| part.start_with?("#{name} ") }.to_s
  end

  it 'permits the two forms the asset binding can produce, on both executable types' do
    # Restructured: an inline element. Not restructurable: a `data:` URL.
    %w[script-src style-src].each do |name|
      expect(directive(name)).to include("'unsafe-inline'")
      expect(directive(name)).to include('data:')
    end
    expect(directive('img-src')).to include('data:')
  end

  # THE HALF THAT MATTERS MORE. `data:` is a second spelling of a capability an author
  # already has, because `'unsafe-inline'` is here by design (INV-9). A HOST source is
  # not: it would let a template pull code from wherever that host serves, and it is not
  # needed, because the binding has already embedded everything the document uses.
  it 'permits no origin, no host and no network at all' do
    expect(policy).to start_with("default-src 'none'")
    expect(policy).not_to include("'self'")
    expect(policy).not_to include('http')
    expect(policy).not_to include('*')
    expect(policy).not_to include('connect-src')
    expect(policy).not_to include("'unsafe-eval'")
  end

  # THE FALLBACK CHAIN, CLOSED. CSP 3 resolves a worker through
  # `worker-src → child-src → script-src`, so `data:` on `script-src` silently made
  # `new Worker('data:text/javascript,…')` legal — the one capability the `data:` widening
  # genuinely added, found by an independent review. `child-src` is named too because it is
  # what a CSP 2 engine reads, and this document is parsed by whatever draws it.
  it 'stops a worker inheriting script-src through the fallback chain' do
    expect(directive('worker-src')).to eq("worker-src 'none'")
    expect(directive('child-src')).to eq("child-src 'none'")
  end

  # The one token that turns the sandbox into a decoration. Asserted here rather than
  # trusted to the comment beside it.
  it 'sandboxes with allow-scripts and nothing else' do
    expect(RedmineReporterDashboards::ReportFrame::SANDBOX).to eq('allow-scripts')
  end

  it 'puts the policy in the document it wraps' do
    document = described_class.document('<p>hello</p>')

    expect(document).to include('http-equiv="Content-Security-Policy"')
    expect(document).to include(policy)
    expect(document).to include('<p>hello</p>')
  end

  # ------------------------------------------------------------------------------------
  # UX decision 2c (Jan, 2026-12-12) — `font-src` for one directory, built per request.
  # The constant above is untouched and is still the whole policy without a request; every
  # example below is about what a REQUEST may and may not add to it.
  # ------------------------------------------------------------------------------------
  describe 'the per-request font source' do
    def request_for(base_url, script_name = '')
      Struct.new(:base_url, :script_name).new(base_url, script_name)
    end

    def directive_in(full_policy, name)
      full_policy.split(';').map(&:strip).find { |part| part.start_with?("#{name} ") }
    end

    it 'names exactly one directory on the host that served the page' do
      source = described_class.font_source(request_for('https://redmine.example.com'))

      expect(source).to eq('https://redmine.example.com/reporter_dashboards/fonts/')
      expect(directive_in(described_class.policy(source), 'font-src'))
        .to eq('font-src https://redmine.example.com/reporter_dashboards/fonts/')
    end

    it 'keeps a port and a sub-URI, so an installation under /redmine still loads its fonts' do
      source = described_class.font_source(request_for('http://10.0.0.5:3000', '/redmine/'))

      expect(source).to eq('http://10.0.0.5:3000/redmine/reporter_dashboards/fonts/')
    end

    # CSP's host-source grammar has no brackets: Chrome ignores such a source and then blocks
    # the font. So an IPv6 literal gives no font-src and no @font-face (independent review).
    it 'gives no font source for a bracketed IPv6 literal, which CSP cannot express' do
      expect(described_class.font_source(request_for('http://[::1]:3000'))).to be_nil
    end

    it 'changes nothing else in the policy' do
      source = described_class.font_source(request_for('https://redmine.example.com'))

      expect(described_class.policy(source))
        .to eq("#{policy}; font-src https://redmine.example.com/reporter_dashboards/fonts/")
      expect(described_class.policy(source)).not_to include("'self'")
      expect(described_class.policy(source)).not_to include('connect-src')
      expect(described_class.policy(source).scan('http').length).to eq(1)
    end

    # THE HOST HEADER IS THE CLIENT'S. Each of these would put a second source or a second
    # directive into the policy if it were copied in; each gives no font-src at all.
    [
      ['a directive injection', 'https://evil.example; script-src *'],
      ['a second source', 'https://redmine.example.com https://evil.example'],
      ['a wildcard', 'https://*'],
      ['a quote', %(https://redmine.example.com"onload="x)],
      ['a path', 'https://redmine.example.com/x'],
      ['a scheme that is not http(s)', 'javascript://redmine.example.com'],
      ['data:', 'data:'],
      ['a newline', "https://redmine.example.com\nfont-src *"],
      ['userinfo', 'https://user@redmine.example.com'],
      ['an empty host', 'https://'],
      ['nothing', '']
    ].each do |what, base_url|
      it "gives no font-src for #{what}" do
        source = described_class.font_source(request_for(base_url))

        expect(source).to be_nil
        expect(described_class.policy(source)).to eq(policy)
        expect(described_class.font_faces(source)).to eq('')
      end
    end

    it 'gives no font-src for a script name that is not a plain path' do
      ["/x'y", '/x y', '/x;font-src *', '//evil.example', '/x/../y?', '/x/..', '/./x',
       '/..'].each do |script|
        expect(described_class.font_source(request_for('https://redmine.example.com', script)))
          .to be_nil, script.inspect
      end
    end

    it 'gives no font-src without a request at all' do
      expect(described_class.font_source(nil)).to be_nil
      expect(described_class.document('<p>x</p>')).to include(%(content="#{policy}"))
    end

    # `policy` re-checks what it is handed rather than trusting the caller to have used
    # `font_source`, because it is the method that writes into a security policy.
    it 'refuses a source that font_source did not build' do
      ['https://evil.example/', 'https://evil.example/reporter_dashboards/fonts/; script-src *',
       "https://a/reporter_dashboards/fonts/\nx", 'https://evil.example/x/../reporter_dashboards/fonts/']
        .each do |forged|
        expect(described_class.policy(forged)).to eq(policy), forged.inspect
        expect(described_class.font_faces(forged)).to eq(''), forged.inspect
      end
    end

    it 'declares the four faces by PATH, under the family the screen stylesheet asks for' do
      source = described_class.font_source(request_for('https://redmine.example.com', '/rm'))
      faces = described_class.font_faces(source)

      expect(faces.scan('@font-face').length).to eq(4)
      described_class::FONT_FACES.each_key do |file|
        expect(faces).to include(%(src:url("/rm/reporter_dashboards/fonts/#{file}") format("woff2")))
      end
      # The origin is the client's word and goes into the policy only: a forged one must not
      # be able to point the frame at another host's font file.
      expect(faces).not_to include('redmine.example.com')
      expect(faces).not_to include('http')
      expect(faces.scan('font-family:"Noto Sans"').length).to eq(4)
      expect(faces).to include('font-display:swap')
      expect(faces.scan('</style>').length).to eq(1)
    end

    it 'puts the policy and the faces in the document, before the stylesheet' do
      document = described_class.document('<p>x</p>', request: request_for('https://h.example'))

      expect(document).to include('font-src https://h.example/reporter_dashboards/fonts/"')
      expect(document.index('@font-face')).to be < document.index('redmine_reporter_dashboards: the report stylesheet')
    end
  end

  # Decisions 2d and 2e on the document. The ELEMENT (`frameborder="0"`, the unchanged
  # sandbox) needs Rails' tag helper and is asserted on the rendered dashboard and my-page
  # instead (`reporter_project_pages_controller_test.rb`, `reporter_dashboards_my_page_block_test.rb`).
  describe 'the frame on screen' do
    it 'uses the screen stylesheet, not the print one' do
      document = described_class.document('<p>x</p>')

      expect(document).to include(RedmineReporterDashboards::ReportStylesheet.screen_css)
      expect(document).not_to include("#{RedmineReporterDashboards::ReportStylesheet.css}\n</style>")
    end
  end

  # Build A — the link bridge's parent half reads attributes the SERVER writes on the
  # element in the parent page; the element itself is asserted in
  # `test/unit/reporter_dashboards_link_bridge_frame_test.rb`, where ActionView exists. What
  # needs no view is here: the root it is built from, and where the script goes.
  describe 'the link bridge' do
    def request_at(script_name)
      Struct.new(:base_url, :script_name).new('https://redmine.example.net', script_name)
    end

    it "derives Redmine's root path, with a trailing slash, from the request's script name" do
      expect(described_class.site_root(request_at(''))).to eq('/')
      expect(described_class.site_root(request_at('/redmine'))).to eq('/redmine/')
      expect(described_class.site_root(request_at('/redmine/'))).to eq('/redmine/')
      expect(described_class.site_root(request_at('/a/b-c_d.e~f'))).to eq('/a/b-c_d.e~f/')
    end

    # FAIL CLOSED: no root means the parent refuses every link, which is the safe answer
    # to "where is Redmine?" when the frame cannot say.
    it 'derives no root without a request, or from a script name that is not plainly a path' do
      expect(described_class.site_root(nil)).to be_nil
      ['/a b', '/x"y', '/..', '/redmine/../admin', 'redmine', '/re;dmine', "/r\nx",
       '/r%2fx', '//evil.example'].each do |bad|
        expect(described_class.site_root(request_at(bad))).to be_nil, bad
      end
    end

    it 'puts the bridge script in the frame document and never in the PDF document' do
      expect(described_class.document('<p>x</p>')).to include('rrdOpen')
      expect(RedmineReporterDashboards::ReportDocument.wrap('<p>x</p>')).not_to include('rrdOpen')
    end
  end
  # ------------------------------------------------------------------------------------
  # Trusted templates (Jan, 2026-12-18). The examples above still hold for every untrusted
  # frame: `SANDBOX` and `CONTENT_SECURITY_POLICY` are unchanged and `document` without
  # `trusted:` carries the untrusted policy. A trusted document gets a policy of its own,
  # and that policy reaches this Redmine and nothing else.
  describe 'a trusted document' do
    def trusted_policy
      RedmineReporterDashboards::ReportFrame::TRUSTED_CONTENT_SECURITY_POLICY
    end

    def trusted_directive(name)
      trusted_policy.split(';').map(&:strip).find { |part| part.start_with?("#{name} ") }.to_s
    end

    it 'lets the document use its own origin for requests, frames, forms and images' do
      expect(trusted_directive('connect-src')).to eq("connect-src 'self'")
      expect(trusted_directive('frame-src')).to eq("frame-src 'self'")
      expect(trusted_directive('child-src')).to eq("child-src 'self'")
      expect(trusted_directive('form-action')).to eq("form-action 'self'")
      expect(trusted_directive('img-src')).to eq("img-src 'self' data:")
    end

    it 'names no other host, no wildcard, no eval and no worker' do
      expect(trusted_policy).to start_with("default-src 'none'")
      expect(trusted_policy).not_to include('http')
      expect(trusted_policy).not_to include('*')
      expect(trusted_policy).not_to include("'unsafe-eval'")
      expect(trusted_directive('worker-src')).to eq("worker-src 'none'")
      expect(trusted_directive('script-src')).to eq("script-src 'unsafe-inline' data:")
    end

    # Firefox reads `'self'` in an `about:srcdoc` document as `about:srcdoc`, so with a
    # request the policy names this Redmine's origin beside every `'self'`, and only it.
    it 'names the request origin beside every self, and no path or other host' do
      request = Struct.new(:base_url, :script_name).new('https://redmine.example.com', '/redmine')
      source = described_class.font_source(request)
      with_origin = described_class.policy(source, trusted: true)

      expect(with_origin).to start_with(
        trusted_policy.gsub("'self'", "'self' https://redmine.example.com")
      )
      expect(with_origin.scan('https://redmine.example.com').size).to eq(trusted_policy.scan("'self'").size + 1)
      expect(with_origin).to end_with("; font-src #{source}")
      expect(described_class.policy(source)).not_to include("'self'")
    end

    it 'goes only into a document asked for as trusted' do
      expect(described_class.document('<p>x</p>', trusted: true)).to include(trusted_policy)
      expect(described_class.document('<p>x</p>')).not_to include("'self'")
      expect(described_class.document('<p>x</p>', trusted: false)).to include(policy)
    end
  end
end
