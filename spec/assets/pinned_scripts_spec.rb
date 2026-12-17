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
    RSpec.describe 'pinned external scripts' do
      LIBRARY = 'window.lib = 1;'
      OTHER = 'window.lib = 2; /* changed upstream */'
      URL = 'https://cdn.example/npm/lib@1.0.0/lib.min.js'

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
          policy = policy_from("other.example\n#{URL} #{sri(LIBRARY)}")

          expect(policy.allowlist).to eq(['other.example'])
          expect(policy.pins).to eq(URL => sri(LIBRARY))
          expect(policy.dropped).to eq([])
        end

        it 'drops a URL with no hash after it, and does not allow it' do
          policy = policy_from("#{URL}\nother.example")

          expect(policy.pins).to eq({})
          expect(policy.allowlist).to eq(['other.example'])
          expect(policy.dropped.map { |entry| entry[:reason] })
            .to eq(['a URL needs its hash after it (sha256-…, sha384-… or sha512-…)'])
          expect(policy.fetch_allowed?(:third_party, 'cdn.example', URL)).to be(false)
        end

        it 'drops a hash with no URL before it' do
          policy = policy_from("other.example #{sri(LIBRARY)}")

          expect(policy.dropped.map { |entry| entry[:reason] }).to eq(['a hash with no https URL before it'])
        end

        it 'drops a hash whose length does not fit its algorithm' do
          truncated = sri(LIBRARY)[0..-5]
          policy = policy_from("#{URL} #{truncated}")

          expect(policy.pins).to eq({})
          expect(policy.dropped.first[:reason]).to eq('the hash has the wrong length for its algorithm')
        end

        it 'drops a URL that is not https' do
          policy = policy_from("http://cdn.example/lib.js #{sri(LIBRARY)}")

          expect(policy.pins).to eq({})
          expect(policy.dropped.first[:reason]).to eq('not an https URL with a host and no user name')
        end

        it 'keeps neither hash for a URL listed twice with different hashes' do
          policy = policy_from("#{URL} #{sri(LIBRARY)}\n#{URL} #{sri(OTHER)}")

          expect(policy.pins).to eq({})
          expect(policy.dropped.first[:reason]).to eq('listed twice with different hashes')
        end

        it 'allows a pinned URL on a host that is not otherwise listed, and only that URL' do
          policy = policy_from("#{URL} #{sri(LIBRARY)}")

          expect(policy.allows_host?('cdn.example')).to be(false)
          expect(policy.fetch_allowed?(:third_party, 'cdn.example', URL)).to be(true)
          expect(policy.fetch_allowed?(:third_party, 'cdn.example',
                                       'https://cdn.example/npm/lib@1.0.1/lib.min.js')).to be(false)
        end

        it 'does not let a pin widen a mode that fetches no third-party files' do
          %w[bundled redmine].each do |mode|
            policy = policy_from("#{URL} #{sri(LIBRARY)}", mode: mode)

            expect(policy.fetch_allowed?(:third_party, 'cdn.example', URL)).to be(false), mode
          end
        end

        it 'does not collapse External when the allowlist holds pins only' do
          expect(policy_from("#{URL} #{sri(LIBRARY)}").collapsed?).to be(false)
        end

        it 'compares URLs in one spelling: host case, default port, protocol-relative, fragment' do
          policy = policy_from("#{URL} #{sri(LIBRARY)}")

          expect(policy.pin_for('https://CDN.example:443/npm/lib@1.0.0/lib.min.js#x')).to eq(sri(LIBRARY))
          expect(policy.pin_for('//cdn.example/npm/lib@1.0.0/lib.min.js')).to eq(sri(LIBRARY))
          expect(policy.pin_for('https://cdn.example/npm/lib@1.0.0/lib.min.js?v=2')).to be_nil
        end

        describe '.integrity_match?' do
          it 'reads only the strongest algorithm present, any token of it' do
            weak_wrong = sri(OTHER, 'sha256')
            value = "#{weak_wrong} #{sri(OTHER, 'sha512')} #{sri(LIBRARY, 'sha512')}?opt"

            expect(Policy.integrity_match?(value, LIBRARY)).to be(true)
            expect(Policy.integrity_match?("#{sri(LIBRARY, 'sha256')} #{sri(OTHER, 'sha384')}", LIBRARY))
              .to be(false)
          end

          it 'is nil for a value that names no hash' do
            expect(Policy.integrity_match?('md5-abc', LIBRARY)).to be_nil
          end
        end
      end

      describe Resolver do
        let(:origin) { Origin.from_settings('https', 'redmine.example') }

        def resolve(html, policy:, bytes: LIBRARY)
          fetcher = Class.new do
            define_method(:fetch) do |_reference|
              Fetcher::Fetched.new(bytes: bytes, content_type: 'text/javascript', size: bytes.bytesize)
            end
          end.new
          Resolver.new(policy: policy, local_store: LocalStore.new(roots: {}),
                       engine_capabilities: [:asset_inline], fetcher: fetcher, origin: origin)
                  .call(html)
        end

        it 'inlines a pinned script whose bytes have the pinned hash' do
          resolution = resolve(%(<script src="#{URL}"></script>), policy: policy_from("#{URL} #{sri(LIBRARY)}"))

          expect(resolution.refusals).to eq([])
          expect(resolution.body).to include(LIBRARY)
        end

        it 'refuses a pinned script whose bytes changed, and the document fails with a clear message' do
          resolution = resolve(%(<script src="#{URL}"></script>),
                               policy: policy_from("#{URL} #{sri(LIBRARY)}"), bytes: OTHER)

          expect(resolution.refusals.map(&:integrity_failed?)).to eq([true])
          expect(resolution.refusals.first.reason).to start_with('does not have the hash it is pinned to')
          expect(resolution).to be_blocking
          failure = Render::AssetBinding.apply(resolution: resolution, correlation_id: 'c-1')
          expect(failure).to be_a(Render::Failure)
          expect(failure.message).to include('does not match the hash it must have', URL)
        end

        it "refuses a script whose bytes do not match the template's own integrity attribute" do
          resolution = resolve(%(<script src="#{URL}" integrity="#{sri(OTHER)}"></script>),
                               policy: policy_from('cdn.example'))

          expect(resolution.refusals.map(&:reason)).to eq(['does not match its own integrity attribute'])
          expect(resolution).to be_blocking
        end

        it 'refuses a pinned script whose integrity attribute disagrees, even when the pin matches' do
          resolution = resolve(%(<script src="#{URL}" integrity="#{sri(OTHER)}"></script>),
                               policy: policy_from("#{URL} #{sri(LIBRARY)}"))

          expect(resolution.refusals.map(&:integrity_failed?)).to eq([true])
        end

        it 'refuses an integrity attribute that names no hash, rather than ignoring it' do
          resolution = resolve(%(<script src="#{URL}" integrity="md5-abc"></script>),
                               policy: policy_from('cdn.example'))

          expect(resolution.refusals.map(&:reason))
            .to eq(['has an integrity attribute that names no sha256, sha384 or sha512 hash'])
        end

        it 'accepts a matching integrity attribute on an allowed host, as before' do
          resolution = resolve(%(<script src="#{URL}" integrity="#{sri(LIBRARY)}"></script>),
                               policy: policy_from('cdn.example'))

          expect(resolution.refusals).to eq([])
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
        let(:policy) { policy_from("#{URL} #{sri(LIBRARY)}") }

        def fetcher(status: 200)
          calls = []
          transport = Object.new
          transport.define_singleton_method(:get) do |**options|
            calls << options
            Fetcher::Transport::Response.new(status: status, content_type: 'text/javascript',
                                             body: LIBRARY, timed_out: false, too_large: false)
          end
          [Fetcher.new(policy: policy, http: transport, resolver: ->(_host) { ['93.184.216.34'] }), calls]
        end

        def reference(url)
          Reference.new(raw: url, usage: :script, span: [0, url.length], origin: origin)
        end

        it 'fetches a pinned URL on a host that is not otherwise allowed' do
          subject, calls = fetcher

          expect(subject.fetch(reference(URL))).to be_a(Fetcher::Fetched)
          expect(calls.map { |call| call[:path] }).to eq(['/npm/lib@1.0.0/lib.min.js'])
        end

        it 'refuses another file on the pinned host without asking the network' do
          subject, calls = fetcher

          expect(subject.fetch(reference('https://cdn.example/evil.js')).code).to eq(:not_allowlisted)
          expect(calls).to eq([])
        end

        it 'refuses a redirect from a pinned URL and does not follow it' do
          subject, calls = fetcher(status: 302)

          expect(subject.fetch(reference(URL)).code).to eq(:redirect)
          expect(calls.length).to eq(1)
        end
      end
    end
  end
end
