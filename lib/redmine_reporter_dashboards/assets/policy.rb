# frozen_string_literal: true

require 'digest'
require 'uri'

module RedmineReporterDashboards
  module Assets
    # `asset_policy` — three values, `:bundled` the default (technical-spec.md §5.1,
    # FR-64).
    #
    # | value       | local files    | same-origin Redmine URLs        | third-party URLs |
    # |-------------|----------------|---------------------------------|------------------|
    # | `:bundled`  | inline/upload  | rewritten to disk, NEVER fetched | refused          |
    # | `:redmine`  | inline/upload  | fetched, own https origin only   | refused          |
    # | `:external` | inline/upload  | as `:redmine`                    | fetched, allowlist-only |
    #
    # --- THE TWO PROPERTIES THAT ARE NOT PREFERENCES ---
    #
    # **Per install, never per template.** There is no constructor argument, no register,
    # no Liquid variable and no tag parameter through which a document can reach this
    # object. Template authoring is already a code-execution privilege (INV-9); if it
    # were also a network privilege, the two would compound. T-33's acceptance list
    # states it directly — "a test asserts an author cannot widen egress from template
    # content" — and `spec/assets/resolver_spec.rb` is where that is asserted.
    #
    # **This Redmine's own origin is not listed (Jan, 2026-12-18).** It is known from
    # `Setting.protocol` and `Setting.host_name`, and arrives here as `origin:`, an `Origin`
    # built by the Redmine-facing caller. The allowlist holds external hosts and pinned URLs
    # only. A same-origin reference may be fetched under `:redmine` and `:external` when the
    # origin is a host name served over https (`own_origin_problem` is nil); a host that is
    # unknown, not a host name, or served over http fetches nothing of this Redmine.
    #
    # **What cannot fetch anything fails CLOSED.** §5.1: "an empty allowlist makes `:external`
    # behave exactly as `:bundled` — misconfiguration fails closed". `:redmine` collapses
    # when the own origin cannot be fetched, `:external` when that holds AND the list has no
    # host and no pin. `collapsed?` exists so the settings page can SAY SO rather than
    # leaving an operator to believe a switch took effect (INV-4).
    #
    # --- WHY `from_settings` COERCES AND `new` RAISES ---
    #
    # They answer to different people. `new` is called by this plugin's own code, where a
    # bad mode is a programming error and must be loud. `from_settings` is fed a Hash an
    # operator typed into a web form, where FR-15 applies: typed, bounded, and
    # "over-limit input is dropped with a log line rather than stored". Redmine performs
    # no validation on plugin settings, so this is the only place it can happen.
    class Policy
      MODES = %i[bundled redmine external].freeze
      DEFAULT_MODE = :bundled

      # §5.1's figures. `inline_max_bytes` is the point above which base64 growth costs
      # more than a second round trip; `asset_max_bytes` is a hard refusal.
      DEFAULT_INLINE_MAX_BYTES = 512 * 1024
      DEFAULT_ASSET_MAX_BYTES = 8 * 1024 * 1024

      # Ceilings an operator may lower and not raise. A 300 MB "asset" is a memory
      # exhaustion primitive against a renderer with a wall-clock budget, and the person
      # who would raise it is the person who has not thought about that yet.
      MAX_INLINE_MAX_BYTES = 4 * 1024 * 1024
      MAX_ASSET_MAX_BYTES = 32 * 1024 * 1024
      MIN_BYTES = 1

      # §5.1: "2 s connect, 5 s total", "redirect count 0", "https only". Constants
      # rather than settings, deliberately: each is a security property, and a setting
      # is a thing an operator can be talked into changing.
      CONNECT_TIMEOUT_S = 2
      TOTAL_TIMEOUT_S = 5
      MAX_REDIRECTS = 0
      FETCH_SCHEME = 'https'

      # HOSTS, NOT PATTERNS (§5.1, in those words). `*.example.com` is rejected rather
      # than interpreted, because a pattern language in an allowlist is a place for a
      # mistake to hide — `*.example.com` matching `evil.example.com.attacker.net` is the
      # canonical one. A trailing dot is stripped; anything else non-hostname is dropped.
      HOST_RE = /\A[a-z0-9](?:[a-z0-9\-.]*[a-z0-9])?\z/

      # An allowlist an operator can paste from anywhere: newlines, commas, or spaces.
      ALLOWLIST_SEPARATORS = /[\s,;]+/

      # A PINNED ENTRY (round 3, Jan 2026-12-17): a full https URL followed by the hash its
      # bytes must have, in the form a `<script integrity>` attribute uses. It allows that one
      # URL, whatever the host list says, and a fetch of it whose bytes hash differently is
      # refused. Its length is checked against the algorithm, so a truncated paste is
      # dropped here rather than refusing every render later. Base64 or base64url, padding
      # optional, as the SRI grammar a browser accepts.
      PIN_HASH_RE = %r{\A(sha256|sha384|sha512)-([A-Za-z0-9+/_-]+={0,2})\z}
      PIN_DIGESTS = { 'sha256' => [Digest::SHA256, 32], 'sha384' => [Digest::SHA384, 48],
                      'sha512' => [Digest::SHA512, 64] }.freeze
      PIN_URL_RE = %r{\A[a-z][a-z0-9+.-]*://}i

      class InvalidPolicy < ArgumentError; end

      attr_reader :mode, :allowlist, :pins, :inline_max_bytes, :asset_max_bytes, :dropped, :origin

      # `pins`: { canonical https URL => 'shaNNN-base64' }. `origin`: this Redmine's own
      # `Origin`; an unknown one (the default) lets nothing of this Redmine be fetched.
      def initialize(mode: DEFAULT_MODE, allowlist: [], pins: {},
                     inline_max_bytes: DEFAULT_INLINE_MAX_BYTES,
                     asset_max_bytes: DEFAULT_ASSET_MAX_BYTES,
                     dropped: [], origin: nil)
        @mode = mode.to_sym
        unless MODES.include?(@mode)
          raise InvalidPolicy,
                "#{mode.inspect} is not an asset policy. Known: #{MODES.inspect}. " \
                'Use Policy.from_settings for operator input: it coerces and logs ' \
                'instead of raising, which is what FR-15 asks for.'
        end

        @allowlist = normalize_allowlist(allowlist)
        @pins = normalize_pins(pins)
        @inline_max_bytes = Integer(inline_max_bytes)
        @asset_max_bytes = Integer(asset_max_bytes)
        # A threshold above the hard cap can never fire, which reads as "inline
        # everything" and is not what either number means.
        if @inline_max_bytes > @asset_max_bytes
          raise InvalidPolicy,
                "inline_max_bytes (#{@inline_max_bytes}) is above asset_max_bytes " \
                "(#{@asset_max_bytes}); the threshold would never be reached and the " \
                'refusal would happen first.'
        end

        @dropped = Array(dropped).freeze
        @origin = origin || Origin.new
        raise InvalidPolicy, "origin must be an Origin, not #{@origin.class}" unless @origin.is_a?(Origin)

        freeze
      end

      class << self
        # The operator-facing constructor. Every key is optional, every bad value is
        # replaced by the default and RECORDED in `dropped` — which the caller logs and
        # the settings view shows. Nothing raises: a typo in a text field must not take
        # the render path down.
        def from_settings(settings, logger: nil, origin: nil)
          source = stringify(settings)
          dropped = []

          mode = coerce_mode(source['asset_policy'], dropped)
          allowlist, pins = coerce_allowlist(source['asset_allowlist'], dropped)
          inline_max = coerce_bytes(source['inline_max_bytes'], 'inline_max_bytes',
                                    DEFAULT_INLINE_MAX_BYTES, MAX_INLINE_MAX_BYTES, dropped)
          asset_max = coerce_bytes(source['asset_max_bytes'], 'asset_max_bytes',
                                   DEFAULT_ASSET_MAX_BYTES, MAX_ASSET_MAX_BYTES, dropped)
          # The cross-field rule, applied here rather than raised: lower the threshold to
          # the cap, and say so.
          if inline_max > asset_max
            dropped << { key: 'inline_max_bytes', value: inline_max,
                         reason: "above asset_max_bytes (#{asset_max}); lowered to it" }
            inline_max = asset_max
          end

          dropped.each do |entry|
            logger&.warn(
              "[reporter_dashboards] asset setting #{entry[:key]}=#{entry[:value].inspect} " \
              "dropped: #{entry[:reason]}"
            )
          end

          new(mode: mode, allowlist: allowlist, pins: pins, inline_max_bytes: inline_max,
              asset_max_bytes: asset_max, dropped: dropped, origin: origin)
        end

        # The default, as an object. Used wherever a policy is needed and none has been
        # configured — which must be the safe one, not a nil that a caller interprets.
        def bundled
          new
        end

        private

        def stringify(settings)
          return {} if settings.nil?
          return {} unless settings.respond_to?(:each_pair) || settings.respond_to?(:each)

          settings.to_h { |key, value| [key.to_s, value] }
        rescue StandardError
          {}
        end

        def coerce_mode(raw, dropped)
          return DEFAULT_MODE if raw.nil? || raw.to_s.strip.empty?

          candidate = raw.to_s.strip.downcase.to_sym
          return candidate if MODES.include?(candidate)

          dropped << { key: 'asset_policy', value: raw,
                       reason: "not one of #{MODES.inspect}; using #{DEFAULT_MODE}" }
          DEFAULT_MODE
        end

        # `[hosts, pins]`. A URL token takes the token after it as its hash; a URL without one,
        # and a hash without a URL before it, are dropped and recorded like any bad host.
        # A line that holds a URL is split on whitespace only, because `,` and `;` are legal in
        # a URL path (jsdelivr's `/combine/npm/a,npm/b`); every other line as before.
        def coerce_allowlist(raw, dropped)
          lines = Array(raw.is_a?(Array) ? raw : raw.to_s.split(/\R/)).map(&:to_s)
          tokens = lines.flat_map do |line|
            line.split(line.include?('://') ? /\s+/ : ALLOWLIST_SEPARATORS)
          end.reject(&:empty?)
          hosts = []
          pins = {}
          conflicts = []
          index = 0
          while index < tokens.length
            token = tokens[index]
            index += 1
            if PIN_URL_RE.match?(token)
              hashes = []
              while index < tokens.length && PIN_HASH_RE.match?(tokens[index])
                hashes << tokens[index]
                index += 1
              end
              coerce_pin(token, hashes, pins, conflicts, dropped)
            elsif PIN_HASH_RE.match?(token)
              dropped << { key: 'asset_allowlist', value: token,
                           reason: 'a hash with no https URL before it' }
            else
              coerce_host(token, hosts, dropped)
            end
          end
          [hosts, pins]
        end

        def coerce_host(entry, hosts, dropped)
          host = entry.to_s.strip.downcase.sub(/\.\z/, '')
          return if host.empty?

          if HOST_RE.match?(host)
            hosts << host
          else
            dropped << { key: 'asset_allowlist', value: entry,
                         reason: 'not a bare hostname: hosts, not patterns, no scheme, ' \
                                 'no port, no path (§5.1); a full URL needs its hash after it' }
          end
        end

        # A URL listed again with other hashes keeps NONE of its listings, however often it
        # recurs: which one is meant is not this method's to guess (`conflicts`).
        def coerce_pin(url, hashes, pins, conflicts, dropped)
          key = canonical_url(url)
          value = hashes.join(' ')
          reason =
            if key.nil? then 'not an https URL with a host and no user name'
            elsif hashes.empty?
              'a URL needs its hash after it (sha256-…, sha384-… or sha512-…)'
            elsif hashes.any? { |hash| decode_hash(hash).nil? }
              'the hash has the wrong length for its algorithm'
            elsif conflicts.include?(key) || (pins.key?(key) && !same_hashes?(pins[key], value))
              'listed twice with different hashes'
            end
          if reason.nil?
            pins[key] = value
            return
          end

          dropped << { key: 'asset_allowlist', value: [url, value].reject(&:empty?).join(' '),
                       reason: reason }
          return unless reason.start_with?('listed twice')

          first = pins.delete(key)
          dropped << { key: 'asset_allowlist', value: "#{url} #{first}", reason: reason } if first
          conflicts << key
        end

        # The same set of digests however each is spelled or ordered.
        def same_hashes?(left, right)
          decoded = ->(value) { value.split.map { |token| decode_hash(token) }.uniq.sort }
          decoded.call(left) == decoded.call(right)
        end

        public

        # `[algorithm, digest bytes]` for one `shaNNN-…` token, or nil when it is not one or its
        # length does not fit the algorithm. Base64url and missing padding are read as base64.
        def decode_hash(token)
          match = PIN_HASH_RE.match(token.to_s)
          return nil if match.nil?

          algorithm, encoded = match.captures
          standard = encoded.tr('-_', '+/').delete('=')
          digest = (standard + ('=' * (-standard.length % 4))).unpack1('m0')
          digest.bytesize == PIN_DIGESTS.fetch(algorithm).last ? [algorithm, digest] : nil
        rescue ArgumentError
          nil
        end

        # One spelling per URL, so a pin and a reference compare equal however either is
        # written: https only, host lower-cased, the default port left out, no fragment.
        def canonical_url(text)
          uri = URI.parse(text.to_s.strip)
          return nil unless uri.is_a?(URI::HTTPS) && uri.userinfo.nil?

          host = uri.host.to_s.downcase.delete_suffix('.')
          return nil unless HOST_RE.match?(host)

          port = uri.port == 443 ? '' : ":#{uri.port}"
          path = uri.path.to_s.empty? ? '/' : uri.path
          "https://#{host}#{port}#{path}#{"?#{uri.query}" if uri.query}"
        rescue URI::Error
          nil
        end

        # Whether `bytes` hash to `integrity`, an attribute value of one or more
        # `shaNNN-base64` tokens. As a browser reads one: only the strongest algorithm present
        # counts, and any token of it may match. nil when the value names no hash at all.
        def integrity_match(integrity, bytes)
          named = integrity.to_s.split.map { |token| token.split('?', 2).first }.grep(PIN_HASH_RE)
          return nil if named.empty?

          strongest = named.map { |token| token[/\A[a-z0-9]+/] }
                           .max_by { |algorithm| PIN_DIGESTS.fetch(algorithm).last }
          digest = PIN_DIGESTS.fetch(strongest).first.digest(bytes.to_s)
          named.filter_map { |token| decode_hash(token) }.any? do |algorithm, expected|
            algorithm == strongest && secure_equal?(expected, digest)
          end
        end

        private

        def secure_equal?(left, right)
          left.bytesize == right.bytesize &&
            left.bytes.zip(right.bytes).reduce(0) { |acc, (a, b)| acc | (a ^ b) }.zero?
        end

        def coerce_bytes(raw, key, default, ceiling, dropped)
          return default if raw.nil? || raw.to_s.strip.empty?

          value = Integer(raw.to_s.strip, 10)
          if value < MIN_BYTES
            dropped << { key: key, value: raw, reason: "below #{MIN_BYTES}; using #{default}" }
            return default
          end
          if value > ceiling
            dropped << { key: key, value: raw, reason: "above the #{ceiling}-byte ceiling; clamped" }
            return ceiling
          end

          value
        rescue ArgumentError, TypeError
          dropped << { key: key, value: raw, reason: "not an integer; using #{default}" }
          default
        end
      end

      # What the policy ACTUALLY does, which is not always what it says. §5.1's
      # fail-closed rule lives here and nowhere else, so no caller can forget it.
      def effective_mode
        case mode
        when :redmine then own_origin_problem.nil? ? mode : DEFAULT_MODE
        # A pin is a third-party URL, which only External fetches, so only there does it count.
        when :external then own_origin_problem.nil? || allowlist.any? || pins.any? ? mode : DEFAULT_MODE
        else mode
        end
      end

      # Why this Redmine's own URLs cannot be fetched, or nil when they can: `:unknown` when
      # its host name is not set or is not a host name (an IPv6 literal, an underscore),
      # `:http` when it is served over anything but https, the only scheme a fetch uses.
      def own_origin_problem
        return :unknown unless origin.known? && HOST_RE.match?(origin.host)
        return :http unless origin.scheme == FETCH_SCHEME

        nil
      end

      def collapsed?
        effective_mode != mode
      end

      def bundled?
        effective_mode == DEFAULT_MODE
      end

      # `classification` is a `Reference` classification, and only two of them can
      # reach the network at all.
      def may_fetch?(classification)
        case effective_mode
        when :redmine then classification == :same_origin
        when :external then %i[same_origin third_party].include?(classification)
        else false
        end
      end

      def allows_host?(host)
        return false if host.nil?

        allowlist.include?(host.to_s.downcase.sub(/\.\z/, ''))
      end

      # BOTH conditions, in one place. A permitted class with an unlisted host is a
      # refusal, and so is a listed host in a class the mode does not permit — the
      # allowlist is not a bypass of the mode. A pinned URL counts as listed, for itself only.
      # A same-origin reference needs no listing: `Reference` already matched its host and
      # port to `origin`, and only an origin that may be fetched lets it through.
      #
      # A HOST LINE STILL ADMITS EVERY FILE ON ITS HOST, a pin on that host included (Jan,
      # 2026-12-17): the host line already trusts the host. The pin keeps checking its exact
      # URL against the hash; the settings page warns that it protects only that URL
      # (`pins_on_listed_hosts`).
      def fetch_allowed?(classification, host, url = nil)
        return false unless may_fetch?(classification)
        return own_origin_problem.nil? if classification == :same_origin

        allows_host?(host) || (pins_active? && !pin_for(url).nil?)
      end

      # Pins are third-party URLs, which only External fetches; under any other mode they
      # allow nothing (their hash is still checked on a file that is fetched anyway).
      def pins_active?
        effective_mode == :external && !pins.empty?
      end

      # The pinned URLs whose host is also listed as a host line, which therefore admits any
      # other file on that host without a hash.
      def pins_on_listed_hosts
        pins.keys.select { |url| allows_host?(URI.parse(url).host) }
      end

      # The hash `url` is pinned to, or nil. A protocol-relative URL is read as https, which
      # is the only scheme a fetch uses.
      def pin_for(url)
        return nil if url.nil? || pins.empty?

        text = url.to_s.strip
        text = "https:#{text}" if text.start_with?('//')
        key = self.class.canonical_url(text)
        key && pins[key]
      end

      def to_h
        { 'mode' => mode.to_s, 'effective_mode' => effective_mode.to_s,
          'collapsed' => collapsed?, 'allowlist' => allowlist, 'pins' => pins,
          'inline_max_bytes' => inline_max_bytes, 'asset_max_bytes' => asset_max_bytes }.freeze
      end

      private

      def normalize_pins(pins)
        pins.to_h.each_with_object({}) do |(url, hash), out|
          key = self.class.canonical_url(url)
          unless key && !hash.to_s.split.empty? && hash.to_s.split.all? { |token| self.class.decode_hash(token) }
            raise InvalidPolicy, "#{url.inspect} => #{hash.inspect} is not a pinned https URL " \
                                 'and hash. Use Policy.from_settings for operator input.'
          end

          out[key] = hash.to_s.freeze
        end.freeze
      end

      def normalize_allowlist(list)
        Array(list).map { |host| host.to_s.strip.downcase.sub(/\.\z/, '') }
                   .reject(&:empty?)
                   .tap do |hosts|
          bad = hosts.reject { |host| HOST_RE.match?(host) }
          unless bad.empty?
            raise InvalidPolicy,
                  "#{bad.inspect} are not bare hostnames. §5.1: hosts, not patterns. " \
                  'Use Policy.from_settings for operator input.'
          end
        end.uniq.freeze
      end
    end
  end
end
