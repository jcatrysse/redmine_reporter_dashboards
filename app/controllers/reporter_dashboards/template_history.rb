# frozen_string_literal: true

module ReporterDashboards
  # UX-09 — A TEMPLATE'S HISTORY: the stored versions of its body, a diff between two of
  # them, and a restore, in the layout of core's wiki history. Shared by the project's
  # template pages and Administration -> Reports (global templates), as `TemplateAuthoring`
  # shares the editor.
  #
  # The versions are `reporter_dashboards_template_versions`, append-only (T-22). A restore
  # never rewrites one: it saves the old body as the template's content, which records a NEW
  # version, so the history only ever grows. Who may read the history and restore is who may
  # edit the template (technical-spec §4.1, "Reading version history, rolling back"); each
  # controller checks that before these actions run.
  #
  # Not a `_controller.rb` file, so the permission map spec does not read it as a controller.
  module TemplateHistory
    TemplateVersion = RedmineReporterDashboards::TemplateVersion

    # The pseudo-version that stands for the template's current body in a diff.
    CURRENT = 'current'

    # The trust history on the history page is bounded: a history page is not an audit export.
    TRUST_EVENT_LIMIT = 100

    # The diff page names its two sides by number.
    def self.included(base)
      base.helper_method :history_number
    end

    private

    # The list: no `content` read, newest first, paginated like the wiki's.
    def load_history
      scope = TemplateVersion.where(template_id: @template.id)
      @version_count = scope.count
      @version_pages = Redmine::Pagination::Paginator.new(@version_count, per_page_option, params['page'])
      @versions = scope.select(:id, :template_id, :author_id, :created_at, :content_digest)
                       .preload(:author).order(created_at: :desc, id: :desc)
                       .limit(@version_pages.per_page).offset(@version_pages.offset).to_a
      @current_digest = TemplateVersion.digest_for(@template.content)
      load_trust_events
    end

    # Trusted templates: who trusted, kept and revoked the trust, newest first, with the body
    # version each concerned.
    def load_trust_events
      return unless RedmineReporterDashboards::Template.trust_supported? && RedmineReporterDashboards::Trust.enabled?

      @trust_events = RedmineReporterDashboards::TrustEvent.where(template_id: @template.id)
                                                           .preload(:user)
                                                           .order(created_at: :desc, id: :desc)
                                                           .limit(TRUST_EVENT_LIMIT).to_a
      @trust_event_versions = TemplateVersion.where(template_id: @template.id,
                                                    id: @trust_events.filter_map(&:version_id))
                                             .select(:id, :template_id, :created_at).index_by(&:id)
    end

    # Two sides of a diff: a version of THIS template by id, or `current`.
    def load_diff
      @diff_to = history_side(params[:version])
      @diff_from = history_side(params[:version_from])
      return render_404 if @diff_to.nil? || @diff_from.nil?

      # A browser posts a textarea with CRLF line ends and a body written elsewhere has LF;
      # unnormalised, the word diff marks the break of every line as changed.
      @diff = Redmine::Helpers::Diff.new(@diff_to[:content].to_s.gsub("\r\n", "\n"),
                                         @diff_from[:content].to_s.gsub("\r\n", "\n"))
    end

    def history_side(raw)
      raw = raw.to_s
      return { label: :current, content: @template.content, at: @template.updated_at } if raw == CURRENT
      return nil unless raw.match?(/\A\d+\z/)

      version = TemplateVersion.where(template_id: @template.id).find_by(id: raw)
      version && { label: version, content: version.content, at: version.created_at }
    end

    # The old body as the content, saved as any edit is: a new version, the old ones kept.
    def restore_version
      version = TemplateVersion.where(template_id: @template.id).find_by(id: params[:version].to_s)
      return render_404 if version.nil?

      @template.content = version.content
      if save_recording_version(@template)
        flash[:notice] = l(:notice_reporter_template_version_restored)
      else
        # Escaped: core renders a flash as HTML.
        flash[:error] = ERB::Util.html_escape(@template.errors.full_messages.join(', '))
      end
    end

    # A version's number: its place in the template's history, oldest first.
    def history_number(version)
      TemplateVersion.where(template_id: version.template_id)
                     .where('created_at < ? OR (created_at = ? AND id <= ?)',
                            version.created_at, version.created_at, version.id)
                     .count
    end
  end
end
