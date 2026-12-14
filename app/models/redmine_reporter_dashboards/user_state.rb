# frozen_string_literal: true

require 'json'

module RedmineReporterDashboards
  # Build H1 (Jan, 2026-12-14) — one remembered value, for one reader, in one report block.
  #
  # A report frame is `sandbox="allow-scripts"` (an opaque origin), so it has no cookies and
  # no localStorage, and that is deliberate. An interactive template asks the parent page
  # instead (`{ rrdState: … }`), the parent asks `UserStatesController`, and the value lands
  # here.
  #
  # --- WHAT BOUNDS IT, AND WHERE ---
  #
  # Every limit is a validation on this model, so no caller can write around it:
  #
  #   * the KEY matches KEY_PATTERN: lower-case, a letter or digit first, at most 64;
  #   * the VALUE is valid JSON of at most MAX_VALUE_BYTES, stored as the parser
  #     re-serialised it, never as the bytes that arrived;
  #   * at most MAX_KEYS_PER_SCOPE keys per (user, scope).
  #
  # The scope is `UserStateScope`'s answer, derived by the SERVER from the block's identity.
  # Nothing here accepts a scope from the frame, and there is no reader of this table other
  # than the endpoint, which only ever reads the current user's own rows. An administrator
  # sees no state contents anywhere in the interface.
  #
  # --- THE TEMPLATE ---
  #
  # A row remembers the template the block showed when it was written. Reads filter on the
  # block's CURRENT template, so a block that switches template starts from nothing rather
  # than handing one template's state to another. The stale rows are deleted by the next
  # write into the scope, and by `Template`'s `dependent: :delete_all`.
  class UserState < RedmineReporterDashboards::Compat.base_record
    self.table_name = 'reporter_dashboards_user_states'

    KEY_PATTERN = /\A[a-z0-9][a-z0-9_.-]{0,63}\z/
    MAX_VALUE_BYTES = 16 * 1024
    MAX_KEYS_PER_SCOPE = 50
    MAX_SCOPE_KEY_LENGTH = 128

    # The codes the endpoint answers with. A closed set, because the frame's helper matches
    # on them and a typo would be a new category nobody handles.
    ERRORS = %w[invalid_key invalid_value value_too_large too_many_keys].freeze

    belongs_to :user
    belongs_to :template, class_name: 'RedmineReporterDashboards::Template'

    validates :scope_key, presence: true, length: { maximum: MAX_SCOPE_KEY_LENGTH }
    validate :key_is_well_formed
    validate :value_is_bounded_json
    validate :scope_has_room, on: :create

    scope :in_scope, lambda { |user, scope|
      where(user_id: user.id, scope_key: scope.scope_key, template_id: scope.template_id)
    }

    class << self
      def valid_key?(key)
        key.is_a?(String) && KEY_PATTERN.match?(key)
      end

      # The value as stored: parsed, then generated again, so what is kept is what the JSON
      # parser understood rather than the bytes that arrived. nil when it is not JSON.
      #
      # SIZE FIRST, then parse: a 4 MB body is refused before the parser sees it (independent
      # review F4). `GeneratorError` is rescued with the parse errors, because `1e400` PARSES
      # (to Infinity) and only fails to generate: unrescued it was a 500 (review F1).
      def canonical(raw)
        return nil unless raw.is_a?(String) && raw.bytesize <= MAX_VALUE_BYTES

        JSON.generate(JSON.parse(raw))
      rescue JSON::ParserError, JSON::NestingError, JSON::GeneratorError, EncodingError
        nil
      end

      # Upsert one key. Answers `[row, nil]` or `[nil, error_code]`.
      #
      # IN ONE TRANSACTION, because "drop the rows of the block's previous template, then
      # write" must not half-apply: a scope whose stale rows survived would count them
      # towards MAX_KEYS_PER_SCOPE. A concurrent insert of the same key loses to the unique
      # index and is retried once as an update.
      def write(user, scope, key, raw_value)
        attempts = 0
        begin
          result = nil
          transaction do
            # THE USER'S ROW IS THE LOCK, so two concurrent writes of new keys cannot both
            # count 49 and both insert (independent review F2). A lock on the state rows
            # would take nothing while the scope is still empty.
            User.where(id: user.id).lock.pluck(:id)
            where(user_id: user.id, scope_key: scope.scope_key)
              .where.not(template_id: scope.template_id).delete_all
            row = find_or_initialize_by(user_id: user.id, scope_key: scope.scope_key, key: key)
            row.template_id = scope.template_id
            row.value = raw_value
            result = row.save ? [row, nil] : [nil, row.error_code]
            raise ActiveRecord::Rollback if result.last
          end
          result
        rescue ActiveRecord::RecordNotUnique
          attempts += 1
          retry if attempts < 2
          [nil, 'invalid_value']
        end
      end

      # Every row of one scope, for every template: the reset link, and a block that is gone.
      def purge_scope(user_id, scope_key)
        where(user_id: user_id, scope_key: scope_key).delete_all
      end

      # A tab's layout or settings changed: drop the state of every block that is no longer
      # on it, and of every report block whose template is no longer the one it was written
      # under. `template_ids` is { scope_key => current template id or nil }.
      def prune(prefix_scope, template_ids)
        kept = template_ids.keys
        prefix_scope.where.not(scope_key: kept).delete_all
        # A block with no template (nil) keeps nothing: its rows are all deleted. The
        # independent review (F6) suspected the opposite; the unit test pins this answer.
        template_ids.each do |scope_key, template_id|
          rows = prefix_scope.where(scope_key: scope_key)
          rows = rows.where.not(template_id: template_id) if template_id
          rows.delete_all
        end
      end

      def with_prefix(prefix)
        where("#{table_name}.scope_key LIKE ?", "#{sanitize_sql_like(prefix)}%")
      end

      def prune_tab(tab)
        prune(with_prefix(UserStateScope.tab_prefix(tab.id)),
              current_templates(tab.block_rows.flatten, (tab.settings || {})) do |block|
                UserStateScope.tab_key(tab.id, block)
              end)
      end

      def purge_tab(tab_id)
        with_prefix(UserStateScope.tab_prefix(tab_id)).delete_all
      end

      def prune_my_page(user_id, pref)
        blocks = UserStateScope.my_page_blocks(pref)
        settings = pref.respond_to?(:my_page_settings) ? (pref.my_page_settings || {}) : {}
        prune(with_prefix(UserStateScope::MY_PAGE_PREFIX).where(user_id: user_id),
              current_templates(blocks, settings) { |block| UserStateScope.my_page_key(block) })
      end

      private

      def current_templates(blocks, settings)
        blocks.map(&:to_s).select { |block| WidgetReport.source_for(block) }.to_h do |block|
          block_settings = settings[block] || settings[block.to_sym] || {}
          id = UserStateScope.setting(block_settings, :report_template_id).to_s
          [yield(block), (Integer(id, 10) if id.match?(/\A\d{1,10}\z/))]
        end
      end
    end

    # The JSON value, parsed. The endpoint returns it as data; it is never rendered as HTML.
    def parsed_value
      JSON.parse(value)
    rescue JSON::ParserError
      nil
    end

    def value=(raw)
      @raw_value = raw
      canonical = self.class.canonical(raw)
      super(canonical.nil? ? nil : canonical)
    end

    # The first of ERRORS this row failed on, as the endpoint's error code.
    def error_code
      codes = errors.details.values.flatten.map { |detail| detail[:error].to_s }
      ERRORS.find { |code| codes.include?(code) } || 'invalid_value'
    end

    private

    def key_is_well_formed
      errors.add(:key, :invalid_key) unless self.class.valid_key?(key)
    end

    def value_is_bounded_json
      raw = defined?(@raw_value) ? @raw_value : value
      if (raw.is_a?(String) && raw.bytesize > MAX_VALUE_BYTES) ||
         (value && value.bytesize > MAX_VALUE_BYTES)
        errors.add(:value, :value_too_large)
      elsif value.nil?
        errors.add(:value, :invalid_value)
      end
    end

    def scope_has_room
      return if user_id.nil? || scope_key.nil?

      count = self.class.where(user_id: user_id, scope_key: scope_key).count
      errors.add(:base, :too_many_keys) if count >= MAX_KEYS_PER_SCOPE
    end
  end
end
