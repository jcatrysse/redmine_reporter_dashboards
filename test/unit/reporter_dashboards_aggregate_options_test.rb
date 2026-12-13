# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build F (2026-12-12), against a real Redmine and a real database: `state:`,
# `closed_within_days:`, the time-series drill URLs, the open-past-due split of `on_time`,
# `series_empty_label:` and `group_by_field:`.
#
# THE STRONG CHECK IS THE ROUND TRIP. A drill URL must return exactly the issues the bucket
# counted, so every example that reads a URL also OPENS it: the query string is rebuilt into an
# `IssueQuery` and the issues it returns are compared with the count. A URL that merely
# contains the right filter names passes a weaker test and still links to the wrong list.
#
# The clock is pinned (`travel_to`), every fixture issue is created here with explicit dates,
# and the scope is the issues of this file only, so nothing depends on fixtures or on today.
class ReporterDashboardsAggregateOptionsTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :issue_statuses, :trackers, :projects_trackers, :enumerations, :user_preferences,
           :issue_categories, :versions

  Template = RedmineReporterDashboards::Template
  ReportRun = RedmineReporterDashboards::Reporting::ReportRun

  NOW = Time.utc(2026, 12, 12, 12, 0, 0)
  TAG = 'RRD-F-'

  def setup
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @admin = User.find_by!(login: 'admin')
    @manager = User.find(2)
    @developer = User.find(3)
    User.current = nil
    Issue.where('subject LIKE ?', "#{TAG}%").delete_all

    open_status = IssueStatus.find(1)
    assigned = IssueStatus.find(2)
    closed = IssueStatus.where(is_closed: true).order(:id).first
    @closed_status = closed
    # name:          status    created      closed       due
    @a = issue('A', open_status, '2026-12-01', nil, '2026-12-05')   # open, past due
    @b = issue('B', assigned, '2026-11-20', nil, '2027-01-01')      # open, not yet due
    @c = issue('C', open_status, '2026-10-05', nil, nil)            # open, no due date
    @d = issue('D', closed, '2026-11-25', '2026-12-10', '2026-12-09') # closed 2 days ago, late
    @e = issue('E', closed, '2026-11-02', '2026-12-08', '2026-12-20') # closed 4 days ago, on time
    @f = issue('F', closed, '2026-09-01', '2026-10-01', '2026-10-15') # closed long ago, on time
  end

  def teardown
    User.current = nil
  end

  def issue(name, status, created, closed, due)
    record = Issue.new(project: @project, tracker_id: 1, author: @admin, subject: "#{TAG}#{name}",
                       status: status, priority: IssuePriority.first, due_date: due)
    record.save!(validate: false)
    # `update_all`, not `update_columns`: the latter adds the record's own (stale) lock_version to the
    # WHERE clause after the callbacks bumped it, matches no row and answers false without a word.
    set(record, created_on: Time.utc(*created.split('-').map(&:to_i), 9), updated_on: NOW,
                closed_on: closed && Time.utc(*closed.split('-').map(&:to_i), 15),
                status_id: status.id, due_date: due, start_date: nil)
    record
  end

  def set(record, **columns)
    assert_equal 1, Issue.where(id: record.id).update_all(columns)
  end

  def scope_for(actor)
    Issue.visible(actor).where('issues.subject LIKE ?', "#{TAG}%")
  end

  # Renders `body` as the template, and returns the text, with HTML entities decoded so a URL
  # can be read back.
  def render(body, actor: @admin)
    template = Template.create!(project: @project, author: @admin, name: "opt-#{SecureRandom.hex(4)}",
                                content: body, source: 'issues', output: 'combined',
                                visibility: Template::VISIBILITY_PUBLIC)
    outcome = nil
    # The kernel checks a role-restricted custom field against `User.current` (its own
    # `custom_field_visible?`), so a request-time render has the actor ambient too. That read is
    # a finding about the kernel, reported rather than fixed here (it is G7 code); the examples
    # that depend on it set it as a web request does.
    User.current = actor
    travel_to(NOW) do
      outcome = ReportRun.new(template: template, actor: actor, scope: scope_for(actor),
                              guard: RedmineReporterDashboards::Render::BatchGuard.new)
                         .call(pdf: false)
    end
    User.current = nil
    assert_nil outcome.diagnostic, outcome.diagnostic&.message
    CGI.unescapeHTML(outcome.sections.first.body.strip)
  end

  # The issues a drill URL returns, as an actor sees them, restricted to this file's issues.
  def ids_of(url)
    query_string = url.split('?', 2).last
    params = ActiveSupport::HashWithIndifferentAccess.new(Rack::Utils.parse_nested_query(query_string))
    query = IssueQuery.new(project: @project, name: '_')
    query.build_from_params(params)
    User.current = @admin
    query.base_scope.where('issues.subject LIKE ?', "#{TAG}%").pluck(:subject).map { |s| s.delete_prefix(TAG) }.sort
  ensure
    User.current = nil
  end

  def names(*records)
    records.map { |r| r.subject.delete_prefix(TAG) }.sort
  end

  # --- F4: state ------------------------------------------------------------------------

  def test_state_open_counts_only_open_issues_per_status_and_links_them
    out = render('{% sql_aggregate group_by: status, state: open, drill: true, assign_to: s %}' \
                 '{% for b in s.buckets %}[{{ b.label }}:{{ b.count }}:{{ b.url }}]{% endfor %}[total {{ s.total }}]')

    assert_includes out, '[total 3]'
    assert_not_includes out, @closed_status.name
    urls = out.scan(/\[[^\]:]+:\d+:([^\]]+)\]/).flatten
    assert_equal [names(@a, @c), names(@b)].sort, urls.map { |u| ids_of(u) }.sort
  end

  def test_state_closed_counts_only_closed_issues
    out = render('{% sql_aggregate group_by: status, state: closed, assign_to: s %}[total {{ s.total }}]')
    assert_includes out, '[total 3]'
  end

  def test_state_puts_the_open_or_closed_operator_on_every_link_that_does_not_group_by_status
    out = render('{% sql_aggregate group_by: tracker, state: closed, drill: true, assign_to: s %}' \
                 '{% for b in s.buckets %}[{{ b.count }}|{{ b.url }}]{% endfor %}')
    url = out[/\|([^\]]+)\]/, 1]

    assert_match(/op%5Bstatus_id%5D=c/, url)
    assert_equal names(@d, @e, @f), ids_of(url)
  end

  def test_an_unknown_state_is_refused_and_nothing_is_counted
    out = render('{% sql_aggregate group_by: status, state: archived, assign_to: s %}[total {{ s.total }}][{{ s.buckets | size }}]')
    assert_equal '[total 0][0]', out
  end

  # --- F3: closed_within_days -------------------------------------------------------------

  def test_closed_within_days_keeps_every_open_issue_and_only_the_recent_closed_ones
    five = render('{% sql_aggregate group_by: open_closed, closed_within_days: 5, assign_to: s %}' \
                  '{% for b in s.buckets %}[{{ b.value }}:{{ b.count }}]{% endfor %}')
    three = render('{% sql_aggregate group_by: open_closed, closed_within_days: 3, assign_to: s %}' \
                   '{% for b in s.buckets %}[{{ b.value }}:{{ b.count }}]{% endfor %}')

    assert_equal '[open:3][closed:2]', five   # D (2 days ago) and E (4 days ago); F is out
    assert_equal '[open:3][closed:1]', three  # only D
  end

  def test_the_closed_window_is_a_utc_day_boundary_at_the_limit_and_one_past_it
    # NOW is 2026-12-12; E closed 2026-12-08 15:00. 4 days back the cutoff is 2026-12-08 00:00.
    at_the_limit = render('{% sql_aggregate group_by: open_closed, closed_within_days: 4, assign_to: s %}' \
                          '{% for b in s.buckets %}[{{ b.value }}:{{ b.count }}]{% endfor %}')
    one_past = render('{% sql_aggregate group_by: open_closed, closed_within_days: 3, assign_to: s %}' \
                      '{% for b in s.buckets %}[{{ b.value }}:{{ b.count }}]{% endfor %}')
    assert_includes at_the_limit, '[closed:2]'
    assert_includes one_past, '[closed:1]'
  end

  def test_the_closed_window_links_carry_the_same_restriction_and_return_the_counted_issues
    out = render('{% sql_aggregate group_by: open_closed, closed_within_days: 5, drill: true, assign_to: s %}' \
                 '{% for b in s.buckets %}[{{ b.value }}|{{ b.url }}]{% endfor %}')
    open_url = out[/\[open\|([^\]]+)\]/, 1]
    closed_url = out[/\[closed\|([^\]]+)\]/, 1]

    assert_equal names(@a, @b, @c), ids_of(open_url)
    assert_match(/op%5Bclosed_on%5D=%3E%3D/, closed_url)
    assert_equal names(@d, @e), ids_of(closed_url)
  end

  def test_a_window_over_a_grouping_that_spans_both_sides_has_no_links
    out = render('{% sql_aggregate group_by: tracker, closed_within_days: 5, drill: true, assign_to: s %}' \
                 '{% for b in s.buckets %}[{{ b.count }}|{{ b.url }}]{% endfor %}[base {{ s.base_url }}]')
    assert_includes out, '[5|]'
    assert_includes out, '[base ]'
  end

  def test_a_closed_window_that_is_not_a_whole_number_is_refused
    %w[0x 3.5 abc -2].each do |bad|
      out = render(%({% sql_aggregate group_by: status, closed_within_days: "#{bad}", assign_to: s %}[total {{ s.total }}]))
      assert_equal '[total 0]', out, "closed_within_days #{bad.inspect}"
    end
  end

  # --- F2: the time series --------------------------------------------------------------

  def test_the_created_and_closed_urls_return_exactly_the_issues_each_period_counted
    out = render('{% sql_aggregate period: month, periods: 6, drill: true, assign_to: s %}' \
                 '{% for l in s.labels %}{% assign i = forloop.index0 %}' \
                 '[{{ l }}|{{ s.created[i] }}|{{ s.created_urls[i] }}|{{ s.closed[i] }}|{{ s.closed_urls[i] }}]{% endfor %}')

    cells = out.scan(/\[([^|\]]+)\|(\d+)\|([^|\]]*)\|(\d+)\|([^|\]]*)\]/)
    assert_equal 6, cells.length
    cells.each do |label, created, created_url, closed, closed_url|
      assert_equal created.to_i, ids_of(created_url).length, "created #{label}"
      assert_equal closed.to_i, ids_of(closed_url).length, "closed #{label}"
    end
    by_label = cells.to_h { |label, _c, cu, _x, xu| [label, [cu, xu]] }
    assert_equal names(@a), ids_of(by_label['2026-12'].first)
    assert_equal names(@d, @e), ids_of(by_label['2026-12'].last)
  end

  def test_a_reopened_issue_is_not_linked_as_closed_in_its_old_closing_month
    set(@e, status_id: 1) # closed_on survives a reopen, so only the status tells
    out = render('{% sql_aggregate period: month, periods: 2, drill: true, assign_to: s %}' \
                 '{% for l in s.labels %}{% assign i = forloop.index0 %}[{{ l }}|{{ s.closed[i] }}|{{ s.closed_urls[i] }}]{% endfor %}')
    label, count, url = out.scan(/\[(2026-12)\|(\d+)\|([^\]]*)\]/).first
    assert_equal '2026-12', label
    assert_equal 1, count.to_i
    assert_equal names(@d), ids_of(url)
  end

  def test_with_a_state_the_series_urls_carry_it
    out = render('{% sql_aggregate period: month, periods: 2, state: open, drill: true, assign_to: s %}' \
                 '{% for l in s.labels %}{% assign i = forloop.index0 %}[{{ l }}|{{ s.created[i] }}|{{ s.created_urls[i] }}]{% endfor %}')
    label, count, url = out.scan(/\[(2026-12)\|(\d+)\|([^\]]*)\]/).first
    assert_equal 1, count.to_i
    assert_equal names(@a), ids_of(url)
  end

  def test_without_drill_the_series_has_no_urls
    out = render('{% sql_aggregate period: month, periods: 2, assign_to: s %}[{{ s.created_urls | size }}]')
    assert_equal '[0]', out
  end

  # --- F5 and F2: on_time ---------------------------------------------------------------

  def test_the_open_bucket_splits_into_past_due_and_not_yet_due
    out = render('{% sql_aggregate group_by: on_time, assign_to: s %}{% for b in s.buckets %}[{{ b.value }}:{{ b.count }}:{{ b.label }}]{% endfor %}')

    assert_includes out, '[open_past_due:1:Open, past due]'
    assert_includes out, '[open_not_due:2:Open, not yet due]' # B (due next year) and C (no due date)
    assert_not_includes out, '[open:'
    assert_includes out, '[on_time:2:' # E and F
    assert_includes out, '[late:1:'    # D
  end

  def test_the_open_split_follows_today_not_a_fixed_day
    set(@a, due_date: Date.new(2026, 12, 12)) # due TODAY is not yet past due
    out = render('{% sql_aggregate group_by: on_time, assign_to: s %}{% for b in s.buckets %}[{{ b.value }}:{{ b.count }}]{% endfor %}')
    assert_includes out, '[open_past_due:0]'
    assert_includes out, '[open_not_due:3]'
  end

  def test_a_due_date_cohort_leaves_out_the_no_due_date_series_and_other_cohorts_keep_it
    due = render('{% sql_aggregate group_by: period, split_by: on_time, date_field: due, period: month, periods: 12, assign_to: s %}' \
                 '[{{ s.series | join: "|" }}]')
    created = render('{% sql_aggregate group_by: period, split_by: on_time, date_field: created, period: month, periods: 12, assign_to: s %}' \
                     '[{{ s.series | join: "|" }}]')

    assert_not_includes due, 'No due date'
    assert_includes created, 'No due date'
  end

  def test_the_dropped_series_leaves_every_parallel_structure_aligned
    out = render('{% sql_aggregate group_by: period, split_by: on_time, date_field: due, period: month, periods: 12, assign_to: s %}' \
                 '[{{ s.series | size }}|{{ s.columns | size }}|{{ s.series_entries | size }}|{{ s.rows.first.counts | size }}|{{ s.matrix.first | size }}|{{ s.rows.first.cells | size }}]')
    sizes = out.scan(/\d+/).uniq
    assert_equal 1, sizes.length, out
  end

  def test_the_open_past_due_cell_links_to_exactly_its_issues
    out = render('{% sql_aggregate group_by: period, split_by: on_time, date_field: due, period: month, periods: 12, drill: true, assign_to: s %}' \
                 '{% for row in s.rows %}{% assign r = forloop.index0 %}{% for e in s.series_entries %}{% assign c = forloop.index0 %}' \
                 '[{{ row.label }}|{{ e.value }}|{{ row.counts[c] }}|{{ s.cell_urls[r][c] }}]{% endfor %}{% endfor %}')

    cell = out[/\[2026-12\|open_past_due\|(\d+)\|([^\]]*)\]/]
    assert cell, out
    count, url = cell.scan(/\|(\d+)\|([^\]]*)\]/).first
    assert_equal 1, count.to_i
    assert_equal names(@a), ids_of(url)
    # The other on_time cells compare two columns of one issue and stay unlinked.
    assert_match(/\[2026-12\|on_time\|\d+\|\]/, out)
    assert_match(/\[2026-12\|open_not_due\|\d+\|\]/, out)
  end

  # --- F6: series_empty_label -----------------------------------------------------------

  def test_the_series_empty_bucket_gets_its_own_label
    out = render('{% sql_aggregate group_by: category, split_by: assignee, empty_label: "No category", series_empty_label: "Unassigned", assign_to: s %}' \
                 '[{{ s.series | join: "|" }}][{% for r in s.rows %}{{ r.label }}:{{ r.cells["Unassigned"] }};{% endfor %}]')
    assert_includes out, 'Unassigned'
    assert_includes out, 'No category:6;'
    assert_not_includes out, '[No category]'
  end

  def test_without_series_empty_label_both_axes_use_empty_label_as_before
    out = render('{% sql_aggregate group_by: category, split_by: assignee, empty_label: "Nobody", assign_to: s %}' \
                 '[{{ s.series | join: "|" }}][{{ s.rows | map: "label" | join: "|" }}]')
    assert_equal '[Nobody][Nobody]', out
  end

  # --- F7: group_by_field ---------------------------------------------------------------

  def test_group_by_field_resolves_a_custom_field_name_to_its_id
    field = IssueCustomField.create!(name: 'RRD dept', field_format: 'list', possible_values: %w[Ops Dev],
                                     is_for_all: true, visible: true, is_filter: true, tracker_ids: [1, 2, 3])
    [[@a, 'Ops'], [@b, 'Ops'], [@d, 'Dev']].each do |record, value|
      CustomValue.create!(customized_type: 'Issue', customized_id: record.id, custom_field_id: field.id, value: value)
    end
    by_name = render('{% sql_aggregate group_by_field: "RRD dept", assign_to: s %}{% for b in s.buckets %}[{{ b.label }}:{{ b.count }}]{% endfor %}')
    by_id = render("{% sql_aggregate group_by: cf_#{field.id}, assign_to: s %}{% for b in s.buckets %}[{{ b.label }}:{{ b.count }}]{% endfor %}")
    short = render('{% sql_aggregate cf: "RRD dept", assign_to: s %}{% for b in s.buckets %}[{{ b.label }}:{{ b.count }}]{% endfor %}')

    assert_includes by_name, '[Ops:2]'
    assert_equal by_id, by_name
    assert_equal by_id, short
  end

  def test_an_unknown_or_hidden_field_name_is_the_existing_refusal
    IssueCustomField.create!(name: 'RRD managers only', field_format: 'list', possible_values: %w[x],
                             is_for_all: true, visible: false, role_ids: [1], tracker_ids: [1, 2, 3])
    template = '{% sql_aggregate group_by_field: "RRD managers only", assign_to: s %}[{{ s.buckets | size }}][{{ s.total }}]'

    assert_equal '[0][0]', render('{% sql_aggregate group_by_field: "No such field", assign_to: s %}[{{ s.buckets | size }}][{{ s.total }}]')
    assert_equal '[0][0]', render(template, actor: @developer)
  end

  # --- F8: version rollup rows as chart rows ------------------------------------------------

  def rollup_fixture
    return if @release_x

    @release_x = Version.create!(project: @project, name: 'RRD-F rel X', effective_date: Date.new(2026, 12, 22))
    @release_y = Version.create!(project: @project, name: 'RRD-F rel Y')
    @cost = IssueCustomField.create!(name: 'RRD-F cost', field_format: 'int', is_for_all: true, visible: false,
                                     role_ids: [1], tracker_ids: [1, 2, 3])
    set(@a, fixed_version_id: @release_x.id, start_date: Date.new(2026, 12, 2), done_ratio: 50)
    set(@b, fixed_version_id: @release_x.id, start_date: Date.new(2026, 12, 6), done_ratio: 0)
    set(@d, fixed_version_id: @release_y.id, start_date: nil, done_ratio: 100)
    CustomValue.create!(customized_type: 'Issue', customized_id: @a.id, custom_field_id: @cost.id, value: '40')
    CustomValue.create!(customized_type: 'Issue', customized_id: @b.id, custom_field_id: @cost.id, value: '2')
  end

  ROLLUP = '{% version_rollup cost_fields: "COST", assign_to: r %}' \
           '{% for row in r %}[{{ row.name }}|{{ row.url }}|{{ row.completed_percent }}|{{ row.elapsed_percent }}|{{ row.cost_COST }}]{% endfor %}'

  def rollup_template
    ROLLUP.gsub('COST', @cost.id.to_s)
  end

  def rollup_rows(actor: @admin)
    rollup_fixture
    out = render(rollup_template, actor: actor)
    out.scan(/\[([^|\]]*)\|([^|\]]*)\|([^|\]]*)\|([^|\]]*)\|([^\]]*)\]/).to_h { |name, *rest| [name, rest] }
  end

  def test_a_rollup_row_carries_the_flat_keys_a_chart_reads
    rows = rollup_rows
    url, completed, elapsed, cost = rows['RRD-F rel X']

    assert_equal "http://localhost:3000/projects/ecookbook/issues?set_filter=1&fixed_version_id=#{@release_x.id}&status_id=*", url
    assert_equal '25', completed # (A 50 + B 0) / 2, nothing closed
    assert_equal '50', elapsed   # 2026-12-02 .. 2026-12-22, today 2026-12-12: 10 of 20 days
    assert_equal '42.0', cost
  end

  def test_a_closed_only_version_is_complete_and_a_version_without_dates_has_no_elapsed_percent
    url, completed, elapsed, cost = rollup_rows['RRD-F rel Y']

    assert_match(/fixed_version_id=\d+&status_id=\*/, url)
    assert_equal '100', completed
    assert_equal '', elapsed # no start date, no due date
    assert_equal '0', cost.to_s.sub(/\A0\.0\z/, '0') # a field with a value elsewhere reads 0, not blank
  end

  def test_elapsed_percent_is_clamped_to_zero_and_one_hundred
    rollup_fixture
    @release_x.update_columns(effective_date: Date.new(2026, 12, 3)) # due long before today
    assert_equal '100', render(rollup_template).scan(/rel X\|[^|]*\|[^|]*\|(\d*)\|/).flatten.first
    @release_x.update_columns(effective_date: Date.new(2027, 12, 3))
    set(@a, start_date: Date.new(2026, 12, 20), done_ratio: 50)
    set(@b, start_date: Date.new(2026, 12, 21), done_ratio: 0) # start after today
    assert_equal '0', render(rollup_template).scan(/rel X\|[^|]*\|[^|]*\|(\d*)\|/).flatten.first
  end

  def test_the_cost_key_follows_the_visibility_of_the_cost_field
    seen = rollup_rows(actor: @manager)['RRD-F rel X']
    hidden = rollup_rows(actor: @developer)['RRD-F rel X']

    assert_equal '42.0', seen.last
    assert_equal '', hidden.last
    assert_equal seen.first, hidden.first # the link is the same for both: it only names the version
  end

  # --- F9: root_id, depth, parent_id on the issue drop --------------------------------------

  def tree_fixture
    return if @tree

    make = lambda do |name, parent: nil, private_issue: false|
      Issue.create!(project: @project, tracker_id: 1, author: @admin, subject: "#{TAG}#{name}",
                    status: IssueStatus.find(1), priority: IssuePriority.first, parent_issue_id: parent&.id,
                    is_private: private_issue)
    end
    @root = make.call('T0')
    @child = make.call('T1', parent: @root)
    @grand = make.call('T2', parent: @child)
    @other = make.call('T3', parent: @root)
    @tree = true
  end

  TREE = '{% for issue in issues %}[{{ issue.subject | remove: "RRD-F-" }}|{{ issue.root_id }}|{{ issue.depth }}|{{ issue.parent_id }}]{% endfor %}'

  def test_the_issue_drop_exposes_root_id_depth_and_parent_id
    tree_fixture
    out = render(TREE)

    assert_includes out, "[T0|#{@root.id}|0|]"
    assert_includes out, "[T1|#{@root.id}|1|#{@root.id}]"
    assert_includes out, "[T2|#{@root.id}|2|#{@child.id}]"
    assert_includes out, "[T3|#{@root.id}|1|#{@root.id}]"
    assert_includes out, "[A|#{@a.id}|0|]" # an issue without a parent is its own root
  end

  def test_a_hidden_ancestor_is_not_counted_in_the_depth
    tree_fixture
    @child.update_columns(is_private: true) # developer is not the author or assignee: cannot see it
    out = render(TREE, actor: @developer)

    # T0 counts, the private T1 does not, and its id is not printed either (parent_id is nil)
    assert_includes out, "[T2|#{@root.id}|1|]"
  end

  def test_a_hidden_root_and_parent_print_nil_for_root_id_and_parent_id
    tree_fixture
    Issue.where(id: @root.id).update_all(is_private: true)
    out = render(TREE, actor: @developer)

    assert_includes out, "[T1||0|]"  # root and parent are the private T0: neither id leaks, depth is 0
    assert_includes out, "[T2||1|#{@child.id}]" # parent T1 is visible, root T0 is not
    assert_includes render(TREE, actor: @admin), "[T1|#{@root.id}|1|#{@root.id}]"
  end

  def test_the_depth_costs_the_same_number_of_statements_for_one_issue_as_for_many
    tree_fixture
    one = statements { render(TREE.sub('in issues', 'in issues limit: 1')) }.length
    many = statements { render(TREE) }.length

    assert_operator many, :<=, one + 2, "#{one} statements for one issue, #{many} for #{Issue.where('subject LIKE ?', "#{TAG}%").count}"
  end

  def statements(&block)
    seen = []
    counter = lambda do |_name, _start, _finish, _id, payload|
      seen << payload[:sql] unless payload[:name] == 'SCHEMA' || payload[:cached]
    end
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    seen
  end

  # --- review round 2 --------------------------------------------------------------------

  # --- the actor's time zone (curator decision 2026-12-13) --------------------------------------
  #
  # Counts bucket a timestamp by the LOCAL day of the render actor, the way Redmine core groups a
  # timestamp column, and every link is plain dates read in the same zone. The expectations are
  # computed in Ruby (`in_time_zone`), an implementation independent of the SQL under test, and
  # every link is opened as an IssueQuery for that same actor.

  ZONES = [nil, 'Europe/Brussels', 'Pacific/Auckland'].freeze

  def as_zone(zone)
    @admin.pref.update!(time_zone: zone)
    @admin = User.find(@admin.id)
    yield
  ensure
    @admin.pref.update!(time_zone: nil)
    @admin = User.find(@admin.id)
  end

  def local_period(time, zone, period)
    local = time.in_time_zone(zone || 'UTC')
    period == :quarter ? "#{local.year}-Q#{((local.month - 1) / 3) + 1}" : local.strftime('%Y-%m')
  end

  # Issues at the instants where UTC and the zones disagree: end of Feb (month), end of March right
  # after Brussels starts DST (quarter), end of October right after it ends (DST back), and the
  # December edge.
  def edge_issues
    return @edge if @edge

    @edge = {
      'Z1' => Time.utc(2026, 2, 28, 23, 30), 'Z2' => Time.utc(2026, 3, 31, 22, 30),
      'Z3' => Time.utc(2026, 10, 31, 22, 30), 'Z4' => Time.utc(2026, 12, 1, 0, 30),
      'Z5' => Time.utc(2026, 11, 30, 23, 30)
    }
    @edge.each do |name, at|
      record = issue(name, IssueStatus.find(1), '2026-01-01', nil, nil)
      set(record, created_on: at)
    end
    @edge
  end

  def expected_by(period, zone)
    edge_issues
    Issue.where('subject LIKE ?', "#{TAG}%").pluck(:subject, :created_on).each_with_object(Hash.new { |h, k| h[k] = [] }) do |(subject, at), out|
      out[local_period(at, zone, period)] << subject.delete_prefix(TAG)
    end
  end

  def test_the_time_series_buckets_and_links_follow_the_actors_zone_across_month_and_dst_edges
    ZONES.each do |zone|
      as_zone(zone) do
        expected = expected_by(:month, zone)
        out = render('{% sql_aggregate period: month, periods: 12, drill: true, assign_to: s %}' \
                     '{% for l in s.labels %}{% assign i = forloop.index0 %}[{{ l }}|{{ s.created[i] }}|{{ s.created_urls[i] }}]{% endfor %}',
                     actor: @admin)
        cells = out.scan(/\[(\d{4}-\d{2})\|(\d+)\|([^\]]*)\]/)
        assert_equal 12, cells.length, "#{zone.inspect}: #{out[0, 200]}"
        cells.each do |label, count, url|
          assert_equal expected[label].length, count.to_i, "#{zone.inspect} #{label} count"
          next if count.to_i.zero?

          assert_equal expected[label].sort, ids_of(url), "#{zone.inspect} #{label} link"
        end
      end
    end
  end

  def test_the_period_dimension_buckets_a_month_and_a_quarter_in_the_actors_zone
    ZONES.each do |zone|
      as_zone(zone) do
        { month: 'period: month, periods: 12', quarter: 'period: quarter, periods: 4' }.each do |kind, params|
          expected = expected_by(kind, zone)
          out = render("{% sql_aggregate group_by: period, #{params}, drill: true, assign_to: s %}" \
                       '{% for b in s.buckets %}[{{ b.value }}|{{ b.count }}|{{ b.url }}]{% endfor %}', actor: @admin)
          cells = out.scan(/\[(\d{4}-[Q\d]+)\|(\d+)\|([^\]]*)\]/)
          assert_operator cells.length, :>, 0, "#{zone.inspect} #{kind}"
          cells.each do |label, count, url|
            assert_equal expected[label].length, count.to_i, "#{zone.inspect} #{kind} #{label} count"
            assert_equal expected[label].sort, ids_of(url), "#{zone.inspect} #{kind} #{label} link" unless count.to_i.zero?
          end
        end
      end
    end
  end

  def test_the_march_and_october_dst_edges_land_in_the_right_quarter_and_month_for_brussels
    as_zone('Europe/Brussels') do
      edge_issues
      quarters = expected_by(:quarter, 'Europe/Brussels')
      months = expected_by(:month, 'Europe/Brussels')

      assert_includes quarters['2026-Q2'], 'Z2' # 22:30 UTC on Mar 31 is 00:30 CEST on Apr 1 (+2, DST started Mar 29)
      assert_includes months['2026-10'], 'Z3'   # 22:30 UTC on Oct 31 is 23:30 CET (+1, DST ended Oct 25): still October
      assert_includes months['2026-03'], 'Z1'   # 23:30 UTC on Feb 28 is 00:30 on Mar 1 (+1)
    end
  end

  def test_the_closed_window_starts_at_local_midnight_and_its_link_returns_the_counted_issues
    set(@d, closed_on: Time.utc(2026, 12, 7, 10, 30)) # before 2026-12-08 00:00 Auckland (= 2026-12-07 11:00 UTC)
    set(@e, closed_on: Time.utc(2026, 12, 7, 11, 30)) # after it
    template = '{% sql_aggregate group_by: open_closed, closed_within_days: 5, drill: true, assign_to: s %}' \
               '{% for b in s.buckets %}[{{ b.value }}|{{ b.count }}|{{ b.url }}]{% endfor %}'
    { nil => %w[D E], 'Pacific/Auckland' => %w[E] }.each do |zone, expected|
      as_zone(zone) do
        out = render(template, actor: @admin)
        count, url = out.scan(/\[closed\|(\d+)\|([^\]]*)\]/).first
        assert_equal expected.length, count.to_i, "#{zone.inspect} count"
        assert_equal expected, ids_of(url), "#{zone.inspect} link"
      end
    end
  end

  def test_on_time_judges_the_day_a_closing_happened_in_the_actors_zone
    set(@d, closed_on: Time.utc(2026, 12, 9, 23, 30), due_date: Date.new(2026, 12, 9)) # on time in UTC, late for anyone east of it
    template = '{% sql_aggregate group_by: on_time, assign_to: s %}{% for b in s.buckets %}[{{ b.value }}:{{ b.count }}]{% endfor %}'
    as_zone(nil) { assert_match(/\[on_time:3\]\[late:0\]/, render(template, actor: @admin)) }
    %w[Europe/Brussels Pacific/Auckland].each do |zone|
      as_zone(zone) { assert_match(/\[on_time:2\]\[late:1\]/, render(template, actor: @admin), zone) }
    end
  end

  def test_the_zone_is_restored_whichever_way_the_block_leaves
    before = Time.zone
    zone = ActiveSupport::TimeZone['Pacific/Auckland']
    actor = Struct.new(:time_zone).new(zone)
    RedmineReporterDashboards::Aggregation::TemplateOptions.with_actor_zone(actor) { assert_equal 'Pacific/Auckland', Time.zone.name }
    assert_equal before, Time.zone
    assert_raises(RuntimeError) do
      RedmineReporterDashboards::Aggregation::TemplateOptions.with_actor_zone(actor) { raise 'boom' }
    end
    assert_equal before, Time.zone
  end

  def test_a_database_that_cannot_convert_counts_in_utc_and_says_so
    degraded = []
    diagnostics = Object.new
    diagnostics.define_singleton_method(:degrade) { |code, **data| degraded << [code, data] }
    actor = Struct.new(:time_zone).new(ActiveSupport::TimeZone['Pacific/Auckland'])
    kernel = SqlAggregation::QueryAggregator.singleton_class
    kernel.send(:alias_method, :__real_supported, :zone_conversion_supported?)
    kernel.send(:define_method, :zone_conversion_supported?) { false }
    begin
      RedmineReporterDashboards::Aggregation::TemplateOptions.with_actor_zone(actor, diagnostics) do
        assert_equal 'UTC', Time.zone.name
      end
    ensure
      kernel.send(:alias_method, :zone_conversion_supported?, :__real_supported)
      kernel.send(:remove_method, :__real_supported)
    end
    assert_equal [:aggregation_timezone_unsupported], degraded.map(&:first)
  end

  def saved_query(statuses)
    IssueQuery.create!(name: "RRD-F q#{SecureRandom.hex(3)}", project: @project, user: @admin,
                       visibility: IssueQuery::VISIBILITY_PUBLIC,
                       filters: { 'status_id' => { operator: '=', values: statuses.map(&:to_s) },
                                  'subject' => { operator: '~', values: [TAG] } })
  end

  def test_a_closed_link_is_intersected_with_the_saved_querys_statuses
    set(@f, status_id: 6) # Rejected, closed; D and E stay Closed (5)
    query = saved_query([5])
    out = render("{% sql_aggregate query_id: #{query.id}, period: month, periods: 3, drill: true, assign_to: s %}" \
                 '{% for l in s.labels %}{% assign i = forloop.index0 %}[{{ l }}|{{ s.closed[i] }}|{{ s.closed_urls[i] }}]{% endfor %}')
    _l, count, url = out.scan(/\[(2026-12)\|(\d+)\|([^\]]*)\]/).first

    assert_equal 2, count.to_i
    assert_match(/op%5Bstatus_id%5D=%3D/, url)
    assert_equal names(@d, @e), ids_of(url)
    # A query that allows only an OPEN status has no closed issues to link to.
    open_only = saved_query([1])
    out = render("{% sql_aggregate query_id: #{open_only.id}, period: month, periods: 3, drill: true, assign_to: s %}" \
                 '{% for l in s.labels %}{% assign i = forloop.index0 %}[{{ l }}|{{ s.closed_urls[i] }}]{% endfor %}')
    assert_match(/\[2026-12\|\]/, out)
  end

  def test_with_a_window_the_open_status_buckets_are_linked_and_the_closed_ones_carry_the_cutoff
    out = render('{% sql_aggregate group_by: status, closed_within_days: 5, drill: true, assign_to: s %}' \
                 '{% for b in s.buckets %}[{{ b.label }}|{{ b.count }}|{{ b.url }}]{% endfor %}')
    open_cell = out.scan(/\[(New|Assigned)\|(\d+)\|([^\]]*)\]/)

    assert_equal 2, open_cell.length
    assert(open_cell.all? { |_n, _c, url| !url.empty? && url !~ /closed_on/ }, out)
    closed_url = out[/\[Closed\|\d+\|([^\]]*)\]/, 1]
    assert_match(/closed_on/, closed_url)
    assert_equal names(@d, @e), ids_of(closed_url)
  end

  # --- round 3: Build C's open_closed / flags links against the saved query's status filter -----

  def test_an_open_closed_link_is_intersected_with_the_saved_querys_statuses_without_any_new_option
    set(@f, status_id: 6)
    query = saved_query([5])
    out = render("{% sql_aggregate query_id: #{query.id}, group_by: open_closed, drill: true, assign_to: s %}" \
                 '{% for b in s.buckets %}[{{ b.value }}|{{ b.count }}|{{ b.url }}]{% endfor %}')
    closed_url = out[/\[closed\|\d+\|([^\]]*)\]/, 1]

    assert_match(/op%5Bstatus_id%5D=%3D/, closed_url)
    assert_equal names(@d, @e), ids_of(closed_url)
    assert_match(/\[open\|0\|\]/, out) # the query allows no open status: nothing to link to
  end

  def test_the_closed_stage_of_flags_is_left_out_under_an_open_only_query
    query = saved_query([1])
    out = render("{% sql_aggregate query_id: #{query.id}, group_by: flags, drill: true, assign_to: s %}" \
                 '{% for st in s.stages %}[{{ st.key }}|{{ st.url }}]{% endfor %}')

    assert_match(/\[closed\|\]/, out)
    assert_match(/\[total\|http/, out)
  end

  # --- review of 61ded50: the UTC fallback ---------------------------------------------------

  def without_conversion
    kernel = SqlAggregation::QueryAggregator.singleton_class
    kernel.send(:alias_method, :__real_supported2, :zone_conversion_supported?)
    kernel.send(:define_method, :zone_conversion_supported?) { false }
    yield
  ensure
    kernel.send(:alias_method, :zone_conversion_supported?, :__real_supported2)
    kernel.send(:remove_method, :__real_supported2)
  end

  def test_under_the_utc_fallback_the_links_say_their_bounds_in_utc_and_return_the_counted_issues
    edge_issues
    as_zone('Pacific/Auckland') do
      without_conversion do
        expected = expected_by(:month, nil) # counted in UTC
        out = render('{% sql_aggregate period: month, periods: 12, drill: true, assign_to: s %}' \
                     '{% for l in s.labels %}{% assign i = forloop.index0 %}[{{ l }}|{{ s.created[i] }}|{{ s.created_urls[i] }}]{% endfor %}',
                     actor: @admin)
        cells = out.scan(/\[(\d{4}-\d{2})\|(\d+)\|([^\]]*)\]/)
        assert_equal 12, cells.length
        cells.each do |label, count, url|
          assert_equal expected[label].length, count.to_i, "#{label} count (UTC)"
          next if count.to_i.zero?

          assert_match(/T00:00:00Z|T00%3A00%3A00Z/, url, "#{label} link is in UTC")
          assert_equal expected[label].sort, ids_of(url), "#{label} link for an Auckland viewer"
        end
      end
    end
  end

  def test_the_window_link_is_a_utc_instant_under_the_fallback
    set(@d, closed_on: Time.utc(2026, 12, 7, 10, 30))
    set(@e, closed_on: Time.utc(2026, 12, 7, 11, 30))
    as_zone('Pacific/Auckland') do
      without_conversion do
        out = render('{% sql_aggregate group_by: open_closed, closed_within_days: 5, drill: true, assign_to: s %}' \
                     '{% for b in s.buckets %}[{{ b.value }}|{{ b.count }}|{{ b.url }}]{% endfor %}', actor: @admin)
        count, url = out.scan(/\[closed\|(\d+)\|([^\]]*)\]/).first
        assert_equal 2, count.to_i # counted in UTC: both closings are inside 2026-12-07 00:00 UTC
        assert_equal names(@d, @e), ids_of(url)
      end
    end
  end

  def test_a_partial_timezone_table_counts_in_utc_for_the_zone_it_cannot_convert
    templ = RedmineReporterDashboards::Aggregation::TemplateOptions
    seen = []
    real_pair = templ.method(:pair_convertible?)
    real_family = templ.method(:mysql_family?)
    kernel = SqlAggregation::QueryAggregator.singleton_class
    kernel.send(:alias_method, :__real_supported3, :zone_conversion_supported?)
    kernel.send(:define_method, :zone_conversion_supported?) { true }
    templ.define_singleton_method(:mysql_family?) { true }
    templ.define_singleton_method(:pair_convertible?) { |source, dest| seen << dest; dest == 'Europe/Brussels' }
    templ::PROBE_CACHE.clear
    degraded = []
    diagnostics = Object.new
    diagnostics.define_singleton_method(:degrade) { |code, **data| degraded << [code, data[:zone]] }
    brussels = Struct.new(:time_zone).new(ActiveSupport::TimeZone['Europe/Brussels'])
    auckland = Struct.new(:time_zone).new(ActiveSupport::TimeZone['Pacific/Auckland'])
    templ.with_actor_zone(brussels, diagnostics) { assert_equal 'Europe/Brussels', Time.zone.name }
    templ.with_actor_zone(auckland, diagnostics) { assert_equal 'UTC', Time.zone.name }
    templ.with_actor_zone(auckland, diagnostics) { assert_equal 'UTC', Time.zone.name } # cached: one probe per pair

    assert_equal [[:aggregation_timezone_unsupported, 'Pacific/Auckland']] * 2, degraded
    assert_equal %w[Europe/Brussels Pacific/Auckland], seen
  ensure
    templ.define_singleton_method(:mysql_family?, &real_family)
    templ.define_singleton_method(:pair_convertible?, &real_pair)
    kernel.send(:alias_method, :zone_conversion_supported?, :__real_supported3)
    kernel.send(:remove_method, :__real_supported3)
    templ::PROBE_CACHE.clear
  end
end
