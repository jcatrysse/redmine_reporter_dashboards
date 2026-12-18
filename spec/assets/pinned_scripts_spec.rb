# frozen_string_literal: true

require 'digest'

require_relative '../spec_helper'
require_relative '../../lib/redmine_reporter_dashboards/assets'
require_relative '../../lib/redmine_reporter_dashboards/render/asset_binding'

# Round 3 (Jan, 2026-12-17): an `asset_allowlist` entry may be a full https URL followed by the
# hash its bytes must have. That URL is then allowed even where its host is not listed, a fetch
# of it whose bytes hash differently is refused, and a template's own `integrity` attribute
# must match as well. A refusal fails the document; nothing is drawn with a changed library.
module RedmineReporterDashboards
  module Assets
    PIN_LIBRARY = 'window.lib = 1;'
    PIN_OTHER = 'window.lib = 2; /* changed upstream */'
    PIN_URL = 'https://cdn.example/npm/lib@1.0.0/lib.min.js'

    RSpec.describe 'pinned external scripts' do
      def sri(bytes, algorithm = 'sha384')
        digest = { 'sha256' => Digest::SHA256, 'sha384' => Digest::SHA384,
                   'sha512' => Digest::SHA512 }.fetch(algorithm).digest(bytes)
        "#{algorithm}-#{[digest].pack('m0')}"
      end

      def policy_from(allowlist, mode: 'external')
        Policy.from_settings({ 'asset_policy' => mode, 'asset_allowlist' => allowlist })
      end

      describe Policy do
        it 'reads a URL followed by its hash as a pin, and a host as a host' do
          policy = policy_from("other.example\n#{PIN_URL} #{sri(PIN_LIBRARY)}")

          expect(policy.allowlist).to eq(['other.example'])
          expect(policy.pins).to eq(PIN_URL => sri(PIN_LIBRARY))
          expect(policy.dropped).to eq([])
        end

        it 'drops a URL with no hash after it, and does not allow it' do
          policy = policy_from("#{PIN_URL}\nother.example")

          expect(policy.pins).to eq({})
          expect(policy.allowlist).to eq(['other.example'])
          expect(policy.dropped.map { |entry| entry.fetch(:reason) })
            .to eq(['a URL needs its hash after it (sha256-…, sha384-… or sha512-…)'])
          expect(policy.fetch_allowed?(:third_party, 'cdn.example', PIN_URL)).to be(false)
        end

        it 'reads the same hashes in another order or spelling as the same pin' do
          plain = sri(PIN_LIBRARY, 'sha256')
          url_safe = plain.tr('+/', '-_').delete('=')
          policy = policy_from("#{PIN_URL} #{plain} #{sri(PIN_LIBRARY)}\n#{PIN_URL} #{sri(PIN_LIBRARY)} #{url_safe}")

          expect(policy.dropped).to eq([])
          expect(policy.pin_for(PIN_URL)).not_to be_nil
        end

        it 'keeps none of the listings of a URL listed again with another hash, however often' do
          policy = policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}\n#{PIN_URL} #{sri(PIN_OTHER)}\n" \
                               "#{PIN_URL} #{sri(PIN_LIBRARY)}")

          expect(policy.pins).to eq({})
          expect(policy.dropped.length).to eq(3)
        end

        it 'reads base64url and an unpadded hash, as a browser does' do
          url_safe = sri(PIN_LIBRARY, 'sha256').tr('+/', '-_').delete('=')
          policy = policy_from("#{PIN_URL} #{url_safe}")

          expect(policy.pins).to eq(PIN_URL => url_safe)
          expect(Policy.integrity_match(url_safe, PIN_LIBRARY)).to be(true)
        end

        it 'takes several hashes after one URL, and a URL with commas in its path' do
          combined = 'https://cdn.example/combine/npm/a@1,npm/b@2'
          policy = policy_from("#{combined} #{sri(PIN_OTHER, 'sha256')} #{sri(PIN_LIBRARY)}")

          expect(policy.dropped).to eq([])
          expect(policy.pin_for(combined)).to eq("#{sri(PIN_OTHER, 'sha256')} #{sri(PIN_LIBRARY)}")
        end

        # Jan, 2026-12-18: Redmine fetches this Redmine's own origin only, so a list of pins
        # neither helps nor collapses it; only the own origin decides.
        it 'leaves pins inactive under Redmine, whose mode only its own origin decides' do
          usable = Policy.from_settings({ 'asset_policy' => 'redmine', 'asset_allowlist' => "#{PIN_URL} #{sri(PIN_LIBRARY)}" },
                                        origin: Origin.from_settings('https', 'redmine.example'))

          expect(usable.collapsed?).to be(false)
          expect(usable.pins_active?).to be(false)
          expect(policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}", mode: 'redmine').collapsed?).to be(true)
        end

        it 'drops a hash with no URL before it' do
          policy = policy_from("other.example #{sri(PIN_LIBRARY)}")

          expect(policy.dropped.map { |entry| entry.fetch(:reason) }).to eq(['a hash with no https URL before it'])
        end

        it 'drops a hash whose length does not fit its algorithm' do
          truncated = sri(PIN_LIBRARY)[0..-5]
          policy = policy_from("#{PIN_URL} #{truncated}")

          expect(policy.pins).to eq({})
          expect(policy.dropped.first[:reason]).to eq('the hash has the wrong length for its algorithm')
        end

        it 'drops a URL that is not https' do
          policy = policy_from("http://cdn.example/lib.js #{sri(PIN_LIBRARY)}")

          expect(policy.pins).to eq({})
          expect(policy.dropped.first[:reason]).to eq('not an https URL with a host and no user name')
        end

        it 'keeps neither hash for a URL listed twice with different hashes' do
          policy = policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}\n#{PIN_URL} #{sri(PIN_OTHER)}")

          expect(policy.pins).to eq({})
          expect(policy.dropped.first[:reason]).to eq('listed twice with different hashes')
        end

        it 'allows a pinned URL on a host that is not otherwise listed, and only that URL' do
          policy = policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}")

          expect(policy.allows_host?('cdn.example')).to be(false)
          expect(policy.fetch_allowed?(:third_party, 'cdn.example', PIN_URL)).to be(true)
          expect(policy.fetch_allowed?(:third_party, 'cdn.example',
                                       'https://cdn.example/npm/lib@1.0.1/lib.min.js')).to be(false)
        end

        # Jan, 2026-12-17: a host line trusts its whole host, a pin on that host included. The
        # pin protects only its exact URL, and the settings page says so.
        it 'lets a host line admit other files on a pinned host, and names that pin as exposed' do
          policy = policy_from("cdn.example\nother.example\n#{PIN_URL} #{sri(PIN_LIBRARY)}")

          ["#{PIN_URL}?v=1", PIN_URL.sub('/lib.min.js', '/./lib.min.js'), 'https://cdn.example/other.js'].each do |variant|
            expect(policy.fetch_allowed?(:third_party, 'cdn.example', variant)).to be(true), variant
          end
          expect(policy.pins_on_listed_hosts).to eq([PIN_URL])
          expect(policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}").pins_on_listed_hosts).to eq([])
        end

        it 'does not let a pin widen a mode that fetches no third-party files' do
          %w[bundled redmine].each do |mode|
            policy = policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}", mode: mode)

            expect(policy.fetch_allowed?(:third_party, 'cdn.example', PIN_URL)).to be(false), mode
          end
        end

        it 'does not collapse External when the allowlist holds pins only' do
          expect(policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}").collapsed?).to be(false)
        end

        it 'compares URLs in one spelling: host case, default port, protocol-relative, fragment' do
          policy = policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}")

          expect(policy.pin_for('https://CDN.example:443/npm/lib@1.0.0/lib.min.js#x')).to eq(sri(PIN_LIBRARY))
          expect(policy.pin_for('//cdn.example/npm/lib@1.0.0/lib.min.js')).to eq(sri(PIN_LIBRARY))
          expect(policy.pin_for('https://cdn.example/npm/lib@1.0.0/lib.min.js?v=2')).to be_nil
        end

        describe '.integrity_match' do
          it 'reads only the strongest algorithm present, any token of it' do
            weak_wrong = sri(PIN_OTHER, 'sha256')
            value = "#{weak_wrong} #{sri(PIN_OTHER, 'sha512')} #{sri(PIN_LIBRARY, 'sha512')}?opt"

            expect(Policy.integrity_match(value, PIN_LIBRARY)).to be(true)
            expect(Policy.integrity_match("#{sri(PIN_LIBRARY, 'sha256')} #{sri(PIN_OTHER, 'sha384')}", PIN_LIBRARY))
              .to be(false)
          end

          it 'is nil for a value that names no hash' do
            expect(Policy.integrity_match('md5-abc', PIN_LIBRARY)).to be_nil
          end
        end
      end

      describe Resolver do
        let(:origin) { Origin.from_settings('https', 'redmine.example') }

        def resolve(html, policy:, bytes: PIN_LIBRARY, capabilities: [:asset_inline])
          fetcher = Class.new do
            define_method(:fetch) do |_reference|
              Fetcher::Fetched.new(bytes: bytes, content_type: 'text/javascript', size: bytes.bytesize)
            end
          end.new
          Resolver.new(policy: policy, local_store: LocalStore.new(roots: {}),
                       engine_capabilities: capabilities, fetcher: fetcher, origin: origin)
                  .call(html)
        end

        it 'admits a variant of the pinned URL through the host line, and still checks the exact URL' do
          policy = policy_from("cdn.example\n#{PIN_URL} #{sri(PIN_LIBRARY)}")
          variant = resolve(%(<script src="#{PIN_URL}?v=1"></script>), policy: policy, bytes: PIN_OTHER)
          exact = resolve(%(<script src="#{PIN_URL}"></script>), policy: policy, bytes: PIN_OTHER)

          expect(variant.refusals).to eq([])
          expect(exact.refusals.map(&:integrity_failed?)).to eq([true])
        end

        it 'says Redmine fetches nothing because its host name is unknown, pins or not' do
          resolution = resolve(%(<script src="/app.js"></script>),
                               policy: policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}", mode: 'redmine'))

          expect(resolution.refusals.first.reason)
            .to include("this Redmine's host name (Setting.host_name) is not set or is not a host name, " \
                        'so asset_policy redmine behaves as bundled')
        end

        it 'inlines a pinned script whose bytes have the pinned hash' do
          resolution = resolve(%(<script src="#{PIN_URL}"></script>), policy: policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}"))

          expect(resolution.refusals).to eq([])
          expect(resolution.body).to include(PIN_LIBRARY)
        end

        it 'refuses a pinned script whose bytes changed, and the document fails with a clear message' do
          resolution = resolve(%(<script src="#{PIN_URL}"></script>),
                               policy: policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}"), bytes: PIN_OTHER)

          expect(resolution.refusals.map(&:integrity_failed?)).to eq([true])
          expect(resolution.refusals.first.reason).to start_with('does not have the hash it is pinned to')
          expect(resolution).to be_blocking
          failure = Render::AssetBinding.apply(resolution: resolution, correlation_id: 'c-1')
          expect(failure).to be_a(Render::Failure)
          expect(failure.message).to include('does not match the hash it must have', PIN_URL, '(External hosts)')
        end

        # Trusted templates (2026-12-18): bytes fetched at render time that neither a pin nor an
        # integrity attribute fixes are counted, because no trust digest can cover them.
        it 'counts a script a host line admits as fetched unpinned, and a pinned or checked one not' do
          pinned = resolve(%(<script src="#{PIN_URL}"></script>), policy: policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}"))
          checked = resolve(%(<script src="#{PIN_URL}" integrity="#{sri(PIN_LIBRARY)}"></script>),
                            policy: policy_from('cdn.example'))
          hosted = resolve(%(<script src="#{PIN_URL}"></script>), policy: policy_from('cdn.example'))

          expect([pinned, checked, hosted].map { |r| r.counts.values_at(:fetched, :fetched_unpinned) })
            .to eq([[1, 0], [1, 0], [1, 1]])
        end

        # This Redmine's own images, stylesheets and fonts do not count (Jan, 2026-12-18); its own
        # origin is in the trust's digest. Its scripts and SVG, and every file from elsewhere,
        # fetched unpinned can change after the trust and count, and are named.
        it "counts every unpinned fetch but this Redmine's own images, stylesheets and fonts" do
          answers = { '.png' => ["\x89PNG".b, 'image/png'], '.svg' => ['<svg/>', 'image/svg+xml'],
                      '.css' => ['@font-face { font-family: F; src: url(/fonts/f.woff2) } p { color: red }', 'text/css'],
                      '.woff2' => ["wOF2".b, 'font/woff2'], '.js' => [PIN_LIBRARY, 'text/javascript'] }
          fetcher = Class.new do
            define_method(:fetch) do |reference|
              bytes, type = answers.fetch(File.extname(reference.url.split(/[?#]/, 2).first))
              Fetcher::Fetched.new(bytes: bytes, content_type: type, size: bytes.bytesize)
            end
          end.new
          counts = lambda do |html, policy|
            resolution = Resolver.new(policy: policy, local_store: LocalStore.new(roots: {}),
                                      engine_capabilities: [:asset_inline], fetcher: fetcher,
                                      origin: policy.origin).call(html)
            expect(resolution.refusals).to eq([])
            expect(resolution.unpinned.size).to eq(resolution.counts[:fetched_unpinned])
            resolution.counts.values_at(:fetched, :fetched_unpinned)
          end
          own = 'https://redmine.example/projects/p/repository/raw'
          redmine = Policy.new(mode: :redmine, origin: origin)
          sub = Policy.new(mode: :redmine, origin: Origin.parse('https://redmine.example/redmine'))

          expect(counts.call(%(<img src="#{own}/logo.png"><img src="/projects/p/logo.png">), redmine)).to eq([2, 0])
          expect(counts.call(%(<img src="#{own}/logo.svg">), redmine)).to eq([1, 1])
          expect(counts.call(%(<svg><use href="#{own}/icons.svg"/></svg>), redmine)).to eq([1, 1])
          expect(counts.call(%(<link rel="stylesheet" href="#{own}/look.css">), redmine)).to eq([2, 0])
          expect(counts.call('<style>@font-face { font-family: G; src: url(/fonts/g.woff2) }</style>', redmine))
            .to eq([1, 0])
          expect(counts.call(%(<script src="#{own}/app.js"></script>), redmine)).to eq([1, 1])
          expect(counts.call(%(<script src="#{own}/app.js" integrity="#{sri(PIN_LIBRARY)}"></script>), redmine))
            .to eq([1, 0])
          expect(counts.call('<img src="https://redmine.example/redmine/logo.png">', sub)).to eq([1, 0])
          expect(counts.call('<img src="https://redmine.example/other-app/logo.png">', sub)).to eq([1, 1])
          expect(counts.call('<img src="https://redmine.example/redmine/../other-app/logo.png">', sub))
            .to eq([1, 1])
          expect(counts.call('<link rel="stylesheet" href="https://redmine.example/other-app/look.css">', sub))
            .to eq([2, 2])
          expect(counts.call('<img src="https://redmine.example/redmine/%2E%2e/other-app/logo.png">', sub))
            .to eq([1, 1])
          expect(counts.call('<img src="https://cdn.example/logo.png">',
                             Policy.new(mode: :external, allowlist: %w[cdn.example], origin: origin)))
            .to eq([1, 1])

          named = Resolver.new(policy: redmine, local_store: LocalStore.new(roots: {}),
                               engine_capabilities: [:asset_inline], fetcher: fetcher, origin: redmine.origin)
                          .call(%(<script src="#{own}/app.js?key=s3cret"></script><img src="#{own}/i.svg#a">) +
                                %(<img src="#{own}/i.png">))
          expect(named.unpinned).to eq(["#{own}/app.js", "#{own}/i.svg"])
        end

        it "refuses a script whose bytes do not match the template's own integrity attribute" do
          resolution = resolve(%(<script src="#{PIN_URL}" integrity="#{sri(PIN_OTHER)}"></script>),
                               policy: policy_from('cdn.example'))

          expect(resolution.refusals.map(&:reason)).to eq(['does not match its own integrity attribute'])
          expect(resolution).to be_blocking
        end

        it 'refuses a pinned script whose integrity attribute disagrees, even when the pin matches' do
          resolution = resolve(%(<script src="#{PIN_URL}" integrity="#{sri(PIN_OTHER)}"></script>),
                               policy: policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}"))

          expect(resolution.refusals.map(&:integrity_failed?)).to eq([true])
        end

        it 'refuses an integrity attribute that names no hash, rather than ignoring it' do
          resolution = resolve(%(<script src="#{PIN_URL}" integrity="md5-abc"></script>),
                               policy: policy_from('cdn.example'))

          expect(resolution.refusals.map(&:reason))
            .to eq(['has an integrity attribute that names no sha256, sha384 or sha512 hash'])
        end

        it 'accepts a matching integrity attribute on an allowed host, and inlines it as a block' do
          html = %(<script src="#{PIN_URL}" integrity="#{sri(PIN_LIBRARY)}" crossorigin="anonymous"></script>)
          resolution = resolve(html, policy: policy_from('cdn.example'))

          expect(resolution.refusals).to eq([])
          expect(resolution.body).to eq("<script>\n#{PIN_LIBRARY}\n</script>")
          expect(resolution.degradations).to eq([])
        end

        # Its nested url() is embedded, so the bytes no longer have the attribute's hash; only a
        # <style> block drops the attribute. Kept as an element, the engine would refuse it.
        it 'refuses a checked stylesheet that refers to other files where it cannot become a block' do
          css = 'a { background: url(https://cdn.example/i.png) } /* </style> */'
          html = %(<link rel="stylesheet" href="https://cdn.example/s.css" integrity="#{sri(css)}">)

          resolution = resolve(html, policy: policy_from('cdn.example'), bytes: css)

          expect(resolution.refusals.map(&:reason)).to eq(
            ['has an integrity attribute and refers to other files, so its embedded copy differs ' \
             'from the file it names; it can only be embedded as a style element, and this ' \
             'element cannot be']
          )
        end

        # Round 3b: uploaded, the checked element is rebuilt without its integrity attribute.
        it 'uploads the same checked stylesheet as a plain link without integrity' do
          css = 'a { background: url(https://cdn.example/i.png) } /* </style> */'
          html = %(<link rel="stylesheet" href="https://cdn.example/s.css" integrity="#{sri(css)}">)

          resolution = resolve(html, policy: policy_from('cdn.example'), bytes: css,
                                     capabilities: [:asset_upload])

          expect(resolution.refusals).to eq([])
          expect(resolution.body).to match(/\A<link rel="stylesheet" href="rrd-asset-[0-9a-f]{32}\.\w+">\z/)
        end

        it 'embeds the same checked stylesheet as a block where it can' do
          css = 'a { background: url(https://cdn.example/i.png) }'
          html = %(<link rel="stylesheet" href="https://cdn.example/s.css" integrity="#{sri(css)}">)

          resolution = resolve(html, policy: policy_from('cdn.example'), bytes: css)

          expect(resolution.refusals).to eq([])
          expect(resolution.body).to start_with('<style>')
        end

        # Round 3b: on the upload path a checked element loses integrity and crossorigin, which
        # an engine loading the file under its own path might refuse.
        it 'uploads a checked script as a plain element, without integrity and crossorigin' do
          html = %(<script src="#{PIN_URL}" integrity="#{sri(PIN_LIBRARY)}" crossorigin="anonymous"></script>)

          resolution = resolve(html, policy: policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}"),
                                     capabilities: [:asset_upload])

          expect(resolution.refusals).to eq([])
          expect(resolution.body).to match(%r{\A<script src="rrd-asset-[0-9a-f]{32}\.js"></script>\z})
          expect(resolution.assets.values.map { |asset| asset.fetch('bytes') }).to eq([PIN_LIBRARY])
        end

        it 'keeps the attributes of an uploaded script that carries something else as well' do
          html = %(<script src="#{PIN_URL}" integrity="#{sri(PIN_LIBRARY)}" defer></script>)

          resolution = resolve(html, policy: policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}"),
                                     capabilities: [:asset_upload])

          expect(resolution.body).to include('integrity=', 'defer')
        end

        it 'checks the first of two integrity attributes, the one a browser reads' do
          html = %(<script src="#{PIN_URL}" integrity="#{sri(PIN_OTHER)}" integrity="#{sri(PIN_LIBRARY)}"></script>)
          resolution = resolve(html, policy: policy_from('cdn.example'))

          expect(resolution.refusals.map(&:integrity_failed?)).to eq([true])
        end

        it 'never leaves out a pinned image whose bytes changed, as it may an unreachable one' do
          image = 'https://cdn.example/logo.png'
          resolution = resolve(%(<img src="#{image}">), policy: policy_from("#{image} #{sri('PNG')}"),
                                                        bytes: 'other')

          expect(resolution.refusals.map(&:droppable?)).to eq([false])
          expect(resolution).to be_blocking
        end
      end

      describe Fetcher do
        let(:origin) { Origin.from_settings('https', 'redmine.example') }
        let(:policy) { policy_from("#{PIN_URL} #{sri(PIN_LIBRARY)}") }

        def fetcher(status: 200)
          calls = []
          transport = Object.new
          transport.define_singleton_method(:get) do |**options|
            calls << options
            Fetcher::Transport::Response.new(status: status, content_type: 'text/javascript',
                                             body: PIN_LIBRARY, timed_out: false, too_large: false)
          end
          [Fetcher.new(policy: policy, http: transport, resolver: ->(_host) { ['93.184.216.34'] }), calls]
        end

        def reference(url)
          Reference.new(raw: url, usage: :script, span: [0, url.length], origin: origin)
        end

        it 'fetches a pinned URL on a host that is not otherwise allowed' do
          subject, calls = fetcher

          expect(subject.fetch(reference(PIN_URL))).to be_a(Fetcher::Fetched)
          expect(calls.map { |call| call.fetch(:path) }).to eq(['/npm/lib@1.0.0/lib.min.js'])
        end

        it 'refuses another file on the pinned host without asking the network' do
          subject, calls = fetcher

          expect(subject.fetch(reference('https://cdn.example/evil.js')).code).to eq(:not_allowlisted)
          expect(calls).to eq([])
        end

        it 'refuses a redirect from a pinned URL and does not follow it' do
          subject, calls = fetcher(status: 302)

          expect(subject.fetch(reference(PIN_URL)).code).to eq(:redirect)
          expect(calls.length).to eq(1)
        end
      end
    end
  end
end
