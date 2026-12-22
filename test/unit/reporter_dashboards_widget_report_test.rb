# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# T-26a — the owned report widget's lookup and its frame.
#
# These two modules are the foundation the widget partials will call; the partials
# themselves are the next increment. What is asserted here is everything that does not
# need a rendered page, and specifically the two claims that would be invisible later:
# that the frame is ONE object shared with the template editor, and that the lookup is
# visibility-scoped where the base plugin's was not.
class ReporterDashboardsWidgetReportTest < ActiveSupport::TestCase
  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules

  Template = RedmineReporterDashboards::Template
  Subject  = RedmineReporterDashboards::WidgetReport
  Frame    = RedmineReporterDashboards::ReportFrame

  def setup
    @project = Project.find(1)
    @other   = Project.find(2)
    # THE MODULE IS A PRECONDITION OF VISIBILITY, not decoration. `Template.visible` goes
    # through `Project.allowed_to_condition`, which requires the permission's module to be
    # enabled — so without this even an administrator resolves NOTHING, and the first run
    # of this file failed on exactly that with a diff that read like a broken scope.
    [@project, @other].each { |p| p.enable_module!(:reporter_dashboards_reports) }
    @admin   = User.find_by!(login: 'admin')
    @jsmith  = User.find_by!(login: 'jsmith')
  end

  # ------------------------------------------------------------------ the source map

  def test_each_block_maps_to_a_source_the_template_model_accepts
    Subject::SOURCE_BY_BLOCK.each do |block, source|
      assert_includes Template::SOURCES, source,
                      "#{block} maps to #{source.inspect}, which Template::SOURCES rejects"
    end
  end

  def test_an_unknown_block_has_no_source_and_renders_nothing
    assert_nil Subject.source_for('not_a_block')
    assert_nil Subject.render(project: @project, actor: @admin, block: 'not_a_block',
                              settings: { report_template_id: 1 })
  end

  # A PLACED WIDGET MAY CARRY AN INSTANCE SUFFIX, and the first version of `source_for`
  # answered nil for every one of them — so every second copy of a report widget on a
  # dashboard was dead while the picker went on offering more. Asserted across the whole
  # range a dashboard may hold, and one past it, because the suffix is only a name and
  # nothing here should care how high it goes.
  def test_every_placeable_instance_of_a_block_resolves_its_source
    max = ::RedmineReporterDashboards::ProjectPage::MAX_BLOCK_OCCURS
    Subject::SOURCE_BY_BLOCK.each do |block, source|
      assert_equal source, Subject.source_for(block)
      (1..max).each do |index|
        assert_equal source, Subject.source_for("#{block}__#{index}"),
                     "#{block}__#{index} must resolve the same source as #{block}"
      end
    end
  end

  # The strip must not turn an unrelated name into a known one.
  def test_the_instance_suffix_strip_does_not_invent_a_source
    ['report_by_issues__', 'report_by_issues__x', 'xreport_by_issues__1',
     'report_by_issues__1__2x'].each do |block|
      assert_nil Subject.source_for(block), "#{block} must not resolve a source"
    end
  end

  # ------------------------------------------------------------------ the run

  # THE REGRESSION THIS FILE EXISTED WITHOUT. `#render` was covered only on its two
  # early-return paths, so the one line that actually runs a report was never executed —
  # and `ReportRun::OUTPUT_CLASSES` did not contain `:widget`, so EVERY resolvable
  # template raised `ArgumentError: :widget is not a report output class`. The commit that
  # shipped it cited `Liquid::ExecutionPolicy::OUTPUT_CLASSES`, which is a different
  # constant that did contain it.
  def test_a_resolvable_template_actually_renders
    template = Template.create!(project: @project, author: @admin, name: 'Renders',
                                content: '<p>ISSUES={{ issues.size }}</p>',
                                source: 'issues', output: 'combined',
                                visibility: Template::VISIBILITY_PUBLIC)

    widget = Subject.render(project: @project, actor: @admin, block: 'report_by_issues',
                            settings: { report_template_id: template.id })

    assert_equal template, widget.template
    assert_nil widget.query, 'no query was named, so the report covers the whole project'
    assert widget.outcome.ok?, "expected a clean render, got #{widget.outcome.diagnostic.inspect}"
    assert_equal "<p>ISSUES=#{Issue.visible(@admin).where(project_id: @project.id).count}</p>",
                 widget.outcome.sections.first.body.strip
  end

  # THE TWO CLOSED SETS ARE ONE OBJECT, not two lists that happen to agree. Asserted by
  # identity for the same reason the frame constants below are: matching strings can be
  # edited apart, and this pair already was.
  def test_the_run_and_the_execution_policy_share_one_output_class_set
    assert_same ::RedmineReporterDashboards::Liquid::ExecutionPolicy::OUTPUT_CLASSES,
                ::RedmineReporterDashboards::Reporting::ReportRun::OUTPUT_CLASSES
    assert_includes ::RedmineReporterDashboards::Reporting::ReportRun::OUTPUT_CLASSES, :widget
  end

  # The widget renders under the `:widget` limits — the profile `ExecutionPolicy` has
  # carried since T-17 with nothing in production passing it — and it is NOT bounded by an
  # issue limit, because `{% sql_aggregate %}` reads the relation the render context
  # carries and a limit there produces believable, wrong totals.
  def test_the_run_is_asked_for_the_widget_limits_over_an_unbounded_scope
    template = Template.create!(project: @project, author: @admin, name: 'Limits',
                                content: '<p>x</p>', source: 'issues', output: 'combined',
                                visibility: Template::VISIBILITY_PUBLIC)
    captured = nil
    ::RedmineReporterDashboards::Reporting::ReportRun
      .expects(:new).with { |kwargs| captured = kwargs }
      .returns(stub(call: :outcome))

    Subject.render(project: @project, actor: @admin, block: 'report_by_issues',
                   settings: { report_template_id: template.id })

    assert_equal :widget, captured[:output_class]
    assert_nil captured[:limit]
    assert_equal @admin, captured[:actor]
  end

  # `pdf:` is the ONE argument that separates the dashboard widget from its export, which
  # is what makes "the export shows the same report the widget shows" true rather than
  # asserted. A port nothing looks at is a port a caller can drop — this plugin has lost
  # `asset_resolver:` and `selected_engine_id:` that way — so it is asserted in both
  # directions.
  def test_the_pdf_binding_is_forwarded_and_defaults_to_html
    template = Template.create!(project: @project, author: @admin, name: 'Binding',
                                content: '<p>x</p>', source: 'issues', output: 'combined',
                                visibility: Template::VISIBILITY_PUBLIC)
    run = stub
    ::RedmineReporterDashboards::Reporting::ReportRun.stubs(:new).returns(run)

    run.expects(:call).with(pdf: false).returns(:html)
    Subject.render(project: @project, actor: @admin, block: 'report_by_issues',
                   settings: { report_template_id: template.id })

    run.expects(:call).with(pdf: true).returns(:pdf)
    Subject.render(project: @project, actor: @admin, block: 'report_by_issues',
                   settings: { report_template_id: template.id }, pdf: true)
  end

  # A saved query narrows the report, and the widget's heading links to it — so it has to
  # come back out of the run rather than being resolved a second time by the view.
  # PUBLIC since build AZ: this is a project dashboard, which resolves no private query
  # (Jan, 2026-12-21), and `Query`'s default visibility is private.
  def test_a_named_query_is_resolved_and_returned
    template = Template.create!(project: @project, author: @admin, name: 'Queried',
                                content: '<p>{{ issues.size }}</p>', source: 'issues',
                                output: 'combined', visibility: Template::VISIBILITY_PUBLIC)
    query = IssueQuery.create!(project: @project, name: 'Widget query', user: @admin,
                               filters: {}, visibility: Query::VISIBILITY_PUBLIC)

    widget = Subject.render(project: @project, actor: @admin, block: 'report_by_issues',
                            settings: { report_template_id: template.id, query_id: query.id })

    assert_equal query, widget.query
  end

  # ------------------------------------------------------------------ the lookup

  # THE GAP THIS CLOSES. The base plugin's `in_project_and_global` enforced no visibility,
  # so a widget could render a template its viewer may not see. This asserts the new
  # bound by using an actor who must NOT see the template — and asserts the precondition
  # rather than trusting the fixture, because HANDOVER §1 records a whole round lost to a
  # role that turned out to be `issues_visibility: all`.
  def test_a_template_the_actor_cannot_see_does_not_resolve
    private_template = Template.create!(project: @project, author: @admin, name: 'Private',
                                        content: '<p>x</p>', source: 'issues',
                                        output: 'combined',
                                        visibility: Template::VISIBILITY_PRIVATE)

    assert_not Template.visible(@jsmith).exists?(private_template.id),
               'precondition: jsmith must not be able to see this template'

    assert_nil Subject.template_for(project: @project, actor: @jsmith, source: 'issues',
                                    template_id: private_template.id)
    assert_equal private_template,
                 Subject.template_for(project: @project, actor: @admin, source: 'issues',
                                      template_id: private_template.id)
  end

  # The project-or-global bound, kept from the partial it replaces for the reason that
  # partial's own comment gave: a widget must not render what its settings form refuses
  # to offer, or a project administrator sees a report they cannot change.
  def test_a_template_belonging_to_another_project_does_not_resolve
    foreign = Template.create!(project: @other, author: @admin, name: 'Foreign',
                               content: '<p>x</p>', source: 'issues', output: 'combined')

    assert_nil Subject.template_for(project: @project, actor: @admin, source: 'issues',
                                    template_id: foreign.id)
  end

  def test_a_global_template_resolves_in_every_project
    global = Template.create!(project: nil, author: @admin, name: 'Global',
                              content: '<p>x</p>', source: 'issues', output: 'combined')

    assert_equal global, Subject.template_for(project: @project, actor: @admin,
                                             source: 'issues', template_id: global.id)
    assert_equal global, Subject.template_for(project: @other, actor: @admin,
                                             source: 'issues', template_id: global.id)
  end

  # A time-entry widget must not offer, or resolve, an issue template. `source` is a
  # closed column and this is the one place a widget chooses between its values.
  def test_the_source_bound_separates_the_two_widgets
    issues_template = Template.create!(project: @project, author: @admin, name: 'Issues',
                                       content: '<p>x</p>', source: 'issues',
                                       output: 'combined')

    assert_nil Subject.template_for(project: @project, actor: @admin,
                                    source: 'time_entries', template_id: issues_template.id)
    assert_not_includes Subject.templates_for(project: @project, actor: @admin,
                                             source: 'time_entries'),
                        issues_template
  end

  # A DASHBOARD BOX IS ONE DOCUMENT, so a `per_record` template is refused at the PICKER
  # rather than bounded at the render — see `WidgetReport::OUTPUT`. Both halves, because
  # a template absent from the picker but still resolvable from a stored id is precisely
  # the divergence this module exists to prevent.
  def test_a_per_record_template_is_neither_offered_nor_resolved
    per_record = Template.create!(project: @project, author: @admin, name: 'Per record',
                                  content: '<p>{{ issue.id }}</p>', source: 'issues',
                                  output: 'per_record')

    assert_not_includes Subject.templates_for(project: @project, actor: @admin,
                                              source: 'issues'),
                        per_record
    assert_nil Subject.template_for(project: @project, actor: @admin, source: 'issues',
                                    template_id: per_record.id)
    assert_nil Subject.render(project: @project, actor: @admin, block: 'report_by_issues',
                              settings: { report_template_id: per_record.id })
  end

  # FR-46. Every dashboard carried over from the base plugin holds ITS report_template_id,
  # which cannot resolve here until the importer has run. Nil is the answer; the caller's
  # empty state is the settings form.
  def test_an_unresolvable_or_blank_stored_id_is_nil_rather_than_an_error
    [nil, '', ' ', 999_999].each do |value|
      assert_nil Subject.template_for(project: @project, actor: @admin, source: 'issues',
                                      template_id: value),
                 "#{value.inspect} must resolve to nil, not raise"
    end
  end

  # THE PICKER AND THE LOOKUP ARE ONE DEFINITION. If they diverge, a form offers a
  # template the widget then refuses — which is the bug the old partial's comment
  # described. Asserted by construction: every template the picker offers must resolve.
  def test_every_template_the_picker_offers_also_resolves
    Template.create!(project: @project, author: @admin, name: 'A', content: '<p>a</p>',
                     source: 'issues', output: 'combined')
    Template.create!(project: nil, author: @admin, name: 'B', content: '<p>b</p>',
                     source: 'issues', output: 'combined')

    offered = Subject.templates_for(project: @project, actor: @admin, source: 'issues')
    assert offered.any?, 'precondition: the picker must offer something'

    offered.each do |template|
      assert_equal template,
                   Subject.template_for(project: @project, actor: @admin, source: 'issues',
                                        template_id: template.id),
                   "#{template.name} is offered by the picker but does not resolve"
    end
  end

  # ------------------------------------------------------------------ the frame

  # THE CLAIM THAT WOULD OTHERWISE BE INVISIBLE: the editor and the widget share ONE
  # frame definition. The objection to moving the markup out of the helper was that the
  # CSP and the body must not become separable; this asserts they did not, by identity
  # rather than by comparing two strings that could each drift.
  def test_the_helper_delegates_to_the_one_frame_definition
    helper = ReporterDashboards::TemplatesHelper
    assert_same Frame::CONTENT_SECURITY_POLICY, helper::CONTENT_SECURITY_POLICY
    assert_same Frame::SANDBOX, helper::SANDBOX
  end

  # NO `allow-same-origin`. That one token is the difference between a sandbox and a
  # decoration, so it is asserted as an absence and not only as a presence.
  def test_the_frame_is_an_opaque_origin
    markup = Frame.frame('<p>x</p>', title: 'Report')

    assert_includes markup, 'sandbox="allow-scripts"'
    assert_not_includes markup, 'allow-same-origin'
  end

  def test_the_frame_document_carries_the_policy_and_denies_network_access
    document = Frame.document('<p>body</p>')

    assert_includes document, 'Content-Security-Policy'
    assert_includes document, "default-src 'none'"
    assert_includes document, '<p>body</p>'
    # No connect-src hole, so nothing inside a report can call home.
    assert_not_includes document, 'connect-src'
  end

  # THE BODY IS ATTRIBUTE DATA, NOT MARKUP THE PAGE PARSES (INV-9). A body carrying a
  # script tag must reach the frame escaped in the srcdoc attribute rather than opening a
  # real element in the viewer's own document.
  def test_a_script_in_the_body_does_not_become_markup_in_the_parent_document
    markup = Frame.frame('<script>alert(1)</script>', title: 'Report')

    assert_not_includes markup, '<script>'
    assert_includes markup, '&lt;script&gt;'
  end

  # ------------------------------------------------ T-52: a project on the my-page widget

  def counting_template(name: 'Counts')
    Template.create!(project: nil, author: @admin, name: name,
                     content: 'ISSUES={{ issues.size }}', source: 'issues',
                     output: 'combined', visibility: Template::VISIBILITY_PUBLIC)
  end

  # jsmith's role carries no report permission in the fixture, and `projects_for` asks for
  # exactly that — so without this the picker examples measure the fixture rather than the
  # rule.
  def grant_reports_to_jsmith
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    User.current = nil
  end

  def my_page_body(actor, settings)
    widget = Subject.render_for_my_page(actor: actor, block: 'report_by_issues',
                                        settings: settings, logger: Rails.logger)
    [widget, widget&.outcome&.sections&.first&.body.to_s.strip]
  end

  def test_no_project_counts_everything_the_actor_can_see
    template = counting_template
    User.current = @admin

    widget, body = my_page_body(@admin, { report_template_id: template.id })

    assert_nil widget.project
    assert_equal "ISSUES=#{Issue.visible(@admin).count}", body
  end

  # THE POINT OF THE TASK. Project 2 is a SIBLING of project 1, so a widget bounded to
  # project 1 must stop counting it — which is the difference a saved query cannot express.
  def test_a_chosen_project_bounds_the_rows
    template = counting_template
    User.current = @admin
    everywhere = Issue.visible(@admin).count
    here = Issue.visible(@admin).where(project_id: @project.id).count
    assert_operator everywhere, :>, here, 'precondition: rows exist outside project 1'

    widget, body = my_page_body(@admin, { report_template_id: template.id,
                                          project_id: @project.id.to_s })

    assert_equal @project, widget.project
    assert_equal "ISSUES=#{here}", body
  end

  # FAILS CLOSED. The owner asked for one project; a revoked permission must not silently
  # turn that into every project (INV-3).
  def test_a_project_the_actor_may_no_longer_read_renders_nothing_and_says_so
    template = counting_template
    grant_reports_to_jsmith
    User.current = @jsmith
    # Project 1, because that is where jsmith holds the role the grant above touched.
    settings = { report_template_id: template.id, project_id: @project.id.to_s }
    assert Subject.render_for_my_page(actor: @jsmith, block: 'report_by_issues',
                                      settings: settings, logger: Rails.logger).outcome,
           'precondition: jsmith can read this project to begin with'

    @project.disable_module!(:reporter_dashboards_reports)
    widget = Subject.render_for_my_page(actor: @jsmith, block: 'report_by_issues',
                                        settings: settings, logger: Rails.logger)

    assert widget.project_unavailable
    assert_nil widget.outcome, 'a widget whose project is gone must render no report'
  end

  # NOT AN ORACLE. `find` would raise for an id that does not exist and return for one that
  # exists but is forbidden, and the my-page partials turn a raise into a visible error
  # placeholder — so the pair would answer which project ids exist. Both must look the same.
  def test_an_unusable_project_id_answers_the_same_whether_or_not_it_exists
    template = counting_template
    grant_reports_to_jsmith
    User.current = @jsmith
    @other.disable_module!(:reporter_dashboards_reports)
    missing = Project.maximum(:id).to_i + 1000

    forbidden = Subject.render_for_my_page(
      actor: @jsmith, block: 'report_by_issues',
      settings: { report_template_id: template.id, project_id: @other.id.to_s },
      logger: Rails.logger
    )
    nonexistent = Subject.render_for_my_page(
      actor: @jsmith, block: 'report_by_issues',
      settings: { report_template_id: template.id, project_id: missing.to_s },
      logger: Rails.logger
    )

    assert forbidden.project_unavailable
    assert nonexistent.project_unavailable
    assert_equal forbidden.to_h, nonexistent.to_h
  end

  def test_rubbish_in_the_stored_project_id_does_not_raise
    template = counting_template
    User.current = @admin

    %w[abc 0x1 -1 12.5].each do |rubbish|
      widget = Subject.render_for_my_page(
        actor: @admin, block: 'report_by_issues',
        settings: { report_template_id: template.id, project_id: rubbish },
        logger: Rails.logger
      )

      assert widget.project_unavailable, "#{rubbish.inspect} should be unusable, not fatal"
    end
  end

  # THE TEMPLATE LOOKUP IS NOT NARROWED. One keyword would narrow it, and then choosing a
  # project would silently unresolve a widget whose template belongs elsewhere.
  def test_choosing_a_project_still_resolves_a_template_from_another_project
    template = Template.create!(project: @other, author: @admin, name: 'Elsewhere',
                                content: 'ISSUES={{ issues.size }}', source: 'issues',
                                output: 'combined', visibility: Template::VISIBILITY_PUBLIC)
    User.current = @admin

    widget, = my_page_body(@admin, { report_template_id: template.id,
                                     project_id: @project.id.to_s })

    assert_equal template, widget.template
    assert_equal @project, widget.project
  end

  # THE SPENT-TIME NOTICE FOLLOWS THE PROJECT. `state_across_projects` speaks for every
  # project in reach, so over a project-bounded widget it would tell the reader about projects
  # the report does not cover — S-14's shape.
  def test_the_spent_time_notice_is_the_project_one_when_a_project_is_chosen
    template = Template.new(source: 'time_entries')
    Role.find(1).update_columns(time_entries_visibility: 'own')
    Role.find(1).add_permission!(:view_time_entries)

    assert_equal :text_reporter_time_entries_own_only,
                 Subject.time_entry_notice_key(template, @jsmith,
                                               project_ids: [@project.id])
    assert_equal :text_reporter_time_entries_own_only_across_projects,
                 Subject.time_entry_notice_key(template, @jsmith)
  end

  # THE ONE AN INDEPENDENT REVIEW MEASURED, and the reason the notice takes a SET rather
  # than the chosen project. With a saved query the rows come from the whole subtree, so a
  # notice asked about the root alone answers `:all` and prints nothing — over a figure that
  # has silently dropped rows in a descendant where the actor is a non-member. Silence over
  # a wrong number is what S-14 exists to remove.
  def test_the_notice_speaks_for_the_whole_bound_and_not_only_the_chosen_project
    template = Template.new(source: 'time_entries')
    descendant = narrowing_public_descendant

    assert_nil Subject.time_entry_notice_key(template, @jsmith, project_ids: [@project.id]),
               'precondition: the root alone answers "you see everything"'

    assert_equal :text_reporter_time_entries_own_only_in_these_projects,
                 Subject.time_entry_notice_key(template, @jsmith,
                                               project_ids: [@project.id, descendant.id])
  end

  # --------------------------------------------------- the two the first version got wrong

  # A PROJECT THAT CANNOT CONTRIBUTE A ROW MUST NOT PRODUCE A NOTICE, and the first version
  # of this notice said it did. It read "anything that is not `:all` narrows you", and
  # `TimeEntryVisibility.state` answers `:none` for a project whose `time_tracking` module
  # is simply switched off. On Redmine's own fixtures the ordinary grant plus the ordinary
  # subtree therefore printed *"your role lets you see only your own spent time"* over a
  # figure of four hours, three of which belong to somebody else and none of which is hidden
  # by any role. Measured end to end by an independent review; this is the regression guard.
  def test_a_project_with_time_tracking_off_produces_no_notice
    template = Template.new(source: 'time_entries')
    Role.find(1).update_columns(time_entries_visibility: 'all')
    Role.find(1).add_permission!(:view_time_entries)
    dark = Project.find(4)
    dark.disable_module!(:time_tracking)
    assert_equal :none,
                 RedmineReporterDashboards::Reporting::TimeEntryVisibility.state(@jsmith, dark),
                 'precondition: a module-less project answers :none'

    assert_nil Subject.time_entry_notice_key(template, @jsmith,
                                             project_ids: [@project.id, dark.id]),
               'a project that contributes no rows cannot make a claim false'
  end

  # AND IT IS STILL SAID WHEN THERE IS GENUINELY NOTHING TO SEE. The rule above must not
  # become "ignore `:none`" — when EVERY project in the bound answers it, the report is
  # empty for a permission reason and that is exactly what the reader has to be told.
  def test_a_bound_where_nothing_is_visible_still_says_so
    template = Template.new(source: 'time_entries')
    Role.all.each { |role| role.remove_permission!(:view_time_entries) }

    assert_equal :text_reporter_time_entries_not_visible,
                 Subject.time_entry_notice_key(template, @jsmith, project_ids: [@project.id])
    assert_equal :text_reporter_time_entries_not_visible_in_these_projects,
                 Subject.time_entry_notice_key(template, @jsmith,
                                               project_ids: [@project.id, Project.find(3).id])
  end

  # THE REGISTER FOLLOWS THE NUMBER OF PROJECTS, which is the other half of the same defect:
  # *"…only your own spent time in this project…"* over a bound of five is a sentence about
  # a project the reader cannot identify, and `time_entry_notice_key`'s own header condemned
  # exactly that before the code did it. One project keeps the project-scoped sentence.
  def test_the_sentence_is_plural_when_the_bound_holds_more_than_one_project
    template = Template.new(source: 'time_entries')
    descendant = narrowing_public_descendant
    Role.find(1).update_columns(time_entries_visibility: 'own')

    assert_equal :text_reporter_time_entries_own_only,
                 Subject.time_entry_notice_key(template, @jsmith, project_ids: [@project.id]),
                 'one project gets the project dashboard\'s own sentence'
    assert_equal :text_reporter_time_entries_own_only_everywhere,
                 Subject.time_entry_notice_key(template, @jsmith,
                                               project_ids: [@project.id, descendant.id]),
                 'own hours only in both: nothing is mixed'

    Role.find(1).update_columns(time_entries_visibility: 'all')
    assert_equal :text_reporter_time_entries_own_only_in_these_projects,
                 Subject.time_entry_notice_key(template, User.find(@jsmith.id),
                                               project_ids: [@project.id, descendant.id])
  end

  # "MIXES PROJECT HOURS WITH YOURS" ONLY WHERE SOMEBODY ELSE'S HOURS CAN BE IN THE REPORT.
  # Each case is compared with the rows core lets the actor see: the new sentence may stand
  # only above the actor's own.
  def test_own_hours_everywhere_is_not_called_a_mix
    template = Template.new(source: 'time_entries')
    own, all, blind = [['own', [:view_time_entries]], ['all', [:view_time_entries]], ['all', [:view_issues]]]
                      .map { |hours, granted| Role.generate!(permissions: granted, time_entries_visibility: hours) }
    Role.non_member.update!(permissions: [], time_entries_visibility: 'all')
    actor = User.generate!
    projects = [own, own, blind].map { |role| hours_project(actor, role) }
    everywhere = :text_reporter_time_entries_own_only_everywhere
    mixed = :text_reporter_time_entries_own_only_across_projects
    says = lambda do |expected, message|
      viewer = User.find(actor.id)
      assert_equal expected, Subject.time_entry_notice_key(template, viewer), message
      others = TimeEntry.visible(viewer).where.not(user_id: actor.id).exists?
      assert_equal expected == mixed, others, "#{message}: core's rows"
    end
    says.call(everywhere, 'own hours, and a project without the permission')

    wide = hours_project(actor, all)
    says.call(mixed, 'one project with all hours')
    wide.disable_module!(:time_tracking)
    says.call(everywhere, 'time tracking off in that project')
    wide.reload.enable_module!(:time_tracking)
    wide.close
    says.call(mixed, 'closed, and still readable')
    wide.archive
    says.call(everywhere, 'archived')

    open = hours_project(nil, nil, is_public: true)
    says.call(everywhere, 'a public project whose hours Non member does not see')
    Role.non_member.update!(permissions: [:view_time_entries], time_entries_visibility: 'own')
    says.call(everywhere, 'Non member sees own hours only')
    Role.non_member.update!(time_entries_visibility: 'all')
    says.call(mixed, 'Non member sees all hours of a public project')

    assert_equal everywhere, Subject.time_entry_notice_key(template, User.find(actor.id), project_ids: projects.map(&:id)),
                 'the same sentence for the projects of a dashboard'
    assert_equal :text_reporter_time_entries_own_only_in_these_projects,
                 Subject.time_entry_notice_key(template, User.find(actor.id), project_ids: [projects.first.id, open.id])
  end

  # WITHOUT ANY MEMBERSHIP THE BUILT-IN ROLE DECIDES, for the rows and so for the sentence.
  # It used to say that the report is empty, above the hours of public projects.
  def test_the_hours_of_public_projects_count_for_somebody_without_a_membership
    template = Template.new(source: 'time_entries')
    Project.update_all(is_public: false)
    outsider = User.generate!
    open = hours_project(outsider, Role.generate!(permissions: []), is_public: true)
    Member.where(user_id: outsider.id).destroy_all
    hours_project(nil, nil)
    says = lambda do |expected, message, viewer = outsider|
      viewer = User.find(viewer.id)
      assert_empty viewer.memberships
      whose = TimeEntry.visible(viewer).distinct.pluck(:user_id).map { |id| id == viewer.id ? :own : :other }
      key, rows = expected
      assert_equal rows, whose.sort, "#{message}: core's rows"
      if key
        assert_equal key, Subject.time_entry_notice_key(template, viewer), message
      else
        assert_nil Subject.time_entry_notice_key(template, viewer), message
      end
    end
    empty = [:text_reporter_time_entries_not_visible_anywhere, []]
    everybody = [nil, [:other, :own]]

    Role.non_member.update!(permissions: [])
    says.call(empty, 'Non member without the permission')
    Role.non_member.update!(permissions: [:view_time_entries], time_entries_visibility: 'all')
    says.call(everybody, 'Non member sees all hours')
    Role.non_member.update!(time_entries_visibility: 'own')
    says.call([:text_reporter_time_entries_own_only_everywhere, [:own]], 'Non member sees own hours')

    Role.non_member.update!(time_entries_visibility: 'all')
    narrow = hours_project(outsider, Role.generate!(permissions: []), is_public: true)
    Member.where(user_id: outsider.id).destroy_all
    given = Role.generate!(permissions: [:view_time_entries], time_entries_visibility: 'own')
    Member.create!(principal: Group.non_member, project: narrow, roles: [given])
    says.call([:text_reporter_time_entries_own_only_across_projects, [:other, :own]], 'one project gives Non member another role')
    narrow.archive
    says.call(everybody, 'that project archived')
    open.close
    says.call(everybody, 'closed, and still readable')
    open.reload.disable_module!(:time_tracking)
    says.call(empty, 'time tracking off')

    open.reload.enable_module!(:time_tracking)
    Role.anonymous.update!(permissions: [:view_time_entries], time_entries_visibility: 'all')
    says.call([nil, [:other, :other]], 'Anonymous sees all hours', User.anonymous)
    Role.anonymous.update!(time_entries_visibility: 'own')
    says.call(empty, 'Anonymous has no own hours', User.anonymous)
  end

  # A member who sees all hours in their own projects, and only their own in a public one.
  def test_a_public_project_can_narrow_a_member
    template = Template.new(source: 'time_entries')
    Project.update_all(is_public: false)
    actor = User.generate!
    hours_project(actor, Role.generate!(permissions: [:view_time_entries], time_entries_visibility: 'all'))
    Role.non_member.update!(permissions: [:view_time_entries], time_entries_visibility: 'own')
    assert_nil Subject.time_entry_notice_key(template, User.find(actor.id))

    hours_project(nil, nil, is_public: true)
    assert_equal :text_reporter_time_entries_own_only_across_projects,
                 Subject.time_entry_notice_key(template, User.find(actor.id))
  end

  # The sentence costs as many queries for many projects as for a few.
  def test_the_notice_does_not_query_per_project
    template = Template.new(source: 'time_entries')
    own = Role.generate!(permissions: [:view_time_entries], time_entries_visibility: 'own')
    Role.non_member.update!(permissions: [])
    few, many = [3, 12].map do |size|
      actor = User.generate!
      ids = Array.new(size) { hours_project(actor, own).id }
      [nil, ids].map do |project_ids|
        viewer = User.find(actor.id)
        count_queries do
          assert_equal :text_reporter_time_entries_own_only_everywhere,
                       Subject.time_entry_notice_key(template, viewer, project_ids: project_ids)
        end
      end
    end

    assert_equal few, many
  end

  def test_the_notice_does_not_query_per_public_project
    template = Template.new(source: 'time_entries')
    Role.non_member.update!(permissions: [:view_time_entries], time_entries_visibility: 'own')
    outsider = User.generate!
    few, many = [3, 12].map do |size|
      size.times { hours_project(nil, nil, is_public: true) }
      viewer = User.find(outsider.id)
      count_queries do
        assert_equal :text_reporter_time_entries_own_only_everywhere, Subject.time_entry_notice_key(template, viewer)
      end
    end

    assert_equal few, many
    assert_operator many, :<=, 15
  end

  def count_queries(&)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:cached] || %w[SCHEMA TRANSACTION].include?(payload[:name]) }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
    count
  end

  # A project with time tracking on and an hour of `actor`, when there is one, and of dlopper.
  def hours_project(actor, role, **attributes)
    project = Project.generate!(is_public: false, enabled_module_names: ['time_tracking'], **attributes)
    Member.create!(principal: actor, project: project, roles: [role]) if actor
    [actor, User.find_by!(login: 'dlopper')].compact.each do |author|
      TimeEntry.new(project: project, user: author, author: author, hours: 1, spent_on: Date.new(2026, 3, 10),
                    activity: TimeEntryActivity.where(active: true).first).save!(validate: false)
    end
    project
  end

  # A project id the bound carries but the table no longer holds is skipped rather than read
  # as `:none`, for the same reason: it contributes no rows.
  def test_a_project_id_that_no_longer_resolves_changes_nothing
    template = Template.new(source: 'time_entries')
    Role.find(1).update_columns(time_entries_visibility: 'all')
    Role.find(1).add_permission!(:view_time_entries)

    assert_nil Subject.time_entry_notice_key(template, @jsmith,
                                             project_ids: [@project.id, 999_999])
  end

  # jsmith is a NON-MEMBER of project 3 and the built-in Non member role is what narrows him
  # there, which is the shape the bound exists for: a descendant he can read and cannot read
  # fully. Returns the descendant.
  def narrowing_public_descendant
    descendant = Project.find(3)
    assert_equal @project.id, descendant.parent_id, 'precondition: project 3 is a descendant'
    Role.find(1).update_columns(time_entries_visibility: 'all')
    Role.find(1).add_permission!(:view_time_entries)
    Role.non_member.update_columns(time_entries_visibility: 'own')
    Role.non_member.add_permission!(:view_time_entries)
    descendant.update_columns(is_public: true)
    descendant.enable_module!(:time_tracking)
    descendant
  end

  # AND THE SET IS THE ONE THE SCOPE ACTUALLY APPLIES, asked of `ReportScope` rather than
  # rebuilt here — so the notice and the figures cannot drift apart. This is the assertion
  # that would catch a second copy of that branch appearing.
  # THE SETTING IS PINNED RATHER THAN INHERITED (CLAUDE.md §6). The assertion below is
  # about the subtree, which is what `display_subprojects_issues` answers ON — so on an
  # installation whose administrator turned it off this example would go red for a reason
  # that has nothing to do with its subject. An independent review measured exactly that:
  # stubbed off, this file went to 1 failure while the integration file stayed green.
  def test_the_widget_carries_the_project_ids_the_scope_bounds_to
    template = counting_template
    User.current = @admin
    with_settings(display_subprojects_issues: '1') do
    query = IssueQuery.new(name: 'all', project: nil, user: @admin, visibility: 2)
    query.filters = {}
    query.save!

    with_query = Subject.render_for_my_page(
      actor: @admin, block: 'report_by_issues',
      settings: { report_template_id: template.id, project_id: @project.id.to_s,
                  query_id: query.id.to_s },
      logger: Rails.logger
    )
    without = Subject.render_for_my_page(
      actor: @admin, block: 'report_by_issues',
      settings: { report_template_id: template.id, project_id: @project.id.to_s },
      logger: Rails.logger
    )

    assert_equal ([@project.id] + @project.descendants.ids).sort,
                 with_query.project_ids.sort,
                 'a query is bounded to the subtree while the setting is on'
    assert_equal [@project.id], without.project_ids,
                 'with no query the bound is this project alone'
    assert_nil Subject.render_for_my_page(
      actor: @admin, block: 'report_by_issues',
      settings: { report_template_id: template.id }, logger: Rails.logger
    ).project_ids, 'with no project nothing is bounded'
    end
  end

  # The picker must not offer a project whose report would then be empty for a permission
  # reason, and must not offer one the actor cannot read at all.
  def test_the_picker_offers_only_projects_the_actor_may_read_reports_in
    grant_reports_to_jsmith
    User.current = @jsmith
    @other.disable_module!(:reporter_dashboards_reports)

    offered = Subject.projects_for(actor: @jsmith)

    assert_includes offered, @project
    assert_not_includes offered, @other
    # ANONYMOUS GETS NOTHING AT ALL, and the first version of this line asserted something
    # weaker that could not fail: `projects_for` short-circuits on `logged?`, so
    # `[] - anything` was empty whatever the rule underneath said. An independent review
    # pointed it out. The claim is that a my-page widget has no anonymous reader — my-page
    # requires a session — so the honest assertion is emptiness, and it discriminates: the
    # short-circuit is what makes it true.
    assert_empty Subject.projects_for(actor: User.anonymous).to_a,
                 'my-page has no anonymous viewer, so the picker offers nothing'
  end
end
