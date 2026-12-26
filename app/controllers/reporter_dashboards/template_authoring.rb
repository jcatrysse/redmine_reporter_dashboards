# frozen_string_literal: true

module ReporterDashboards
  # THE AUTHORING HALF OF THE TEMPLATE EDITOR, SHARED BY TWO CONTROLLERS (Build G).
  #
  # `TemplatesController` edits a template inside a project; `AdminOverviewController` edits
  # a GLOBAL template (project_id NULL) from Administration -> Reports. Both render the same
  # editor partials and the same preview page, so the strong parameters, the visibility rule,
  # the lint, the preview copy and the preview render live here once. Two copies of
  # `template_params` is how a field becomes writable through one door and not the other.
  #
  # What is NOT here is authorization and record lookup: each controller decides who may
  # reach these methods and which rows they may touch, before any of them runs.
  #
  # Not a `_controller.rb` file, so `spec/permissions/permission_map_spec.rb` (which globs
  # those) does not read it as a controller. Every method is private: nothing here is an
  # action.
  module TemplateAuthoring
    Template = RedmineReporterDashboards::Template
    TemplateLinter = RedmineReporterDashboards::TemplateLinter
    Reporting = RedmineReporterDashboards::Reporting
    Render = RedmineReporterDashboards::Render

    # The attributes `Reporting::ReportRun` reads on its way to a `DocumentRequest`. An
    # invalid value in any of them raises rather than degrading, so these are the ones a
    # preview has to refuse; everything else is the author's business until they save.
    PREVIEW_BLOCKING_ATTRIBUTES = %i[margins page_size orientation output source].freeze

    # Build H2 — the preview's extra-list pickers, `preview_list_query_ids[<name>]`, as a
    # plain `{ name => digits }` Hash. Anything else is dropped: a non-hash parameter, a key
    # that is not a list name, a value that is not a short run of digits. Which of the
    # remaining ids the author may actually see is `ExtraLists.resolve`'s question, asked
    # with `IssueQuery.visible(actor)` like every other query id this plugin reads.
    def self.preview_list_query_ids(params)
      raw = params[:preview_list_query_ids]
      return {} unless raw.respond_to?(:to_unsafe_h)

      raw.to_unsafe_h.each_with_object({}) do |(name, value), out|
        next unless name.to_s.match?(RedmineReporterDashboards::ExtraLists::NAME_RE)
        next unless value.is_a?(String) && value.match?(/\A\d{1,10}\z/)

        out[name.to_s] = value
        break out if out.size >= RedmineReporterDashboards::ExtraLists::MAX_LISTS
      end
    end

    # The value of "For all projects" in the project select (round 4, point 4).
    FOR_ALL_PROJECTS = 'all'

    # The editor's project select reads `scope_projects`.
    def self.included(base)
      base.helper_method :scope_projects
    end

    private

    # Strong params. `visibility` and `role_ids` are NOT in the list — they are applied by
    # `apply_visibility` after a permission check, the way core's
    # `update_query_from_params` does it. `source` IS in the list from T-31 on — it names a
    # TABLE rather than an identity, and both tables are read through their own `visible`
    # scope, so the `render_as_user_id` reasoning in HANDOVER §1 does not transfer. An
    # independent review confirmed it: a non-owner PATCHing `source` onto somebody else's
    # public template gets 403 and the column does not move.
    def template_params
      # `failure_document` IS SAFE TO PERMIT, and it is worth saying why rather than
      # assuming it. HANDOVER §1's rule is that a field NAMING A USER is a privilege field
      # and `permit` is not a filter; this one names no identity, widens no visibility and
      # selects no engine — it decides whether a refusal answers with a page or with a PDF
      # saying the same three facts. The action already requires an authoring permission on
      # this template.
      # `source` IS PERMITTED FROM T-31 ON, and it was not before because there was only
      # one. It names a TABLE, not an identity: both sources resolve through their model's
      # own `visible` scope, so an author choosing `time_entries` gets exactly the hours
      # they may already read in the time-entry list. The model's `inclusion:` validation
      # and `ReportRun`'s closed-set check are what stop a third value.
      permitted = %i[name description content source output orientation page_size margins
                     enabled]
      permitted << :failure_document if Template.failure_document_supported?
      # Two plain strings, parsed against a closed token set and length-capped by the model.
      # They name no identity and select no engine; an install without migration 011 has no
      # column, so they are not permitted there rather than raising on assignment.
      permitted.push(:page_header, :page_footer) if Template.page_furniture_supported?
      # Build H2 — the rows of the "Extra lists (advanced)" section, posted as an indexed
      # hash of `{name, label, optional}`. Three scalar keys per row and nothing else; the
      # model validates the values.
      permitted << { extra_lists: %i[name label optional] } if Template.extra_lists_supported?
      params.require(:template).permit(*permitted)
    end

    # Core's rule (`queries_controller.rb:139`) applied to templates: without
    # `manage_public_…` the visibility is forced to PRIVATE rather than the request being
    # rejected. Rejecting would be worse for the common case — a member without the
    # permission simply cannot publish — and forcing is the behaviour an administrator
    # already knows from saved queries.
    def apply_visibility(template)
      unless template.visibility_editable_by?(User.current)
        template.visibility = Template::VISIBILITY_PRIVATE
        template.role_ids = []
        return
      end

      attributes = params[:template] || {}
      template.visibility = attributes[:visibility].to_i if attributes.key?(:visibility)
      template.role_ids = Array(attributes[:role_ids]).reject(&:blank?)
    end

    # THE VISIBILITY AND THE SAVE, AS ONE WRITE (Jan, 2026-12-14).
    #
    # `role_ids=` on a PERSISTED record writes the join rows at once, before validation
    # runs, so a rejected update used to keep its new role list while every other field
    # stayed as it was: a 422 that had half-applied. Both the assignment and the save now
    # sit in one transaction that rolls back unless the save succeeds. `requires_new`
    # makes it a savepoint even inside a JOINABLE outer transaction, where a plain nested
    # `transaction` would swallow `ActiveRecord::Rollback` and keep the rows. (The test
    # fixtures' transaction is non-joinable, so the tests pass without it; they are not
    # the reason it is here.)
    #
    # The in-memory association keeps what was submitted, so the 422 re-render shows the
    # author their own choice rather than the stored one. On a new record nothing was
    # written early, and the same path keeps the four call sites alike.
    def save_with_visibility(template)
      saved = false
      Template.transaction(requires_new: true) do
        apply_visibility(template)
        raise ActiveRecord::Rollback if trust_confirmation_missing?(template)

        saved = save_recording_version(template)
        raise ActiveRecord::Rollback unless saved
      end
      saved
    end

    # UX-09 — EVERY SAVE OF A NEW BODY IS A VERSION, written in the same transaction as the
    # save so a template cannot change without its history. The version holds the saved body
    # and who saved it. A template whose previous body is not the newest version (made before
    # this history existed, or changed by an import) gets that body kept first, stamped with
    # the time it was last saved and no author, because nobody here knows who wrote it.
    def save_recording_version(template)
      saved = false
      Template.transaction(requires_new: true) do
        saved = template.save
        raise ActiveRecord::Rollback unless saved

        record_version(template)
      end
      saved
    end

    def record_version(template)
      created = template.previously_new_record?
      return unless created || template.saved_change_to_content?

      versions = RedmineReporterDashboards::TemplateVersion.where(template_id: template.id)
      unless created
        previous = template.attribute_before_last_save('content')
        newest = versions.order(created_at: :desc, id: :desc).first
        if !previous.nil? &&
           (newest.nil? || newest.content_digest != RedmineReporterDashboards::TemplateVersion.digest_for(previous))
          versions.create!(content: previous, author_id: nil,
                           created_at: template.attribute_before_last_save('updated_at') || template.created_at)
        end
      end
      versions.create!(content: template.content, author_id: User.current.id)
    end

    # ------------------------------------------------------------------ trusted templates

    # Before the edit is applied: whether the template is trusted now and this person may keep
    # that trust, for the editor's "Stays trusted" box. The roles are read here because
    # `role_ids=` writes the join rows at once and the confirmation lists a change of them.
    def load_trust_editor(template)
      return unless Template.trust_supported? && template.persisted? &&
                    RedmineReporterDashboards::Trust.enabled? && template.trusted?

      @trust_editor = {
        keepable: RedmineReporterDashboards::Trust.may_trust?(template, User.current),
        roles_before: template.role_ids.sort,
        stays: false
      }
    end

    # Inside the save's transaction, after the visibility was applied and before the save.
    # True when "Stays trusted" was ticked and the person has not yet seen and confirmed the
    # changes the trust would cover: the caller rolls back and shows them. The confirmation
    # is the digest of exactly what was shown, so a second save with anything else in it
    # asks again rather than keeping the trust over changes nobody looked at.
    def trust_confirmation_missing?(template)
      editor = @trust_editor
      return false unless editor && editor[:keepable] && params[:stays_trusted].to_s == '1'

      editor[:stays] = true
      return false if template.project_id_changed? # a move revokes the trust, ticked or not

      proposed = template.trust_digest
      return false if proposed == template[:trusted_digest]

      if ActiveSupport::SecurityUtils.secure_compare(params[:trust_confirm].to_s, proposed)
        template.keep_trust_by = User.current
        return false
      end
      editor[:confirm] = proposed
      editor[:changes] = trust_changes(template, editor)
      true
    end

    # What the person keeping the trust is shown: the body as a word diff against the
    # trusted body, and the names of the other fields that changed.
    # Every changed text column as a diff, flagged when only spacing or line breaks changed
    # (the word diff shows nothing then, and in a script a line break can change what it
    # does); every other changed column by name.
    def trust_changes(template, editor)
      text, other = (template.changed - %w[updated_at]).partition do |name|
        [:string, :text].include?(Template.columns_hash[name]&.type)
      end
      other << 'role_ids' if template.role_ids.sort != editor[:roles_before]
      diffs = text.filter_map do |name|
        before, after = template.changes[name].map { |value| value.to_s.gsub("\r\n", "\n") }
        next if before == after

        { label: Template.human_attribute_name(name), diff: Redmine::Helpers::Diff.new(after, before),
          spacing_only: before != after && before.split == after.split }
      end
      { diffs: diffs, fields: other.map { |name| Template.human_attribute_name(name == 'role_ids' ? :roles : name) } }
    end

    # The trust goes to the template as the person saw it: the page that offered "Trust"
    # carried its digest, and a template changed since then is refused, not trusted unseen.
    def trust_as_seen(template)
      if template.trust_in_force?
        flash[:notice] = l(:notice_reporter_template_trusted)
      elsif ActiveSupport::SecurityUtils.secure_compare(params[:digest].to_s, template.trust_digest)
        template.trust!(User.current)
        flash[:notice] = l(:notice_reporter_template_trusted)
      else
        flash[:error] = l(:error_reporter_template_trust_changed)
      end
    end

    # The editor after a "Stays trusted" save that still needs its confirmation.
    def trust_confirmation_pending?
      @trust_editor&.key?(:confirm)
    end

    # ------------------------------------------------------------------ UX-04, where it lives

    # WHERE THE TEMPLATE LIVES, FROM THE FORM, CHECKED HERE FOR BOTH EDITORS. `project_id` is
    # not in `template_params`, for the reason `create` gives; the place is read from two
    # fields of its own, as core's saved-query form reads `query_is_for_all`:
    #
    #   template_for_all=1       "For all projects": no project. Administrators only, because
    #                            Redmine has no role grant outside a project (§4.1)
    #   template[project_id]=n   that project, for whoever may create templates there
    #                            (`add_…` with the reports module on, which `allowed_to?`
    #                            checks), administrators included
    #   neither                  where it is now; a new template goes to `default_project`
    #
    # Called after the record is found and its own edit permission checked, so the source
    # side is already decided. A target the form would not offer is refused with 403; a move
    # that would strand schedules or share links is a validation error on the form
    # (`Template#move_blockers`). Answers false when it has rendered or refused.
    def apply_scope(template, default_project:)
      target = requested_scope(template, default_project)
      return deny_access_and_false if target == :refused

      unless template.new_record? || target&.id == template.project_id
        blockers = template.move_blockers(target)
        if blockers.values.any?(&:positive?)
          template.errors.add(:base, l(:error_reporter_template_move_blocked,
                                       schedules: blockers[:schedules],
                                       share_links: blockers[:share_links],
                                       blocks: blockers[:blocks]))
          return false
        end
      end

      template.project = target
      true
    end

    # THE PROJECT SELECT IS READ ONLY WHERE THE FORM DRAWS IT, so a field added to a request
    # by hand moves nothing the form could not:
    #
    #   a new template in a project   here, or "For all projects" (the select's 'all' value)
    #   a template with no project    a project counts only beside `template_for_all=0`,
    #                                 the hidden field the form sends with the select
    #   a project template, on edit   the select, for whoever may author in that project
    #
    # A request that names nothing leaves the template where it is.
    def requested_scope(template, default_project)
      current = template.new_record? ? default_project : template.project
      for_all = scope_for_all
      return (current.nil? || User.current.admin?) ? nil : :refused if for_all == '1'
      return current if template.new_record? && default_project
      return current if current.nil? && for_all != '0'

      raw = requested_project_id
      return current || :refused if raw.empty?

      project = Project.find_by(id: raw)
      return :refused if project.nil?
      return project if project == current

      User.current.allowed_to?(:add_reporter_dashboards_templates, project) ? project : :refused
    end

    # The form's one select: its "For all projects" is `template_for_all=1`. A project there
    # counts with the `template_for_all=0` the form sends beside it, as it always did.
    def scope_for_all
      scope_param == FOR_ALL_PROJECTS ? '1' : params[:template_for_all].to_s
    end

    def requested_project_id
      scope_param == FOR_ALL_PROJECTS ? '' : scope_param
    end

    def scope_param
      params[:template].respond_to?(:key?) ? params[:template][:project_id].to_s : ''
    end

    # `apply_scope` said no: a refusal it rendered already, or a move it would not make,
    # which the editor shows like any other validation error.
    def render_editor_refusal(view)
      return if performed?

      lint_editor
      render view, status: :unprocessable_content
    end

    def deny_access_and_false
      deny_access
      false
    end

    # The projects the form's select offers: where this actor may create templates, plus the
    # one the template is in now, so leaving it where it is is always a choice.
    def scope_projects
      @scope_projects ||= begin
        projects = Project.allowed_to(User.current, :add_reporter_dashboards_templates).to_a
        projects |= [@template.project] if @template&.project
        projects.sort_by(&:lft)
      end
    end

    # A saved template is previewed as a COPY carrying the editor's content, so the stored
    # row cannot be modified by a preview even by accident — `dup` drops the id, so
    # nothing downstream can save it either. `@preview_base` is kept separately because
    # the view needs it to address the record the copy no longer identifies.
    #
    # --- THE ROLE LIST IS CARRIED OVER, AND WITHOUT THIS IT WAS A DATA LOSS (T-37) ---
    #
    # `dup` drops the id, and a HABTM reads through the id, so `subject.roles` on the copy
    # is EMPTY however many roles the stored template has. That cost nothing while the
    # preview page had no form on it. T-37 put the editor there, so the visibility
    # fieldset would have rendered every role UNTICKED — and pressing Save from the preview
    # page would then have cleared the role list of a `visibility: roles` template, quietly,
    # on a page whose entire purpose is that it changes nothing until you save.
    #
    # Assigning `role_ids` on an unsaved record builds the association in memory only;
    # nothing here writes, which `assert_no_difference` on the join table asserts.
    def preview_subject(project)
      subject = (@preview_base || Template.new).dup
      subject.project_id = project&.id
      subject.author_id = @preview_base&.author_id || User.current.id
      subject.role_ids = @preview_base.role_ids if @preview_base
      subject.attributes = template_params if params[:template].present?
      subject
    end

    # FR-71 — THE FINDINGS THE EDITOR SHOWS, FROM THE LINTER THE RAKE TASK RUNS.
    #
    # One call, in one place, so `new`, `edit`, the two 422s and `preview` cannot come to
    # lint different things. `TemplateLinter.analyse` is the whole of it: the panel adds no
    # rule, suppresses none, and re-orders nothing —
    # `test/functional/reporter_dashboards_lint_parity_test.rb` runs this path and
    # `rake reporter_dashboards:lint_templates` over one fixture and compares the finding
    # lists, which is the assertion T-37's `Accept:` line asks for.
    #
    # `@template.content.to_s` because a brand-new template's content is nil and a body of
    # nil is a template with no findings rather than a missing panel.
    def lint_editor
      @lint = TemplateLinter.analyse(@template.content.to_s,
                                     extra_lists: @template.extra_list_names)
    end

    # T-31: WHICH TABLE, DECIDED BY THE TEMPLATE'S OWN `source` COLUMN — and decided in
    # `Reporting::ReportScope`, not here.
    #
    # It used to be decided here, and `ScheduledDelivery` decided it separately and got it
    # wrong: a `source: time_entries` schedule rendered `Issue.visible` and mailed the issue
    # count as a success. Two callers answering the same question is what produced that, so
    # there is one answer now and this method is the thin half of it — the side effect on
    # `@query`, which the view needs for its picker.
    #
    # THE SCOPE THE PICKER OFFERS IS STILL THE SCOPE THE TEMPLATE RESOLVES THROUGH (T-23's
    # `Accept:`): the picker lists queries this actor may already open, and `ReportScope`
    # starts from the model's own `visible` scope either way, so the relation handed to the
    # render is visibility-scoped before it leaves that module — which is what INV-1/INV-3
    # ask of the application layer.
    #
    # `@report_project_ids` IS THE OTHER SIDE EFFECT, and it is here for the same reason
    # `@query` is: the view needs to know which projects the rows could come from, and only
    # this method knows whether a query resolved. `show` and `preview` hand it to
    # `reporter_time_entry_visibility_notice`, which would otherwise ask about `@project`
    # alone over a report bounded to its whole subtree (T-51).
    def report_scope(project)
      scope, @query = Reporting::ReportScope.build(template: @template,
                                                   actor: User.current,
                                                   project: project,
                                                   query_id: params[:query_id])
      @report_project_ids = Reporting::ReportScope.bound_project_ids(project: project,
                                                                     query: @query)
      scope
    end

    def preview_blocking_errors?
      @template.validate

      (@template.errors.attribute_names & PREVIEW_BLOCKING_ATTRIBUTES).any?
    end

    def batch_guard
      Render::BatchLimits.guard(logger: Rails.logger)
    end

    # THE PREVIEW RENDER, in both bindings. `project` is where the data comes from: the
    # project in the URL for a project template, the project the administrator picked for a
    # global one (Build G). Both controllers call this, so the two previews cannot come to
    # differ in limit, guard or binding.
    def run_preview(project)
      @outcome = Reporting::ReportRun.preview(template: @template,
                                              actor: User.current,
                                              scope: report_scope(project),
                                              query: @query,
                                              guard: batch_guard,
                                              logger: Rails.logger,
                                              extra_list_ids: TemplateAuthoring.preview_list_query_ids(params),
                                              extra_list_project: project)
                                     .call(pdf: true)
      @diagnostic = @outcome.diagnostic
    end
  end
end
