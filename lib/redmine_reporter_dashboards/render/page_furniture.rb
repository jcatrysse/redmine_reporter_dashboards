# frozen_string_literal: true

module RedmineReporterDashboards
  module Render
    # Header and footer as STRUCTURED SLOTS, never as HTML (technical-spec.md §5).
    #
    # The reason is not tidiness. A template that emits engine-native footer markup —
    # wkhtmltopdf's `[page]`, Chromium's `class="pageNumber"`, a `@bottom-right` rule —
    # is soldered to the engine that understands it, and swapping engines silently
    # changes the footer into literal text or nothing at all. Slots plus a CLOSED token
    # set can be compiled to whatever each engine speaks, and the template author never
    # names an engine.
    #
    # The last four tokens exist so a PDF someone e-mails you six months later can say
    # which engine drew it and how long it took.
    class PageFurniture
      TOKENS = %w[
        page pages title date time datetime project template
        plugin_version engine render_duration_ms
      ].freeze

      TOKEN_PATTERN = /\{\{\s*([a-z_]+)\s*\}\}/.freeze

      DEFAULT_FONT_SIZE_PT = 9
      DEFAULT_HEIGHT_MM = 12

      # The tokens a TEMPLATE'S header/footer text may use. Narrower than TOKENS on purpose:
      # `page`/`pages`/`date` are spelled by the engine, `project`/`template` are resolved
      # by `parse` below, and the rest (`title`, `time`, `datetime`, `plugin_version`,
      # `engine`, `render_duration_ms`) have no resolver on the production path, so they
      # would reach the reader as literal `{{engine}}`. Refusing them when the author
      # saves is the only moment the author can still be told.
      TEMPLATE_TOKENS = %w[page pages date project template].freeze

      # `left | right` or `left | center | right`; no separator means one centred text.
      SLOT_SEPARATOR = '|'
      MAX_SLOTS = 3

      class UnknownToken < ArgumentError; end
      class TooManySlots < ArgumentError; end

      # A template's plain-text field as structured slots, or nil when it is blank.
      #
      #   "Page {{page}} of {{pages}}"          -> centre
      #   "{{project}} | Page {{page}}"         -> left, right
      #   "Confidential | {{template}} | {{date}}" -> left, centre, right
      #
      # `values` resolves the tokens that are facts about the render (`project`,
      # `template`) BEFORE the request is built. A value is stripped of `{{`, `}}` and `|`
      # so a project called "{{page}}" cannot become a token and cannot move a slot.
      # RAISES UnknownToken / TooManySlots; the model turns both into a validation
      # error, and `ReportRun` never sees them because only a valid text is saved.
      def self.parse(text, values: {})
        raw = text.to_s
        return nil if raw.strip.empty?

        parts = raw.split(SLOT_SEPARATOR, -1).map(&:strip)
        if parts.length > MAX_SLOTS
          raise TooManySlots, "a header or footer has at most #{MAX_SLOTS} parts " \
                              "separated by #{SLOT_SEPARATOR}, got #{parts.length}"
        end

        stray = parts.join.scan(TOKEN_PATTERN).flatten.uniq - TEMPLATE_TOKENS
        if stray.any?
          raise UnknownToken,
                "#{stray.map { |t| "{{#{t}}}" }.join(', ')} cannot be used here. " \
                "Use: #{TEMPLATE_TOKENS.map { |t| "{{#{t}}}" }.join(' ')}"
        end

        resolved = parts.map { |part| resolve(part, values) }
        return nil if resolved.all?(&:empty?)

        slots = case resolved.length
                when 1 then { center: resolved[0] }
                when 2 then { left: resolved[0], right: resolved[1] }
                else { left: resolved[0], center: resolved[1], right: resolved[2] }
                end
        new(**slots)
      end

      def self.resolve(part, values)
        part.gsub(TOKEN_PATTERN) do
          name = Regexp.last_match(1)
          next Regexp.last_match(0) unless values.key?(name)

          values[name].to_s.gsub(/\{\{|\}\}|#{Regexp.escape(SLOT_SEPARATOR)}/, ' ').gsub(/\s+/, ' ').strip
        end
      end
      private_class_method :resolve

      attr_reader :left, :center, :right, :font_size_pt, :height_mm, :separator

      def initialize(left: '', center: '', right: '',
                     font_size_pt: DEFAULT_FONT_SIZE_PT, height_mm: DEFAULT_HEIGHT_MM,
                     separator: false)
        @left = validate_slot(left, :left)
        @center = validate_slot(center, :center)
        @right = validate_slot(right, :right)
        @font_size_pt = Integer(font_size_pt)
        @height_mm = Integer(height_mm)
        @separator = separator ? true : false
        freeze
      end

      def empty?
        left.empty? && center.empty? && right.empty?
      end

      def slots
        { 'left' => left, 'center' => center, 'right' => right }.freeze
      end

      # Every token used across the three slots, for an engine adapter to resolve.
      def tokens_used
        slots.values.flat_map { |slot| slot.scan(TOKEN_PATTERN).flatten }.uniq.freeze
      end

      def to_h
        { 'left' => left, 'center' => center, 'right' => right,
          'font_size_pt' => font_size_pt, 'height_mm' => height_mm,
          'separator' => separator }.freeze
      end

      private

      # Literal text plus tokens from the closed set. An unknown token RAISES rather
      # than passing through: passing it through means it reaches the reader as
      # `{{pgae}}` in a document they were told was finished, and the author never
      # learns. Raising here is caught by the caller and becomes a typed Failure.
      def validate_slot(text, slot)
        value = text.to_s
        unknown = value.scan(TOKEN_PATTERN).flatten.reject { |token| TOKENS.include?(token) }
        return value.freeze if unknown.empty?

        raise UnknownToken,
              "page furniture #{slot} slot uses #{unknown.map { |t| "{{#{t}}}" }.join(', ')}, " \
              "which is not in the closed token set. Known: #{TOKENS.map { |t| "{{#{t}}}" }.join(' ')}"
      end
    end
  end
end
