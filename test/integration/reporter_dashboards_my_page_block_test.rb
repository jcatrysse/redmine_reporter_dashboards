# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# T-26a increment 3 — the my-page report widgets, rendered the way Redmine renders them.
#
# --- WHY THIS FILE EXISTS AT ALL ---
#
# This plugin ships `app/views/my/blocks/_report_by_{issues,spent_time}.erb`, and those
# paths are not an implementation detail: Redmine core DISCOVERS my-page blocks by globbing
# plugin view directories.
#
#     # redmine/lib/redmine/my_page.rb — THIS LINE is byte-identical on 5.1 and 7.0
#     Dir.glob("#{Redmine::Plugin.directory}/*/app/views/my/blocks/_*.{rhtml,erb}")
#
# The scoping matters: the FILE is not identical across that span (the line after the glob
# moved from `gsub(/^_/, '')` to `delete_prefix('_')`), and an earlier version of this
# comment claimed it was. The glob is the load-bearing half.
#
# So the mere PRESENCE of those files makes this plugin contribute two core my-page blocks
# on every install, with no line in `init.rb` anywhere. And core's
# `MyHelper#render_block_content` rescues **only** `ActionView::MissingTemplate`
# (`app/helpers/my_helper.rb:59`), so anything else propagates: not a broken widget but a
# **500 on `/my/page`** — the very page a user would need in order to remove the block.
# That is §Findings **E-39**, measured, and it is why these partials carry their own rescue.
#
# --- WHAT CHANGED, AND WHAT THIS FILE USED TO BE ---
#
# It used to be a file about a GUARD. The widget rendered one of redmine_reporter's report
# templates, so it named `IssueListReportTemplate` — undefined on a standalone install, and
# unloadable on Redmine 7.0 even where the plugin IS installed (its `enum` uses the keyword
# form Rails 8.0 removed). Every example here was about detecting that and degrading.
#
# None of that is reachable now: the widgets are this plugin's own. `WidgetReport` resolves
# through `Template.visible(actor)` and `Reporting::ReportRun` renders. The rescue stays —
# core's behaviour has not changed and an unknown defect in our own body would take the page
# down exactly the same way — but it is now a backstop rather than the subject.
#
# An integration test is the only level at which any of this is visible: nothing here is
# reachable from a controller test, because the block is discovered from the filesystem and
# rendered through core's helper, in core's view context, where THIS PLUGIN'S HELPERS DO NOT
# EXIST (`include_all_helpers = false`). That last point is the one a unit test cannot make.
class ReporterDashboardsMyPageBlockTest < Redmine::IntegrationTest
  include Redmine::I18n

  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :projects_trackers,
           :queries, :time_entries

  BLOCK = 'report_by_issues'
  TIME_BLOCK = 'report_by_spent_time'
  SETTINGS_PATH = '/reporter_dashboards/my_page/report_settings'

  Template = RedmineReporterDashboards::Template

  def setup
    @jsmith = User.find_by!(login: 'jsmith')
    @admin = User.find_by!(login: 'admin')
    @project = Project.find(1)
    # LOCALE IS PINNED, NOT INHERITED. The request locale comes from `User#language`,
    # sourced from Redmine's own BRANCH-VERSIONED `test/fixtures/users.yml`, so an
    # assertion on `l(...)` otherwise depends on what that fixture happens to say on
    # whichever Redmine is checked out — the inheritance §6 forbids.
    @jsmith.update_column(:language, 'en')
    # THE MODULE IS A PRECONDITION OF VISIBILITY, not decoration: `Template.visible` goes
    # through `Project.allowed_to_condition`, which requires the permission's module to be
    # enabled — so without this even an administrator resolves NOTHING and the failure
    # reads like a broken scope.
    @project.enable_module!(:reporter_dashboards_reports)
    Role.find(1).add_permission! :view_reporter_dashboards_reports
    User.current = nil
    log_user('jsmith', 'jsmith')
  end

  def teardown
    User.current = nil
  end

  # THE PREMISE, asserted rather than assumed. If core ever stops globbing plugin view
  # directories this whole file becomes moot, and it should say so out loud rather than keep
  # passing for a reason that has gone away.
  def test_core_discovers_both_partials_as_my_page_blocks
    assert Redmine::MyPage.blocks.key?(BLOCK),
           "core no longer registers this plugin's my/blocks partial — if that is " \
           'deliberate, this file and the guard it covers can go'
    assert_equal 'my/blocks/report_by_issues', Redmine::MyPage.blocks[BLOCK][:partial]
    assert Redmine::MyPage.blocks.key?(TIME_BLOCK),
           'the spent-time block is new in T-26a increment 3 and is registered by its path'
  end

  # ------------------------------------------------------------------ it renders

  # THE END-TO-END CASE, and the one nothing could assert while the render belonged to
  # another plugin: a configured my-page widget renders its report, in its own sandboxed
  # frame, on a Redmine with no base plugin installed at all.
  def test_a_configured_widget_renders_its_report_in_the_sandboxed_frame
    template = my_page_template(name: 'Across projects')
    configure_block(template)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} h3", /Across projects/
    frame = css_select("#block-#{BLOCK} iframe.reporter-report-frame--widget").first
    assert frame, 'the report must be rendered inside the opaque-origin frame'
    assert_equal 'allow-scripts', frame['sandbox'],
                 'allow-same-origin would let template JavaScript read the viewer session'
    assert_includes frame['srcdoc'], "ISSUES=#{Issue.visible(@jsmith).count}"
    assert_no_match(/translation missing/i, response.body)
    # UX decisions 2b/2c on my-page too: no border of its own, and a `font-src` for THIS
    # request's font directory only — the partial passes `request`, not a setting.
    assert_equal '0', frame['frameborder']
    assert_includes frame['srcdoc'], "font-src #{host_base}/reporter_dashboards/fonts/\""
  end

  def host_base
    "http://#{host}"
  end

  # T-43, §Findings M-4 — THE VIEW'S OWN COMMENT MUST NOT BE THE PAGE.
  #
  # `_report_by_issues.erb` opened a `<%#` header comment at line 1 and quoted an ERB tag at
  # line 29 as prose about the code below it. ERB closes a comment at the first `%>`, so the
  # remaining thirty lines became template text: they printed above the report on `/my/page`,
  # for every user who added the block, ending in a literal `%>`.
  #
  # `script/gates/erb_comment_integrity.sh` is the mechanical half and catches the SHAPE in
  # any view. This is the behavioural half and catches the OUTCOME on the one page the
  # defect reached — the two answer different questions and a regression needs both, because
  # a comment could also leak through a partial the gate has no reason to look at.
  #
  # Asserted on both blocks, and on the settings form as well as the configured widget: the
  # leaked text sat OUTSIDE the `if`, so an unconfigured widget printed it too.
  def test_no_view_comment_reaches_the_page
    template = my_page_template(name: 'Comment check')
    configure_block(template)

    get '/my/page'

    assert_response :success
    %w[report_by_issues report_by_spent_time].each do |block|
      refute_includes response.body, 'WHAT IS DIFFERENT FROM THE PROJECT DASHBOARD',
                      "#{block}: the view's header comment is being printed as page content"
    end
    refute_includes response.body, 'include_all_helpers = false'
    refute_includes response.body, 'the only writes in the'
    # The literal terminator the leak ended on, which is the part a reader actually noticed.
    refute_match(/^\s*%>\s*$/, response.body)
  end

  # THE SCOPE IS EVERY ISSUE THE VIEWER CAN SEE, because my-page has no project and this
  # widget names no saved query. Asserted against a SECOND project so a single-project
  # answer cannot pass: the count above would be the same either way with one project.
  def test_with_no_query_the_report_covers_every_project_the_viewer_can_see
    other = Project.find(5)
    other.enable_module!(:issue_tracking)
    assert Issue.visible(@jsmith).where(project_id: other.id).exists?,
           'precondition: jsmith must see issues outside project 1'
    configure_block(my_page_template(name: 'Everything'))

    get '/my/page'

    assert_response :success
    frame = css_select("#block-#{BLOCK} iframe").first
    assert_includes frame['srcdoc'], "ISSUES=#{Issue.visible(@jsmith).count}"
    assert_operator Issue.visible(@jsmith).count, :>,
                    Issue.visible(@jsmith).where(project_id: @project.id).count
  end

  # INV-9. The body reaches the page as `srcdoc` ATTRIBUTE data, so a template's own markup
  # can never become an element in MY PAGE's document, where it would run with the viewer's
  # session. Asserted on the rendered page, because that is the surface the claim is about.
  #
  # THIS USED TO ASSERT ZERO `script` ELEMENTS IN THE BLOCK, AND T-44 MADE THAT TOO BLUNT.
  # The block now carries one — `javascript_include_tag` for the frame's parent-side
  # measurement, which cannot go in `header_tags` from a my-page block because the partial
  # renders long after the head was emitted. The claim is unchanged; the proxy for it was
  # wrong, so the proxy is replaced by something sharper rather than relaxed:
  #
  #   * NO INLINE SCRIPT AT ALL in the block. That is the shape a template's own markup
  #     would take if it ever became an element, and it is now asserted directly rather
  #     than implied by a count.
  #   * Every script in the block is a `src` under this plugin's own asset path, so "the
  #     only scripts here are ours" is stated rather than left to the count.
  #   * The template's `<script>` still appears only inside the srcdoc ATTRIBUTE.
  # ESCAPE BY DEFAULT (2026-12-12), the My page block path. RED on a96e0a8.
  include EscapeByDefaultPayload

  def test_escape_by_default_in_the_my_page_block
    plant_escape_payload
    configure_block(my_page_template(name: 'Escape', content: EscapeByDefaultPayload::TEMPLATE))

    get '/my/page'

    assert_response :success
    frame = css_select("#block-#{BLOCK} iframe").first
    assert frame, 'the block must render its frame'
    assert_payload_is_text(frame['srcdoc'], 'My page')
  end

  # Round 4, point 8: without the plugin's stylesheet the frame had no `width: 100%` and was
  # the browser's default 300 px wide inside a full-width block. RED on d272706.
  def test_the_block_loads_the_stylesheet_that_sizes_the_frame
    configure_block(my_page_template)

    get '/my/page'

    assert_response :success
    assert css_select("#block-#{BLOCK} iframe.reporter-report-frame").any?
    links = css_select("#block-#{BLOCK} link[rel=stylesheet]").map { |node| node['href'] }
    assert(links.any? { |href| href.include?('redmine_reporter_dashboards') },
           "the block must load the plugin stylesheet, found #{links.inspect}")
  end

  def test_a_script_in_a_template_does_not_become_markup_in_my_page
    configure_block(my_page_template(content: '<script>alert(1)</script>'))

    get '/my/page'

    assert_response :success

    scripts = css_select("#block-#{BLOCK} script")
    assert_empty scripts.reject { |node| node['src'].present? },
                 'no inline script may appear in the block: that is the shape a template ' \
                 'body would take if it ever became an element'
    scripts.each do |node|
      # THE PATH DIFFERS BY REDMINE BRANCH, and the first version of this assertion pinned
      # 5.1's spelling and went red on the other three. Measured in CI: 5.1 serves the
      # mirrored file at `/plugin_assets/<plugin>/<name>.js`; 6.0, 6.1 and 7.0 serve it
      # through the asset pipeline as
      # `/assets/plugin_assets/<plugin>/<name>-<digest>.js`. Both are this plugin's own
      # asset and neither is a third-party host, which is what INV-9 is about — so the
      # anchor is on the OPTIONAL `/assets` prefix and on the plugin's own directory, and
      # the digest is allowed for.
      assert_match %r{\A(?:/assets)?/plugin_assets/redmine_reporter_dashboards/},
                   node['src'],
                   'the only scripts in this block are this plugin\'s own assets'
    end

    assert_includes css_select("#block-#{BLOCK} iframe").first['srcdoc'],
                    '<script>alert(1)</script>'
  end

  # ------------------------------------------------------------------ what it offers

  # THE GAP THIS CLOSES. The base plugin's my-page picker was `IssueListReportTemplate.all`
  # — every report template in the instance, offered to every user, because that model has
  # no visibility rule at all (verified against its source, 2026-08-12). Ours is
  # `Template.visible(actor)`: the role permission per project, plus the template's own
  # private/roles/public visibility. The precondition is asserted rather than trusted.
  def test_the_picker_offers_only_templates_the_viewer_may_see
    mine = my_page_template(name: 'Visible to me')
    hidden = Template.create!(project: @project, author: @admin, name: 'Private to admin',
                              content: '<p>x</p>', source: 'issues', output: 'combined',
                              visibility: Template::VISIBILITY_PRIVATE)
    assert_not Template.visible(@jsmith).exists?(hidden.id),
               'precondition: jsmith must not be able to see this template'
    put_block_on_my_page

    get '/my/page'

    assert_response :success
    options = css_select("#block-#{BLOCK} " \
                         "select[name=\"settings[#{BLOCK}][report_template_id]\"] option")
              .map(&:text)
    assert_equal ['', mine.name], options
  end

  # A template in a project this viewer is not a member of must not be offered — the same
  # rule, one level out from the private/public column.
  def test_a_template_in_an_unreachable_project_is_not_offered
    # PROJECT 6, MEASURED: jsmith is a member of 1, 2 and 5 in Redmine's own fixtures, so
    # the obvious "some other project" is one he can reach and this test would be vacuous.
    other = Project.find(6)
    other.enable_module!(:reporter_dashboards_reports)
    foreign = Template.create!(project: other, author: @admin, name: 'Other project',
                               content: '<p>x</p>', source: 'issues', output: 'combined',
                               visibility: Template::VISIBILITY_PUBLIC)
    assert_not @jsmith.member_of?(other), 'precondition: jsmith must not be a member here'
    assert_not Template.visible(@jsmith).exists?(foreign.id),
               'precondition: the template must be genuinely out of reach'
    put_block_on_my_page

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} option", text: 'Other project', count: 0
  end

  # A GLOBAL TEMPLATE IS OFFERED WITHOUT A PROJECT AT ALL, which is the case `project: nil`
  # exists for — it used to mean "global only" and now means "no project bound", and this is
  # the half that must keep working either way.
  def test_a_global_template_is_offered
    global = Template.create!(project: nil, author: @admin, name: 'Global report',
                              content: '<p>x</p>', source: 'issues', output: 'combined',
                              visibility: Template::VISIBILITY_PUBLIC)
    put_block_on_my_page

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} option", text: global.name, count: 1
  end

  # The dead end an author meets first: they add the widget, the dropdown is empty, and
  # nothing says why. The base plugin's settings partial did worse than that — its heading
  # was `queries.first.is_a?(IssueQuery)`, which RAISES on an empty picker, which on this
  # surface is a 500.
  def test_an_empty_picker_says_why_rather_than_offering_a_blank_form
    put_block_on_my_page

    get '/my/page'

    assert_response :success
    # Grey `em.info` since UX decision 3 (2026-12-12); was `p.nodata`.
    assert_select "#block-#{BLOCK} em.info",
                  text: I18n.t(:text_reporter_widget_no_templates)
    assert_select "#block-#{BLOCK} select", 0
    assert_no_match(/translation missing/i, response.body)
  end

  # ------------------------------------------------------------------ the spent-time block

  def test_the_spent_time_block_renders_for_an_actor_who_may_see_hours
    Role.find(1).add_permission! :view_time_entries
    template = my_page_template(name: 'Hours', source: 'time_entries',
                                content: '<p>HOURS={{ time_entries.size }}</p>')
    configure_block(template, block: TIME_BLOCK)

    get '/my/page'

    assert_response :success
    frame = css_select("#block-#{TIME_BLOCK} iframe.reporter-report-frame--widget").first
    assert frame, 'the spent-time report must render inside the opaque-origin frame'
    assert_includes frame['srcdoc'], "HOURS=#{TimeEntry.visible(@jsmith).count}"
  end

  # Jan, 2026-12-21: a configured spent-time block has the settings gear too, over its own
  # source: spent-time templates and queries, with the stored ones selected.
  def test_a_configured_spent_time_block_offers_the_options_gear_with_its_own_source
    Role.find(1).add_permission! :view_time_entries
    query = TimeEntryQuery.create!(name: 'All hours', user: @jsmith,
                                   visibility: Query::VISIBILITY_PRIVATE)
    issues_only = my_page_template(name: 'Issues only')
    template = my_page_template(name: 'Hours', source: 'time_entries')
    configure_block(template, block: TIME_BLOCK, query_id: query.id.to_s)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{TIME_BLOCK} .contextual a.icon-settings[title=?]", l(:label_options), count: 1
    assert_select "#block-#{TIME_BLOCK} h3 + ##{TIME_BLOCK}-options[style=?]:empty", 'display: none;'

    form = my_page_form(TIME_BLOCK)
    assert_select form, 'select[name=?]', "settings[#{TIME_BLOCK}][report_template_id]" do
      assert_select 'option[selected][value=?]', template.id.to_s
      assert_select 'option[value=?]', issues_only.id.to_s, 0
    end
    assert_select form, 'select[name=?] option[selected][value=?]', "settings[#{TIME_BLOCK}][query_id]",
                  query.id.to_s
    assert_select form, 'a', text: l(:button_cancel), count: 1
  end

  # The gear needs the plugin's script and its form the stylesheet, also when the report itself
  # could not be rendered: that is when its owner wants another template.
  def test_a_block_whose_report_fails_still_brings_what_the_gear_needs
    configure_block(my_page_template(content: '{% if %}'))

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} iframe", 0
    assert_select "#block-#{BLOCK} a.reporter-report-options[data-remote=true]", count: 1
    assert_select "#block-#{BLOCK} script[src*=redmine_reporter_dashboards]", count: 1
    assert_select "#block-#{BLOCK} link[rel=stylesheet][href*=redmine_reporter_dashboards]", count: 1
  end

  # ------------------------------------------------ the settings form, fetched on click

  # An unconfigured block shows its form at once, as core's own unconfigured query block does.
  def test_an_unconfigured_block_still_shows_its_form_on_the_page
    my_page_template
    put_block_on_my_page

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} select[name=?]", "settings[#{BLOCK}][report_template_id]", count: 1
    assert_select "#block-#{BLOCK} a.reporter-report-options", 0
  end

  def test_the_settings_form_is_refused_without_a_login
    configure_block(my_page_template(name: 'Secret name'))
    reset!

    get SETTINGS_PATH, params: { block: BLOCK }, xhr: true, as: :js

    assert_response :unauthorized
    assert_empty response.body.strip
  end

  # The user is the session's: a parameter naming somebody else changes nothing, and a block
  # that only another user has is not found.
  def test_the_settings_form_answers_for_the_current_users_own_blocks_only
    configure_block(my_page_template(name: 'Secret name'))
    assert_includes my_page_form.text, 'Secret name', 'precondition: the owner gets the form'
    reset!
    log_user('dlopper', 'foo')
    assert_not_includes User.find_by!(login: 'dlopper').pref.my_page_layout.values.flatten, BLOCK,
                        'precondition: dlopper has no report block'

    get SETTINGS_PATH, params: { block: BLOCK, user_id: @jsmith.id, id: @jsmith.id }, xhr: true, as: :js

    assert_response :not_found
    assert_no_settings_form
  end

  # Nothing but a report block on the page: a report block that is not there, core's own block
  # beside it, a made-up name and no name at all.
  def test_the_settings_form_answers_404_for_anything_but_a_report_block_on_the_page
    configure_block(my_page_template(name: 'Secret name'))
    @jsmith.pref.update!(my_page_layout: { 'left' => [BLOCK, 'issuesassignedtome'], 'right' => [] })

    assert_includes my_page_form.text, 'Secret name', 'precondition: the block itself has a form'
    [TIME_BLOCK, 'issuesassignedtome', "#{BLOCK}__1", "');alert(1)//", '', nil].each do |block|
      get SETTINGS_PATH, params: { block: block }.compact, xhr: true, as: :js

      assert_response :not_found, block.inspect
      assert_no_settings_form
    end
  end

  def test_the_settings_form_of_the_spent_time_block_needs_view_time_entries
    configure_block(my_page_template(name: 'Secret name', source: 'time_entries'), block: TIME_BLOCK)
    assert_includes my_page_form(TIME_BLOCK).text, 'Secret name', 'precondition: with the permission'
    Role.all.each { |role| role.remove_permission!(:view_time_entries) }

    get SETTINGS_PATH, params: { block: TIME_BLOCK }, xhr: true, as: :js

    assert_response :not_found
    assert_no_settings_form
  end

  # `:view_time_entries` IS ASKED GLOBALLY HERE, because my-page has no project to ask it
  # about. Refusing renders the placeholder rather than nothing, so the block keeps the
  # contextual controls that carry its own close button.
  def test_the_spent_time_block_is_refused_without_the_time_entries_permission
    # EVERY ROLE, and that is what "globally" means. Measured: five roles grant
    # `view_time_entries` in Redmine's fixtures, two of them BUILTIN (Non member,
    # Anonymous) — and a builtin role applies on every public project this actor is not a
    # member of. Removing it from Manager alone left `allowed_to?(global: true)` true and
    # the widget rendered, which is the version of this test that proves nothing.
    Role.all.each { |role| role.remove_permission! :view_time_entries }
    assert_not @jsmith.allowed_to?(:view_time_entries, nil, global: true),
               'precondition: the actor must not be able to see hours anywhere'
    configure_block(my_page_template(name: 'Hours', source: 'time_entries'),
                    block: TIME_BLOCK)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{TIME_BLOCK} iframe", 0
    assert_select "#block-#{TIME_BLOCK} p.nodata", 1
  end

  # §Findings S-14, ACROSS PROJECTS. The project-scoped notice answers `:none` for a nil
  # project, so used here it would tell a reader their role does not let them see spent time
  # "in this project" over a report drawing on several — a false sentence, which is worse
  # than the silence S-14 exists to remove.
  def test_an_own_only_role_is_told_the_report_mixes_its_own_hours_in
    role = Role.find(1)
    role.add_permission! :view_time_entries
    role.update_column(:time_entries_visibility, 'own')
    assert_equal :own,
                 RedmineReporterDashboards::Reporting::TimeEntryVisibility
                   .state_across_projects(@jsmith),
                 'precondition: the actor must be in the own-only state'
    configure_block(my_page_template(name: 'Hours', source: 'time_entries'),
                    block: TIME_BLOCK)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{TIME_BLOCK} p.warning",
                  text: I18n.t(:text_reporter_time_entries_own_only_across_projects)
  end

  # ...AND ONE WHO SEES ONLY THEIR OWN HOURS EVERYWHERE is not told that they are mixed.
  def test_an_actor_with_own_hours_everywhere_is_told_the_report_is_theirs
    Role.all.each { |role| role.update_column(:time_entries_visibility, 'own') }
    configure_block(my_page_template(name: 'Hours', source: 'time_entries'), block: TIME_BLOCK)
    sentences = {
      'en' => 'Your role shows you only your own spent time, so this report counts your hours only.',
      'nl' => 'Uw rol toont u alleen uw eigen gespendeerde tijd, dus dit rapport telt alleen uw uren.'
    }

    sentences.each do |language, sentence|
      @jsmith.update_column(:language, language)
      get '/my/page'

      assert_response :success
      assert_select "#block-#{TIME_BLOCK} p.warning", text: sentence, count: 1
    end
  end

  # WITHOUT ANY MEMBERSHIP, and Non member sees the hours of public projects: the report, a
  # global one, has rows, so nothing above it may call it empty.
  def test_somebody_without_a_membership_is_not_told_that_a_report_with_rows_is_empty
    Member.where(user_id: @jsmith.id).destroy_all
    template = my_page_template(name: 'Hours', source: 'time_entries')
    template.update!(project: nil)
    configure_block(template, block: TIME_BLOCK)
    Role.non_member.add_permission! :view_time_entries
    Role.non_member.update_column(:time_entries_visibility, 'all')
    rows = TimeEntry.visible(User.find(@jsmith.id)).count
    assert_operator rows, :>, 0, 'precondition: core shows rows'

    get '/my/page'

    assert_response :success
    assert_select "#block-#{TIME_BLOCK} h3", text: /\(#{rows}\)/
    assert_select "#block-#{TIME_BLOCK} p.warning", 0
  end

  # ------------------------------------------------------------------ it never 500s

  # THE REGRESSION THIS FILE WAS WRITTEN FOR. Core rescues only `ActionView::MissingTemplate`,
  # so any other exception from a block body is a 500 on `/my/page` — and the page that
  # 500s is the one carrying the block's own close button.
  #
  # The failure is injected at the MODULE the partial calls rather than at a database, for
  # the reason HANDOVER §1 records: a failed statement aborts the enclosing PostgreSQL
  # transaction, and transactional fixtures wrap the whole request in one — so every later
  # query in that request fails no matter what the rescue does, and the assertion would be
  # about the harness rather than about the code.
  def test_a_raising_widget_body_is_rescued_and_the_page_still_renders
    configure_block(my_page_template)
    subject = RedmineReporterDashboards::WidgetReport
    subject.stubs(:render_for_my_page).raises(RuntimeError, 'rrd probe failure')

    log = capturing_rails_log { get '/my/page' }

    assert_response :success
    # A real warning since UX decision 3 (2026-12-12); was `p.nodata`.
    assert_select "#block-#{BLOCK} p.warning",
                  text: I18n.t(:error_reporter_widget_render_failed)
    assert_includes log, 'rrd probe failure'
  end

  # Round 4, point 2: a block over the widget's 2 MB output limit says so in one sentence,
  # with what to do and a link to the report's own page, and keeps the correlation id. It
  # said only "This template could not be rendered". RED on d272706.
  OVER_THE_BLOCK_LIMIT = "{% capture pad %}{% for n in (1..100) %}0123456789{% endfor %}{% endcapture %}\n" \
                         '{% for n in (1..2500) %}{{ pad }}{% endfor %}'

  def test_a_block_over_the_output_limit_says_why_and_links_to_the_report_page
    template = my_page_template(name: 'Too big', content: OVER_THE_BLOCK_LIMIT)
    configure_block(template)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} p.warning.reporter-report-diagnostic" do
      assert_select 'p', text: /#{Regexp.escape(I18n.t(:text_reporter_failure_too_large_block, limit: '2'))}/
      assert_select 'a[href=?]', "/projects/#{@project.identifier}/reporter/templates/#{template.id}",
                    text: I18n.t(:label_reporter_open_report)
      assert_select 'code', text: /\A\h{8}-/
    end
    assert_select "#block-#{BLOCK}", text: /#{Regexp.escape(I18n.t(:label_reporter_report_failed_template))}/,
                                     count: 0
  end

  # Without the report permission in the template's project there is no page to send the
  # reader to, so the sentence is the one that does not mention it, and there is no link.
  def test_a_block_over_the_limit_without_a_report_page_only_says_to_narrow_the_query
    template = my_page_template(name: 'Too big', content: OVER_THE_BLOCK_LIMIT)
    configure_block(template)
    User.any_instance.stubs(:allowed_to?).returns(true)
    User.any_instance.stubs(:allowed_to?).with(:view_reporter_dashboards_reports, @project).returns(false)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} p.warning", text: /#{Regexp.escape(I18n.t(:text_reporter_failure_too_large, limit: '2'))}/
    assert_select "#block-#{BLOCK} p.warning a", count: 0
  end

  # The block's output limit is the administrator's (plugin settings, PDF tab). Lowered, the
  # sentence names the new limit; raised, the same 2.5 MB report renders.
  def test_a_lowered_block_limit_is_the_one_the_sentence_names
    template = my_page_template(name: 'Too big', content: OVER_THE_BLOCK_LIMIT.sub('2500', '1100'))
    configure_block(template)

    with_settings(plugin_redmine_reporter_dashboards: { 'widget_output_limit_mb' => '1' }) { get '/my/page' }

    assert_response :success
    assert_select "#block-#{BLOCK} p.warning",
                  text: /#{Regexp.escape(I18n.t(:text_reporter_failure_too_large_block, limit: '1'))}/
  end

  def test_a_raised_block_limit_renders_the_report
    template = my_page_template(name: 'Big enough', content: OVER_THE_BLOCK_LIMIT)
    configure_block(template)

    with_settings(plugin_redmine_reporter_dashboards: { 'widget_output_limit_mb' => '4' }) { get '/my/page' }

    assert_response :success
    assert_select "#block-#{BLOCK} iframe.reporter-report-frame"
    assert_select "#block-#{BLOCK} p.reporter-report-diagnostic", count: 0
  end

  # `ScriptError` IS NOT A `StandardError`, and a bare `rescue` would miss it. A class body
  # that fails to parse raises `SyntaxError` and a bad `require` raises `LoadError`; both
  # reach a view exactly as fatally as a `NameError`.
  def test_a_script_error_in_the_widget_body_is_rescued_too
    configure_block(my_page_template)
    RedmineReporterDashboards::WidgetReport.stubs(:render_for_my_page)
                                           .raises(NotImplementedError, 'rrd script error')

    get '/my/page'

    assert_response :success
    # A real warning since UX decision 3 (2026-12-12); was `p.nodata`.
    assert_select "#block-#{BLOCK} p.warning",
                  text: I18n.t(:error_reporter_widget_render_failed)
  end

  # A widget that renders as nothing loses its own contextual controls, and the user is left
  # with a block they can no longer remove. The placeholder keeps the box.
  def test_a_degraded_block_keeps_its_close_button_and_can_be_removed
    configure_block(my_page_template)
    RedmineReporterDashboards::WidgetReport.stubs(:render_for_my_page)
                                           .raises(RuntimeError, 'rrd probe failure')

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} .contextual a.icon-close[href*=?]", 'remove_block'

    post '/my/remove_block', params: { block: BLOCK }

    assert_not_includes @jsmith.reload.pref.my_page_layout.values.flatten, BLOCK
  end

  # ------------------------------------------------ T-52: a project on the my-page widget

  # THE SETTINGS FORM OFFERS IT. A picker nobody can reach is a setting that does not exist.
  def test_the_settings_form_offers_a_project
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    # A TEMPLATE, because the settings partial renders its empty state instead of the form
    # when the picker has nothing to offer — and then there is no project select to find.
    my_page_template
    put_block_on_my_page

    get '/my/page'

    assert_response :success
    assert_select "select[name=?]", "settings[#{BLOCK}][project_id]" do
      assert_select 'option', text: I18n.t(:label_reporter_widget_project_any)
      assert_select 'option', text: @project.name
    end
  end

  # A SUBPROJECT IS INDENTED UNDER ITS PARENT, which is `project_tree_options_for_select`'s
  # whole reason for being preferred over `options_from_collection_for_select`. Without it
  # the list is still in tree ORDER — the collection is `Project.sorted`, by `lft` — so a
  # child looks like a sibling and "Fase 1" reads as a project of its own rather than as a
  # phase of the project above it. Core uses this helper in every project picker it has.
  def test_the_project_picker_indents_a_subproject_under_its_parent
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    # PROJECT 5, MEASURED: jsmith is a member of 1, 2 and 5 in Redmine's own fixtures, and
    # 5 is a child of 1. Project 3 is also a descendant but he is not a member there, so the
    # picker would not offer it and this test would fail for the wrong reason.
    child = Project.find(5)
    assert_equal @project.id, child.parent_id, 'precondition: project 5 is a descendant'
    assert @jsmith.member_of?(child), 'precondition: jsmith must be a member here'
    child.enable_module!(:reporter_dashboards_reports)
    my_page_template
    put_block_on_my_page

    get '/my/page'

    assert_response :success
    options = css_select("select[name=\"settings[#{BLOCK}][project_id]\"] option")
    parent = options.detect { |node| node.text.strip == @project.name }
    nested = options.detect { |node| node.text.include?(child.name) }
    assert parent, 'the parent project must be offered'
    assert nested, 'the subproject must be offered'
    assert_not_equal child.name, nested.text.strip,
                     'a subproject must carry the tree prefix, not sit flush with its parent'
    assert_includes nested.text, '»'
  end

  # BUILD H3 — the my-page widget's frame carries Redmine's context menu URL and the page to
  # come back to, and the page carries core's own menu assets (`my/page.html.erb` renders
  # `context_menu`). RED on e83f926: no attribute.
  def test_the_widget_frame_carries_the_context_menu_url_and_the_way_back
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    configure_block(my_page_template)

    get '/my/page'

    assert_response :success
    frame = css_select("#block-#{BLOCK} iframe.reporter-report-frame--widget").first
    assert frame
    assert_equal '/issues/context_menu', frame['data-rrd-context-menu']
    assert_equal '/my/page', frame['data-rrd-back-url']
    assert_select 'script[src*="context_menu"]', minimum: 1
  end

  # THE STORED PROJECT COMES BACK SELECTED, which is what makes the picker a setting rather
  # than a one-way door. It also pins the key type: `settings[:project_id]` is read with a
  # symbol and core stores the hash from `params`, so a plain-String-keyed hash here would
  # silently preselect nothing and the owner would be told their choice had been forgotten.
  def test_the_stored_project_comes_back_selected
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    my_page_template
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => [BLOCK], 'right' => [] }
    # NO TEMPLATE, deliberately: the settings form is the block's unresolved branch, so a
    # resolving widget would render the report and there would be no select to look at.
    pref.my_page_settings = { BLOCK => { project_id: @project.id.to_s } }
    pref.save!

    get '/my/page'

    assert_response :success
    assert_select "select[name=?] option[selected=selected]",
                  "settings[#{BLOCK}][project_id]" do |selected|
      assert_equal 1, selected.size
      assert_equal @project.name, selected.first.text.strip
    end
  end

  # THE ROWS NARROW, END TO END. The unit test proves the module; this proves nothing
  # between the stored setting and the rendered page undoes it.
  def test_a_chosen_project_narrows_what_the_block_counts
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    template = my_page_template
    everywhere = Issue.visible(@jsmith).count
    here = Issue.visible(@jsmith).where(project_id: @project.id).count
    assert_operator everywhere, :>, here, 'precondition: jsmith sees issues outside project 1'

    configure_block(template, project_id: @project.id.to_s)
    get '/my/page'

    assert_response :success
    assert_include "ISSUES=#{here}", response.body
    assert_not_include "ISSUES=#{everywhere}", response.body
  end

  # FAILS CLOSED, AND SAYS SO. Not an error placeholder — nothing went wrong, the setting is
  # simply no longer usable — and emphatically not a silent fallback to every project.
  def test_a_block_whose_project_is_gone_says_so_and_renders_no_report
    Role.find(1).add_permission!(:view_reporter_dashboards_reports)
    template = my_page_template
    configure_block(template, project_id: @project.id.to_s)
    # A GLOBAL TEMPLATE, AND NOT DECORATION. Disabling the module below also takes the
    # project's own template out of `Template.visible`, and the settings partial renders
    # its empty state when the picker has nothing to offer — so without this the "way out"
    # asserted at the end of this test would be absent for a second, unrelated reason and
    # the assertion would be measuring the wrong thing.
    Template.create!(project: nil, author: @admin, name: 'Global report',
                     content: '<p>x</p>', source: 'issues', output: 'combined',
                     visibility: Template::VISIBILITY_PUBLIC)
    @project.disable_module!(:reporter_dashboards_reports)

    get '/my/page'

    assert_response :success
    assert_include ERB::Util.html_escape(I18n.t(:text_reporter_widget_project_unavailable)),
                   response.body
    assert_not_include 'ISSUES=', response.body
    assert_not_include I18n.t(:error_reporter_widget_render_failed), response.body
    # AND A WAY OUT, which is what makes this a state rather than a dead end. The notice's
    # own sentence tells the reader to choose another project in the settings, and core
    # gives a my-page block only Move and Delete — so the form has to be on the page or the
    # sentence is a lie. Measured by an independent review before this assertion existed.
    # The stored project stays chosen, without its name, so a save of something else does not
    # widen the report to every project.
    assert_select 'select[name=?] option[selected][value=?]', "settings[#{BLOCK}][project_id]",
                  @project.id.to_s, text: l(:text_reporter_stored_choice_hidden)
    # The same when the permission went after the page was loaded and the gear is clicked now.
    assert_select my_page_form, 'select[name=?] option[selected][value=?]',
                  "settings[#{BLOCK}][project_id]", @project.id.to_s,
                  text: l(:text_reporter_stored_choice_hidden)
  end

  private

  # A real logger, not a Mocha matcher with a side effect in it. Nothing in Mocha's contract
  # says a `with { }` block runs exactly once per call — it is also consulted when composing
  # failure messages — so counting lines inside one depends on an implementation detail of
  # the pinned version, and stubbing `warn` wholesale swallows unrelated warnings.
  def capturing_rails_log
    buffer = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(buffer)
    yield
    buffer.string
  ensure
    Rails.logger = original
  end

  def my_page_template(name: 'My page report', content: '<p>ISSUES={{ issues.size }}</p>',
                       source: 'issues')
    Template.create!(project: @project, author: @admin, name: name, content: content,
                     source: source, output: 'combined',
                     visibility: Template::VISIBILITY_PUBLIC)
  end

  def put_block_on_my_page(block: BLOCK)
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => [block], 'right' => [] }
    pref.save!
  end

  def configure_block(template, block: BLOCK, **extra)
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => [block], 'right' => [] }
    pref.my_page_settings = { block => { report_template_id: template.id }.merge(extra) }
    pref.save!
  end

  # Core's own 404: no form, no template name and nothing of what was asked for.
  def assert_no_settings_form
    ['Secret name', 'settings[', 'alert(1)'].each { |text| assert_not_include text, response.body }
  end

  # The form the gear of a My page block fetches, read back out of the
  # `escape_javascript`ed answer so it can be asserted as markup.
  def my_page_form(block = BLOCK)
    get '/reporter_dashboards/my_page/report_settings', params: { block: block }, xhr: true, as: :js
    assert_response :success
    raw = response.body[/\.html\('(.*)'\)\.show\(\);/m, 1]
    assert raw, "expected the form inside the JS answer, got #{response.body.truncate(300)}"
    Nokogiri::HTML5.fragment(raw.gsub(/\\(.)/m) { { 'n' => "\n" }.fetch(Regexp.last_match(1), Regexp.last_match(1)) })
  end
end
