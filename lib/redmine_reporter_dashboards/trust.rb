# frozen_string_literal: true

require 'digest'
require 'json'

module RedmineReporterDashboards
  # Trusted templates (Jan, 2026-12-18).
  #
  # An untrusted report runs in a frame with an opaque origin: no session, no storage, no
  # requests. A TRUSTED template runs in the reader's browser with the reader's own Redmine
  # session, as reports of the predecessor plugin did, so it can read Redmine pages and post
  # Redmine forms as that reader, with Redmine's own permissions deciding what succeeds.
  #
  # The rules, each enforced here or in `Template`:
  #
  #   * the plugin setting "Allow trusted templates" is on (off: no trust UI, stored trust
  #     ignored, not deleted);
  #   * an administrator, or for a project template a member holding
  #     `trust_reporter_dashboards_templates` in that project, trusted it; a global template is
  #     trusted by administrators only;
  #   * the stored digest equals `digest(template)` now: any saved change, a move included,
  #     breaks the pin, also when nobody recorded a revocation, and so does a change to the
  #     asset settings that decide what the template may load;
  #   * whoever trusted it still may: a locked truster, or one who lost the permission, leaves
  #     a trust that is not in force;
  #   * the rendered body inlines no fetched asset that no pin fixes (`ReportRun::Section`);
  #   * the reader is logged in. Share links, mail, schedules and PDF never ask this module:
  #     they have no reader session and build no screen frame.
  #
  # An administrator reading a trusted report is offered the trusted run (`:offer`) instead
  # of getting it, because an administrator's session is the one that can change everything.
  module Trust
    SETTING = 'trusted_templates'

    # The frame tokens of a trusted report. `allow-same-origin` with `allow-scripts` is what
    # gives the document the reader's session; that is the decision, not an oversight. It
    # also means the sandbox no longer confines the document: a same-origin frame can script
    # the page around it, and through it navigate or open anything. No token below changes
    # that; `allow-top-navigation` is left out only because the link bridge needs no more.
    SANDBOX = 'allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox ' \
              'allow-forms allow-modals allow-downloads'

    PERMISSION = :trust_reporter_dashboards_templates

    # The template columns the digest leaves out: bookkeeping that changes without the
    # template changing, and the trust columns themselves.
    UNPINNED_COLUMNS = %w[id created_at updated_at lock_version source_template_id source_digest
                          trusted_digest trusted_by_id trusted_at trusted_version_id].freeze

    module_function

    def enabled?(settings = RedmineReporterDashboards.plugin_settings)
      value = settings.respond_to?(:[]) ? (settings[SETTING] || settings[SETTING.to_sym]) : nil
      [true, '1', 'true'].include?(value)
    end

    # Whether `user` may trust `template`. Asked of the template's CURRENT project, so a
    # member cannot trust a template that has just been moved out of their project.
    def may_trust?(template, user)
      enabled? && may_revoke?(template, user)
    end

    # Whether `user` may revoke the trust of `template`. Revoking needs no setting: a template
    # trusted before the setting was switched off is still an interface, and turning the
    # setting back on to undo that would put every other trusted template back in force.
    def may_revoke?(template, user)
      return false unless template.class.trust_supported?
      return false if user.nil? || !user.logged? || !user.active?
      return true if user.admin?
      return false if template.project.nil?

      user.allowed_to?(PERMISSION, template.project)
    end

    # nil, :run (the frame is trusted) or :offer (an administrator gets the untrusted frame
    # and a bar to run it trusted for this page visit). `section` is the rendered section, and
    # only one whose assets were bound and found pinned (`unpinned_assets == []`) can be
    # trusted: a section from a path that never asked is not.
    def frame_mode(template, user, section)
      return nil if template.nil? || user.nil? || !user.logged?
      return nil unless bound?(section) && section.unpinned_assets.empty?
      return nil unless enabled? && template.trust_in_force?

      user.admin? ? :offer : :run
    end

    # Why a template with a trust record does not run trusted for this reader and section,
    # or nil when it does or no reason is owed: the setting is off, the reader is anonymous,
    # the template was never trusted or the section was never bound. `editable` says whether
    # this reader may trust it, and so gets a way to the template.
    Lapse = Struct.new(:reason, :detail, :editable, keyword_init: true)

    def lapse(template, user, section)
      return nil if template.nil? || user.nil? || !user.logged? || !bound?(section)
      return nil unless enabled? && template.trust_stored?

      reason, detail =
        if !template.trusted? then [:changed, nil]
        elsif !may_trust?(template, template.trusted_by) then [:truster, template.trusted_by&.name]
        elsif section.unpinned_assets.any? then [:unpinned, listed(section.unpinned_assets)]
        else return nil
        end
      Lapse.new(reason: reason, detail: detail, editable: may_trust?(template, user))
    end

    # The first few files, so one line stays one line.
    def listed(files, limit = 3)
      files.size > limit ? "#{files.first(limit).join(', ')}, …" : files.join(', ')
    end

    def bound?(section)
      section.respond_to?(:unpinned_assets) && section.unpinned_assets.is_a?(Array)
    end

    # A digest over everything that decides what the template does for a reader: every
    # column but bookkeeping, the roles it is visible to, and the asset settings that decide
    # what it may load (mode, hosts, pins, and this Redmine's own origin, whose URLs are
    # fetched without a host line). All of the settings rather than the pins its body
    # names: a URL can be spelled many ways or built by Liquid, and a new host line can turn
    # a refused script into an inlined one. Changing them leaves every trust not in force.
    def digest(template)
      # A blank text and none are one value: the editor posts "" for a field the row holds
      # as nil, and saving a form nobody touched is no change.
      attributes = template.attributes.except(*UNPINNED_COLUMNS).transform_values do |value|
        if value.respond_to?(:iso8601) then value.iso8601
        elsif value == '' then nil
        else value
        end
      end
      payload = {
        'attributes' => attributes.sort.to_h,
        'role_ids' => template.role_ids.sort,
        'assets' => asset_settings
      }
      ::Digest::SHA256.hexdigest(JSON.generate(payload))
    end

    def asset_settings
      policy = Assets::Policy.from_settings(RedmineReporterDashboards.plugin_settings,
                                            origin: RedmineReporterDashboards.asset_origin)
      { 'mode' => policy.mode.to_s, 'hosts' => policy.allowlist.map(&:to_s).sort,
        'pins' => policy.pins.sort, 'origin' => policy.origin.to_s }
    rescue Assets::Policy::InvalidPolicy
      { 'invalid' => true }
    end
  end
end
