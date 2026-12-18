# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build H2 (Jan, 2026-12-14) — extra lists: a template declares named saved-query slots and a
# dashboard block fills each one. This file holds the model, the resolution, the render, the
# exchange, the block-settings and the linter halves; the surfaces are in the functional and
# integration tests of the same name.
#
# Every example here fails on e83f926, where `ExtraLists`, the `extra_lists` column, `queries`
# and `query_slot:` do not exist (a NameError, an unknown attribute, or a nil render).
#
# Queries are built here rather than taken from Redmine's fixtures, filtering on `issue_id`,
# so the expected rows are a fact of this file and not of a branch-versioned fixture.
class ReporterDashboardsExtraListsTest < ActiveSupport::TestCase
  include Redmine::I18n

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers,
           :queries, :custom_fields, :custom_fields_projects, :custom_fields_trackers

  Template = RedmineReporterDashboards::Template
  ExtraLists = RedmineReporterDashboards::ExtraLists
  ReportRun = RedmineReporterDashboards::Reporting::ReportRun
  Exchange = RedmineReporterDashboards::Reporting::Exchange
  BlockSettings = RedmineReporterDashboards::BlockSettings
  Linter = RedmineReporterDashboards::TemplateLinter

  def setup
    set_language_if_valid 'en'
    @project = Project.find(1)
    @admin = User.find_by!(login: 'admin')
    @jsmith = User.find_by!(login: 'jsmith')
    @project.enable_module!(:reporter_dashboards_reports)
    User.current = nil
  end

  def teardown
    User.current = nil
  end

  # ------------------------------------------------------------------ the model

  def test_lists_are_stored_as_json_and_read_back_in_order
    template = build_template(extra_lists: lists_param)
    template.save!

    assert_equal [%w[lessons Lessons], %w[risks Risks]],
                 template.reload.extra_lists.map { |list| [list.name, list.label] }
    assert_equal %w[lessons risks], template.extra_list_names
    assert_equal [{ 'name' => 'lessons', 'label' => 'Lessons' },
                  { 'name' => 'risks', 'label' => 'Risks' }], JSON.parse(template[:extra_lists])
  end

  def test_blank_form_rows_are_dropped_and_no_lists_is_null
    template = build_template(extra_lists: { '0' => { 'name' => '', 'label' => '' },
                                             '1' => { 'name' => ' ', 'label' => '' } })
    template.save!

    assert_nil template.reload[:extra_lists], 'no lists must be NULL, as before migration 013'
    assert_equal [], template.extra_lists
  end

  # At the limit and one past it.
  def test_five_lists_are_valid_and_six_are_refused
    five = (1..5).map { |n| { 'name' => "list#{n}", 'label' => "List #{n}" } }
    assert build_template(extra_lists: five).valid?

    six = five + [{ 'name' => 'list6', 'label' => 'List 6' }]
    template = build_template(extra_lists: six)
    assert_not template.valid?
    assert_includes template.errors.full_messages.join, 'at most 5 lists'
  end

  def test_names_must_be_slugs_of_at_most_31_characters
    assert build_template(extra_lists: [{ 'name' => "a#{'b' * 30}", 'label' => 'X' }]).valid?

    ['b' * 32, 'Lessons', '1st', 'has-dash', 'has space', ''].each do |bad|
      template = build_template(extra_lists: [{ 'name' => bad, 'label' => 'X' }])
      assert_not template.valid?, "#{bad.inspect} must be refused"
      assert template.errors.include?(:extra_lists)
    end
  end

  def test_labels_are_required_and_at_most_60_characters
    assert build_template(extra_lists: [{ 'name' => 'a', 'label' => 'x' * 60 }]).valid?
    assert_not build_template(extra_lists: [{ 'name' => 'a', 'label' => 'x' * 61 }]).valid?
    assert_not build_template(extra_lists: [{ 'name' => 'a', 'label' => '' }]).valid?
  end

  def test_duplicate_names_are_refused
    template = build_template(extra_lists: [{ 'name' => 'a', 'label' => 'A' },
                                            { 'name' => 'a', 'label' => 'B' }])
    assert_not template.valid?
    assert_includes template.errors.full_messages.join, 'more than once'
  end

  def test_lists_are_refused_on_a_time_entry_template
    template = build_template(source: 'time_entries', extra_lists: lists_param)
    assert_not template.valid?
    assert_includes template.errors.full_messages.join, 'only available on templates about issues'
  end

  def test_unparseable_stored_text_reads_as_no_lists_rather_than_raising
    template = build_template
    template.save!
    template.update_column(:extra_lists, '{not json')

    assert_equal [], template.reload.extra_lists
    assert_equal [], ExtraLists.parse('{"name":"x"}'), 'an object instead of an array is no lists'
  end

  # ------------------------------------------------------------------ resolution

  def test_a_visible_query_resolves_and_an_invisible_one_does_not
    mine = issue_query('Mine', [1], user: @admin, visibility: Query::VISIBILITY_PRIVATE)
    slots = ExtraLists.resolve(ExtraLists.parse(lists_param), { 'lessons' => mine.id.to_s,
                                                                 'risks' => mine.id.to_s }, @jsmith)

    assert_not slots['lessons'].configured?, "a private query of another user must not resolve"

    slots = ExtraLists.resolve(ExtraLists.parse(lists_param), { 'lessons' => mine.id.to_s }, @admin)
    assert_equal mine, slots['lessons'].query
    assert_not slots['risks'].configured?, 'an unset list is unconfigured'
  end

  def test_garbage_ids_and_a_nil_actor_resolve_nothing
    query = issue_query('Public', [1])
    lists = ExtraLists.parse(lists_param)

    ["#{query.id} OR 1=1", '-1', 'abc', '1' * 11, ''].each do |raw|
      assert_not ExtraLists.resolve(lists, { 'lessons' => raw }, @admin)['lessons'].configured?, raw
    end
    assert_not ExtraLists.resolve(lists, { 'lessons' => query.id.to_s }, nil)['lessons'].configured?,
               'a nil actor must not fall back to User.current inside Query.visible'
  end

  def test_chosen_ids_read_both_key_shapes
    lists = ExtraLists.parse(lists_param)
    assert_equal({ 'lessons' => '7', 'risks' => 9 },
                 ExtraLists.chosen_ids(lists, { 'query_id_lessons' => '7', query_id_risks: 9 }))
  end

  # ------------------------------------------------------------------ the render

  def test_queries_name_renders_the_chosen_query_in_its_own_order
    lessons = issue_query('Lessons', [1, 2, 3], sort: [%w[id desc]])
    template = saved_template(content: '{% for i in queries.lessons %}{{ i.id }},{% endfor %}' \
                                       '|{{ queries.risks.size }}|{{ queries.nope }}')

    body = render(template, ids: { 'lessons' => lessons.id.to_s })

    expected = Issue.visible(@admin).where(id: [1, 2, 3]).order(id: :desc).pluck(:id)
    assert_equal 3, expected.size, 'precondition: the admin sees issues 1, 2 and 3'
    assert_equal "#{expected.join(',')},|0|", body
  end

  def test_the_preview_row_cap_applies_to_extra_lists_as_to_the_main_list
    lessons = issue_query('Lessons', Issue.where(project_id: 1).order(:id).limit(4).pluck(:id))
    template = saved_template(content: '{% for i in queries.lessons %}x{% endfor %}')

    run = ReportRun.new(template: template, actor: @admin, scope: Issue.visible(@admin),
                        guard: guard, output_class: :preview, limit: 2,
                        extra_list_ids: { 'lessons' => lessons.id.to_s },
                        extra_list_surface: :chosen)

    assert_equal 'xx', run.call.sections.first.body.strip
  end

  def test_a_template_without_lists_gets_no_queries_variable
    template = saved_template(content: '[{{ queries }}]', extra_lists: nil)

    assert_equal '[]', render(template, ids: { 'lessons' => issue_query('Q', [1]).id.to_s })
  end

  def test_the_query_slot_binds_sql_aggregate_to_the_chosen_query
    risks = issue_query('Risks', [1, 2])
    template = saved_template(
      content: '{% sql_aggregate query_slot: risks, group_by: status, assign_to: s %}{{ s.total }}' \
               '|{% sql_aggregate query_slot: lessons, group_by: status, assign_to: t %}{{ t.total }}'
    )

    body = render(template, ids: { 'risks' => risks.id.to_s })

    assert_equal "#{Issue.visible(@admin).where(id: [1, 2]).count}|0", body,
                 'an unconfigured slot must count nothing, never fall back to the main list'
  end

  def test_an_undeclared_query_slot_counts_nothing_and_is_recorded
    template = saved_template(content: '{% sql_aggregate query_slot: ghost, group_by: status, ' \
                                       'assign_to: s %}{{ s.total }}')
    run = report_run(template, ids: {}, surface: :block)
    outcome = run.call

    assert_equal '0', outcome.sections.first.body.strip
    assert_includes outcome.degradations.map(&:code), :aggregation_query_slot_unknown
  end

  # The notice, per surface. `:block` says nothing (the block partial does); `:chosen` names the
  # list as unset; `:none` says the list is filled in a dashboard block.
  def test_an_unconfigured_list_is_recorded_per_surface
    template = saved_template(content: '{{ queries.lessons.size }}{{ queries.risks.size }}')
    configured = { 'lessons' => issue_query('Q', [1]).id.to_s }

    assert_equal [], codes(report_run(template, ids: configured, surface: :block).call)
    assert_equal [[:extra_list_unset, 'Risks']],
                 labelled(report_run(template, ids: configured, surface: :chosen).call)
    assert_equal [[:extra_list_unavailable, 'Lessons'], [:extra_list_unavailable, 'Risks']],
                 labelled(ReportRun.new(template: template, actor: @admin,
                                        scope: Issue.visible(@admin), guard: guard).call)
  end

  def test_the_degradation_sentences_name_the_label
    assert_equal "No query is chosen for the list 'Risks', so it is empty.",
                 l(:text_reporter_degradation_extra_list_unset, label: 'Risks')
    assert_equal "Choose a query for 'Risks' in this block's settings.",
                 l(:text_reporter_extra_list_choose, label: 'Risks')
  end

  # ------------------------------------------------------------------ independent review

  # M2 — THE ROWS ARE THE RUN ACTOR'S, WHOEVER `User.current` IS. `IssueQuery#base_scope` reads
  # `Issue.visible` with no argument; with the ambient user an administrator and the actor
  # jsmith, the extra list must still hold only what jsmith may see. Failed before the review
  # fix: the hidden issue was listed.
  def test_the_rows_follow_the_run_actor_not_the_ambient_user
    viewer = User.generate!
    hidden = Issue.where.not(id: Issue.visible(viewer).select(:id)).order(:id).first
    assert hidden, 'precondition: some issue a non-member cannot see'
    assert Issue.visible(viewer).exists?(id: 1), 'precondition: issue 1 is in a public project'
    query = issue_query('Global', [1, hidden.id], project: nil)
    template = saved_template(content: '{% for i in queries.lessons %}{{ i.id }},{% endfor %}' \
                                       '|{% sql_aggregate query_slot: lessons, group_by: status, ' \
                                       'assign_to: s %}{{ s.total }}')

    User.current = @admin
    outcome = ReportRun.new(template: template, actor: viewer, scope: Issue.visible(viewer),
                            guard: guard, output_class: :widget,
                            extra_list_ids: { 'lessons' => query.id.to_s },
                            extra_list_surface: :block).call

    assert_equal '1,|1', outcome.sections.first.body.strip
  end

  # M1 — AN EXTRA LIST IS BOUNDED TO THE REPORT'S PROJECT, LIKE THE MAIN LIST. A global query
  # picked on project 1's dashboard must not count issues of an unrelated project. Failed
  # before the review fix: the other project's issue was listed.
  def test_an_extra_list_is_bounded_to_the_reports_project
    outside = Issue.visible(@admin).where.not(project_id: @project.self_and_descendants.ids)
                   .order(:id).first
    assert outside, 'precondition: an issue outside project 1 and its subtree'
    query = issue_query('Global', [1, outside.id], project: nil, sort: [%w[id asc]])
    template = saved_template(content: '{% for i in queries.lessons %}{{ i.id }},{% endfor %}')

    User.current = @admin
    bounded = ReportRun.new(template: template, actor: @admin, scope: Issue.visible(@admin),
                            guard: guard, output_class: :widget,
                            extra_list_ids: { 'lessons' => query.id.to_s },
                            extra_list_surface: :block, extra_list_project: @project).call
    unbounded = report_run(template, ids: { 'lessons' => query.id.to_s }, surface: :block).call

    assert_equal '1,', bounded.sections.first.body.strip
    assert_equal "1,#{outside.id},", unbounded.sections.first.body.strip,
                 'with no project (a My page block with none chosen) the list is unbounded'
  end

  # M3 — THE BATCH'S ID SET FOLLOWS AN ORDERED SCOPE'S ORDER AND LIMIT. Before the fix it took
  # `reorder(nil)`, so the rows an ordered list renders and the rows whose values were
  # prefetched could differ.
  def test_the_batch_id_set_follows_an_ordered_scope
    scope = Issue.where(id: [1, 2, 3]).order(id: :desc)
    batch = RedmineReporterDashboards::Liquid::Batch.new(actor: @admin, scope: scope, limit: 2)

    assert_equal [3, 2], batch.ids
    assert_equal [3], RedmineReporterDashboards::Liquid::Batch.new(actor: @admin,
                                                                  scope: scope.limit(1)).ids
  end

  # m2 — names that would shadow a template variable or a drop method are refused.
  def test_reserved_names_are_refused
    %w[issues project query to_s inspect].each do |name|
      template = build_template(extra_lists: [{ 'name' => name, 'label' => 'X' }])
      assert_not template.valid?, "#{name} must be refused"
      assert_includes template.errors.full_messages.join, 'already uses'
    end
  end

  # ------------------------------------------------------------------ exchange

  def test_export_omits_the_key_for_a_template_without_lists
    assert_not Exchange.attributes(saved_template(extra_lists: nil)).key?('extra_lists')
  end

  def test_export_and_import_carry_the_lists
    exported = Exchange.attributes(saved_template)
    assert_equal [{ 'name' => 'lessons', 'label' => 'Lessons' },
                  { 'name' => 'risks', 'label' => 'Risks' }], exported['extra_lists']

    parsed = Exchange.parse(JSON.generate('format_version' => 1, 'template' => exported))
    copy = build_template(**parsed.symbolize_keys.slice(:name, :content, :source, :output,
                                                        :extra_lists))
    assert copy.valid?, copy.errors.full_messages.join(', ')
    assert_equal %w[lessons risks], copy.extra_list_names
  end

  def test_an_old_bundle_without_the_key_imports_unchanged
    parsed = Exchange.parse(JSON.generate('format_version' => 1,
                                          'template' => { 'name' => 'Old', 'content' => 'x' }))
    assert_not parsed.key?('extra_lists')
  end

  def test_a_malformed_extra_lists_value_is_refused
    ['lessons', [1, 2], { 'name' => 'a' }].each do |bad|
      assert_raises(Exchange::InvalidBundle, bad.inspect) do
        Exchange.parse(JSON.generate('template' => { 'name' => 'T', 'extra_lists' => bad }))
      end
    end
  end

  # ------------------------------------------------------------------ block settings

  def test_block_settings_store_a_list_query_as_an_integer
    clean = BlockSettings.sanitize({ 'query_id_lessons' => '12', 'query_id_risks' => '' },
                                   block: 'report_by_issues')
    assert_equal({ 'query_id_lessons' => 12, 'query_id_risks' => nil }, clean)
  end

  def test_block_settings_drop_a_non_numeric_list_query
    clean = BlockSettings.sanitize({ 'query_id_lessons' => '12; DROP' }, block: 'report_by_issues')
    assert_equal({}, clean)
  end

  # ------------------------------------------------------------------ linter

  def test_the_linter_warns_about_an_undeclared_list
    findings = Linter.analyse('{{ queries.lesons.size }} {% sql_aggregate query_slot: "ghost" %}',
                              extra_lists: %w[lessons]).findings
    undeclared = findings.select { |finding| finding.rule == 'extra_lists.undeclared' }

    assert_equal 2, undeclared.sum(&:count)
    assert undeclared.all? { |finding| finding.severity == :warning }
    assert_includes findings.map(&:rule), 'extra_lists.unused', '`lessons` is never read'
  end

  def test_the_linter_is_quiet_when_every_list_is_declared_and_used
    findings = Linter.analyse('{% for i in queries.lessons %}{% endfor %}' \
                              '{% sql_aggregate query_slot: risks %}',
                              extra_lists: %w[lessons risks]).findings
    assert_empty findings.select { |finding| finding.rule.start_with?('extra_lists.') }
  end

  def test_the_linter_skips_list_rules_for_callers_that_do_not_know_the_lists
    findings = Linter.analyse('{{ queries.ghost }}').findings
    assert_empty findings.select { |finding| finding.rule.start_with?('extra_lists.') }
  end

  # ------------------------------------------------------------------ the multiview (2026-12-18)
  #
  # Every example below fails on 8c3e4a4: `optional` is not read, `queries.<name>` is a plain
  # issues collection with no `query` or `label`, and the linter reads no `queries[...]`.

  def test_the_optional_flag_is_stored_only_where_set
    template = saved_template(extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons' },
                                            { 'name' => 'risks', 'label' => 'Risks', 'optional' => '1' }])

    assert_equal [{ 'name' => 'lessons', 'label' => 'Lessons' },
                  { 'name' => 'risks', 'label' => 'Risks', 'optional' => true }],
                 JSON.parse(template.reload[:extra_lists])
    assert_equal [false, true], template.extra_lists.map { |list| list.optional == true }
  end

  def test_only_a_ticked_box_or_true_makes_a_list_optional
    parsed = ExtraLists.parse([{ 'name' => 'a', 'label' => 'A', 'optional' => '0' },
                               { 'name' => 'b', 'label' => 'B', 'optional' => 'yes' },
                               { 'name' => 'c', 'label' => 'C', 'optional' => true },
                               { 'name' => 'd', 'label' => 'D', 'optional' => 'true' },
                               { 'name' => '', 'label' => '', 'optional' => '1' }])

    assert_equal [['a', false], ['b', false], ['c', true], ['d', true]],
                 parsed.map { |list| [list.name, list.optional == true] },
                 'a blank row with only the box ticked is still not a list'
  end

  def test_an_unset_optional_list_is_not_recorded_where_queries_are_chosen
    template = saved_template(content: '{{ queries.lessons.size }}{{ queries.risks.size }}',
                              extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons', 'optional' => true },
                                            { 'name' => 'risks', 'label' => 'Risks' }])

    assert_equal [[:extra_list_unset, 'Risks']],
                 labelled(report_run(template, ids: {}, surface: :chosen).call)
    assert_equal [[:extra_list_unavailable, 'Lessons'], [:extra_list_unavailable, 'Risks']],
                 labelled(ReportRun.new(template: template, actor: @admin,
                                        scope: Issue.visible(@admin), guard: guard).call),
                 'where no query can be chosen, an optional list is empty for the same reason as any other'
  end

  def test_the_block_names_only_required_unset_lists
    template = saved_template(content: 'x',
                              extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons', 'optional' => true },
                                            { 'name' => 'risks', 'label' => 'Risks' }])
    run = report_run(template, ids: {}, surface: :block)
    run.call

    assert_equal ['Risks'], RedmineReporterDashboards::WidgetReport.send(:unset_lists, template, run)
  end

  def test_export_and_import_carry_the_optional_flag
    template = saved_template(extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons', 'optional' => true }])
    exported = Exchange.attributes(template)
    assert_equal [{ 'name' => 'lessons', 'label' => 'Lessons', 'optional' => true }], exported['extra_lists']

    parsed = Exchange.parse(JSON.generate('format_version' => 1, 'template' => exported))
    copy = build_template(**parsed.symbolize_keys.slice(:name, :content, :source, :output, :extra_lists))
    assert_equal [true], copy.extra_lists.map(&:optional)
  end

  def test_a_list_answers_its_query_and_label
    lessons = issue_query('Lessons learned', [1, 2])
    template = saved_template(content: '{{ queries.lessons.query.name }}|{{ queries.lessons.query.url }}|' \
                                       '{{ queries.lessons.label }}|{{ queries.lessons.size }}|' \
                                       '{% if queries.risks.query == nil %}none{% endif %}|{{ queries.risks.label }}')

    body = render(template, ids: { 'lessons' => lessons.id.to_s })

    url = "#{Setting.protocol}://#{Setting.host_name}/projects/#{@project.identifier}/issues?query_id=#{lessons.id}"
    assert_equal "Lessons learned|#{url}|Lessons|2|none|Risks", body
  end

  def test_a_query_the_actor_cannot_see_answers_nil
    hidden = issue_query('Hidden', [1], user: @jsmith, visibility: Query::VISIBILITY_PRIVATE)
    shown = issue_query('Shown', [2])
    template = saved_template(
      content: '[{{ queries.lessons.query.name }}|{{ queries.risks.query.name }}]{{ queries.lessons.size }}'
    )

    assert_equal '[|Shown]0', render(template, ids: { 'lessons' => hidden.id.to_s, 'risks' => shown.id.to_s })
  end

  def test_a_list_is_read_by_a_variable
    lessons = issue_query('Lessons', [1, 2])
    template = saved_template(
      content: '{% assign names = "lessons,risks" | split: "," %}' \
               '{% for n in names %}{{ queries[n].label }}={{ queries[n].size }};{% endfor %}'
    )

    assert_equal 'Lessons=2;Risks=0;', render(template, ids: { 'lessons' => lessons.id.to_s })
  end

  def test_the_linter_reads_queries_by_index
    dynamic = Linter.analyse('{% for n in names %}{{ queries[n].size }}{% endfor %}',
                             extra_lists: %w[lessons risks]).findings
    assert_empty dynamic.select { |finding| finding.rule.start_with?('extra_lists.') },
                 'a variable index may read any list, so none is unused'
    nested = Linter.analyse('{{ queries[names[0]].size }}', extra_lists: %w[lessons]).findings
    assert_empty nested.select { |finding| finding.rule.start_with?('extra_lists.') }
    empty = Linter.analyse('{{ queries[""].size }} {{ queries.lessons.size }}', extra_lists: %w[lessons]).findings
    assert_empty empty.select { |finding| finding.rule.start_with?('extra_lists.') }

    literal = Linter.analyse('{{ queries["lessons"].size }} {{ queries[\'ghost\'].size }}',
                             extra_lists: %w[lessons risks]).findings
    assert_equal [['extra_lists.undeclared', 1], ['extra_lists.unused', 1]],
                 literal.select { |finding| finding.rule.start_with?('extra_lists.') }
                        .map { |finding| [finding.rule, finding.count] }.sort
  end

  private

  def lists_param
    [{ 'name' => 'lessons', 'label' => 'Lessons' }, { 'name' => 'risks', 'label' => 'Risks' }]
  end

  def build_template(**attributes)
    Template.new({ project: @project, author: @admin, name: 'Lists', content: 'x',
                   source: 'issues', output: 'combined',
                   visibility: Template::VISIBILITY_PUBLIC }.merge(attributes))
  end

  def saved_template(content: 'x', extra_lists: lists_param)
    template = build_template(content: content, extra_lists: extra_lists)
    template.save!
    template
  end

  def issue_query(name, ids, user: @admin, visibility: Query::VISIBILITY_PUBLIC, sort: nil,
                  project: @project)
    query = IssueQuery.new(name: name, project: project, user: user, visibility: visibility)
    query.filters = {}
    query.add_filter('status_id', '*', [''])
    query.add_filter('issue_id', '=', [ids.join(',')])
    query.sort_criteria = sort if sort
    query.save!
    query
  end

  def guard
    RedmineReporterDashboards::Render::BatchGuard.new(logger: Rails.logger)
  end

  def report_run(template, ids:, surface:)
    ReportRun.new(template: template, actor: @admin, scope: Issue.visible(@admin), guard: guard,
                  output_class: :widget, extra_list_ids: ids, extra_list_surface: surface)
  end

  def render(template, ids:)
    # `Query#base_scope` reads `Issue.visible` with no argument, i.e. User.current, exactly as
    # the `query_id:` path does; a widget render always has the viewer as User.current.
    User.current = @admin
    outcome = report_run(template, ids: ids, surface: :block).call
    assert outcome.ok?, outcome.diagnostic.inspect
    outcome.sections.first.body.strip
  end

  def codes(outcome)
    outcome.degradations.map(&:code)
  end

  def labelled(outcome)
    outcome.degradations.map { |degradation| [degradation.code, degradation.data['label']] }
  end
end
