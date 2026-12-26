# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build H2 (Jan, 2026-12-14) — extra lists on the surfaces: the template form, the editor
# preview, the My page block and the project dashboard block. Integration level because two
# of the four render in core's view context (`MyController`, with none of this plugin's
# helpers) and the settings forms are only reachable through real routes.
#
# Every example fails on e83f926: the form has no "Extra lists" section, the settings forms no
# fieldset, the blocks no gear and no notice, and `queries.<name>` renders nothing.
class ReporterDashboardsExtraListsFlowTest < Redmine::IntegrationTest
  include Redmine::I18n

  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :enumerations,
           :projects_trackers, :queries

  Template = RedmineReporterDashboards::Template
  BLOCK = 'report_by_issues'

  def setup
    @project = Project.find(1)
    @jsmith = User.find_by!(login: 'jsmith')
    @admin = User.find_by!(login: 'admin')
    @jsmith.update_column(:language, 'en')
    @project.enable_module!(:reporter_dashboards_reports)
    @project.enable_module!(:reporter_project_dashboards)
    role = Role.find(1)
    role.permissions = %w[view_issues view_reporter_dashboards_reports
                          add_reporter_dashboards_templates edit_reporter_dashboards_templates
                          edit_own_reporter_dashboards_templates view_reporter_project_page
                          manage_reporter_project_page]
    role.save!
    User.current = nil
    log_user('jsmith', 'jsmith')

    @lessons = issue_query('H2 lessons', [3, 1, 2])
    @risks = issue_query('H2 risks', [2])
    @with_lists = Template.create!(project: @project, author: @admin, name: 'With lists',
                                   source: 'issues', output: 'combined',
                                   visibility: Template::VISIBILITY_PUBLIC,
                                   content: 'L={% for i in queries.lessons %}{{ i.id }},{% endfor %}' \
                                            ' R={{ queries.risks.size }}',
                                   extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons' },
                                                 { 'name' => 'risks', 'label' => 'Open risks' }])
    @plain = Template.create!(project: @project, author: @admin, name: 'Plain', content: '<p>P</p>',
                              source: 'issues', output: 'combined',
                              visibility: Template::VISIBILITY_PUBLIC)
  end

  def teardown
    User.current = nil
  end

  # ------------------------------------------------------------------ the template form

  def test_the_form_section_is_collapsed_and_saves_the_lists
    get "/projects/#{@project.identifier}/reporter/templates/new"
    assert_response :success
    assert_select 'fieldset#reporter-extra-lists.collapsible.collapsed legend',
                  /Extra lists \(advanced\)/
    assert_select 'fieldset#reporter-extra-lists input[name=?]', 'template[extra_lists][4][name]'

    post "/projects/#{@project.identifier}/reporter/templates",
         params: { template: { name: 'New with lists', content: '{{ queries.a.size }}',
                               source: 'issues', output: 'combined', page_size: 'A4',
                               orientation: 'portrait',
                               extra_lists: { '0' => { name: 'a', label: 'First' },
                                              '1' => { name: '', label: '' } } } }

    created = Template.find_by!(name: 'New with lists')
    assert_equal [%w[a First]], created.extra_lists.map { |list| [list.name, list.label] }
  end

  def test_a_refused_list_reopens_the_section_with_the_error
    post "/projects/#{@project.identifier}/reporter/templates",
         params: { template: { name: 'Bad lists', content: 'x', source: 'issues',
                               output: 'combined', page_size: 'A4', orientation: 'portrait',
                               extra_lists: { '0' => { name: 'Bad Name', label: 'X' } } } }

    assert_response :unprocessable_entity
    assert_select '#errorExplanation', /invalid name/
    assert_select 'fieldset#reporter-extra-lists.collapsible:not(.collapsed)'
    assert_nil Template.find_by(name: 'Bad lists')
  end

  def test_the_editor_offers_preview_pickers_only_for_a_template_with_lists
    get "/projects/#{@project.identifier}/reporter/templates/#{@with_lists.id}/edit"
    # On their own line under the buttons, with their own label (Jan, 2026-12-14).
    assert_select 'p#reporter-preview-lists', text: /Preview with:/ do
      assert_select 'select[name=?]', 'preview_list_query_ids[lessons]'
    end
    assert_select 'select[name=?] option', 'preview_list_query_ids[risks]', minimum: 2

    get "/projects/#{@project.identifier}/reporter/templates/#{@plain.id}/edit"
    assert_select 'select[name^=preview_list_query_ids]', 0
    assert_select '#reporter-preview-lists', 0
  end

  def test_the_preview_fills_a_chosen_list_keeps_the_choice_and_names_the_unset_one
    post "/projects/#{@project.identifier}/reporter/templates/#{@with_lists.id}/preview",
         params: { _method: 'patch', preview_list_query_ids: { lessons: @lessons.id.to_s },
                   template: { name: 'With lists', content: @with_lists.content,
                               output: 'combined', orientation: 'portrait', page_size: 'A4' } }

    assert_response :success
    assert_select 'select[name=?] option[selected][value=?]', 'preview_list_query_ids[lessons]',
                  @lessons.id.to_s
    assert_include ERB::Util.html_escape("L=#{ordered(@lessons).join(',')}, R=0"), response.body
    assert_include ERB::Util.html_escape(
      l(:text_reporter_degradation_extra_list_unset, label: 'Open risks')
    ), response.body
  end

  # ------------------------------------------------------------------ My page

  def test_my_page_renders_both_lists_and_offers_the_options_gear
    configure_my_page(@with_lists, 'query_id_lessons' => @lessons.id.to_s,
                                   'query_id_risks' => @risks.id.to_s)

    get '/my/page'

    assert_response :success
    frame = css_select("#block-#{BLOCK} iframe").first
    assert_include "L=#{ordered(@lessons).join(',')}, R=1", frame['srcdoc']
    assert_select "#block-#{BLOCK} .contextual a.icon-settings"
    assert_select '.reporter-extra-list-unset', 0
    assert_select my_page_form, "fieldset[data-rrd-template-id='#{@with_lists.id}']:not([disabled])" do
      assert_select 'select[name=?] option[selected][value=?]',
                    "settings[#{BLOCK}][query_id_risks]", @risks.id.to_s
    end
  end

  def test_my_page_names_an_unconfigured_list
    configure_my_page(@with_lists, 'query_id_lessons' => @lessons.id.to_s)

    get '/my/page'

    assert_select "#block-#{BLOCK} p.warning.reporter-extra-list-unset",
                  text: l(:text_reporter_extra_list_choose, label: 'Open risks')
  end

  # A query that becomes invisible is the same state as an unset one: the list is empty and
  # the notice shows, and the id cannot be told apart from one that does not exist.
  def test_a_query_the_viewer_cannot_see_is_treated_as_unset
    hidden = issue_query('Private to admin', [1], user: @admin,
                                                  visibility: Query::VISIBILITY_PRIVATE)
    configure_my_page(@with_lists, 'query_id_lessons' => hidden.id.to_s,
                                   'query_id_risks' => @risks.id.to_s)

    get '/my/page'

    assert_select "#block-#{BLOCK} p.reporter-extra-list-unset",
                  text: l(:text_reporter_extra_list_choose, label: 'Lessons')
    assert_include 'L= R=1', css_select("#block-#{BLOCK} iframe").first['srcdoc']
  end

  # Jan, 2026-12-21: every configured block has the gear, not only one with extra lists. The
  # panel sits under the heading as in core's issues block and is empty until the gear fetches
  # the form, which holds the stored choices and enables no extra list.
  def test_my_page_offers_the_options_gear_for_a_template_without_lists
    configure_my_page(@plain, 'query_id' => @risks.id.to_s)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} .contextual a.icon-settings[title=?]", l(:label_options), count: 1
    assert_select "#block-#{BLOCK} .contextual a.icon-settings[data-remote=true][href=?]",
                  "/reporter_dashboards/my_page/report_settings?block=#{BLOCK}"
    assert_select "#block-#{BLOCK} h3 + ##{BLOCK}-options[style=?]:empty", 'display: none;'
    assert_select "#block-#{BLOCK} form", 0
    assert_select "#block-#{BLOCK} select", 0

    form = my_page_form
    assert_select form, 'select[name=?] option[selected][value=?]',
                  "settings[#{BLOCK}][report_template_id]", @plain.id.to_s
    assert_select form, 'select[name=?] option[selected][value=?]',
                  "settings[#{BLOCK}][query_id]", @risks.id.to_s
    assert_select form, 'a', text: l(:button_cancel), count: 1
    assert_select form, 'fieldset.reporter-extra-lists-settings:not([disabled])', 0
  end

  # A stored query the owner can no longer see stays chosen, without its name, so a save for
  # another reason does not clear it.
  def test_the_my_page_form_keeps_a_stored_choice_the_owner_cannot_see
    hidden = issue_query('Private to admin', [1], user: @admin,
                                                  visibility: Query::VISIBILITY_PRIVATE)
    configure_my_page(@with_lists, 'query_id' => hidden.id.to_s, 'proj_id_risks' => '999999')

    form = my_page_form

    assert_select form, 'select[name=?] option[selected][value=?]', "settings[#{BLOCK}][query_id]",
                  hidden.id.to_s, text: l(:text_reporter_stored_choice_hidden)
    assert_select form, 'select[name=?] option[selected][value=?]', "settings[#{BLOCK}][proj_id_risks]",
                  '999999', text: l(:text_reporter_stored_choice_hidden)
    assert_not_include 'Private to admin', response.body
  end

  # What a save through the gear posts: the block keeps its place, the new template shows, and
  # the list settings of the old one stay stored without any effect.
  def test_my_page_keeps_the_block_when_the_template_changes_to_one_without_lists
    configure_my_page(@with_lists, 'query_id_lessons' => '999999', 'proj_id_risks' => '999999')
    @jsmith.pref.update!(my_page_layout: { 'left' => ['news', BLOCK], 'right' => ['calendar'] })

    post '/my/page', params: { settings: { BLOCK => { report_template_id: @plain.id.to_s,
                                                      query_id: @risks.id.to_s } } }, xhr: true

    assert_response :success
    get '/my/page'
    assert_select "#block-#{BLOCK} h3", text: /Plain.*H2 risks.*\(1\)/m
    assert_select "#block-#{BLOCK} .contextual a.icon-settings"
    assert_select "#block-#{BLOCK} p.warning", 0
    assert_equal({ 'left' => ['news', BLOCK], 'right' => ['calendar'] },
                 User.find(@jsmith.id).pref.my_page_layout)
  end

  # A row saved with string keys renders, so its form has to show the same choice.
  def test_the_my_page_form_reads_string_keys_too
    configure_my_page(@plain)
    @jsmith.pref.update!(my_page_settings: { BLOCK => { 'report_template_id' => @plain.id.to_s,
                                                        'query_id' => @risks.id.to_s } })

    form = my_page_form

    assert_select form, 'option[selected][value=?]', @plain.id.to_s
    assert_select form, 'option[selected][value=?]', @risks.id.to_s
  end

  # An unconfigured block: the settings form draws one fieldset per offered template that
  # declares lists, and only the stored template's is enabled.
  def test_the_settings_form_enables_only_the_stored_templates_fieldset
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => [BLOCK], 'right' => [] }
    pref.my_page_settings = {}
    pref.save!

    get '/my/page'

    assert_select "fieldset.reporter-extra-lists-settings[data-rrd-template-id='#{@with_lists.id}'][disabled][hidden]"
    assert_select "fieldset.reporter-extra-lists-settings[data-rrd-template-id='#{@plain.id}']", 0
  end

  # ------------------------------------------------------------------ project dashboard

  def test_the_project_block_renders_the_lists_and_its_settings_preselect_the_stored_choice
    tab = ReporterProjectTab.create!(project: @project, title: 'H2',
                                     layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @with_lists.id,
                                                            'query_id_lessons' => @lessons.id } })

    get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }

    assert_response :success
    assert_select "#reporter-block-#{BLOCK} .contextual a.reporter-report-options"
    assert_select "#reporter-block-#{BLOCK} p.reporter-extra-list-unset",
                  text: l(:text_reporter_extra_list_choose, label: 'Open risks')

    get "/projects/#{@project.identifier}/reporter/report_settings",
        params: { tab: tab.id, block: BLOCK }, xhr: true, as: :js

    assert_response :success
    body = response.body
    assert_match(/option selected=\\"selected\\" value=\\"#{@with_lists.id}\\"/, body,
                 'the stored template must be preselected, or Save would clear it')
    assert_match(/option selected=\\"selected\\" value=\\"#{@lessons.id}\\"/, body)
    assert_include "settings[#{BLOCK}][query_id_risks]", body
  end

  def test_the_project_block_saves_a_list_query
    tab = ReporterProjectTab.create!(project: @project, title: 'H2', layout: [[BLOCK]])

    patch "/projects/#{@project.identifier}/reporter",
          params: { tab: tab.id,
                    settings: { BLOCK => { report_template_id: @with_lists.id.to_s,
                                           query_id_lessons: @lessons.id.to_s } } },
          xhr: true

    stored = tab.reload.block_settings(BLOCK)
    assert_equal @lessons.id, stored['query_id_lessons'] || stored[:query_id_lessons]
  end

  # Jan, 2026-12-21, as on My page: the gear, its panel under the heading, and the same form as
  # an unconfigured block with the stored choices in it. This test asserted the absence of the
  # gear until then.
  def test_the_project_block_offers_the_options_gear_for_a_template_without_lists
    tab = ReporterProjectTab.create!(project: @project, title: 'H2', layout: [["#{BLOCK}__1"]])
    tab.update_block_settings("#{BLOCK}__1", 'report_template_id' => @plain.id, 'query_id' => @risks.id)
    tab.save!

    get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }

    assert_response :success
    assert_select "#reporter-block-#{BLOCK}__1 .contextual a.icon-settings[data-remote=true][title=?]",
                  l(:label_options), count: 1
    assert_select "#reporter-block-#{BLOCK}__1 h3 + ##{BLOCK}__1-settings", 1

    get css_select("#reporter-block-#{BLOCK}__1 a.icon-settings").first['href'], xhr: true, as: :js

    assert_response :success
    assert_match(/option selected=\\"selected\\" value=\\"#{@plain.id}\\"/, response.body)
    assert_match(/option selected=\\"selected\\" value=\\"#{@risks.id}\\"/, response.body)
    assert_include ">#{l(:button_cancel)}<", response.body
  end

  # The list settings of the old template stay stored: they do nothing under a template
  # without lists or with other list names, and are there again when the template comes back.
  def test_the_project_block_keeps_its_place_and_old_list_settings_do_nothing_after_a_change
    other = Template.create!(project: @project, author: @admin, name: 'Other lists',
                             source: 'issues', output: 'combined',
                             visibility: Template::VISIBILITY_PUBLIC,
                             content: 'T={{ queries.todo.size }} L={{ queries.lessons.size }}|',
                             extra_lists: [{ 'name' => 'todo', 'label' => 'To do' }])
    tab = ReporterProjectTab.create!(project: @project, title: 'H2', layout: [['news', BLOCK], ['calendar']])
    tab.update_block_settings(BLOCK, 'report_template_id' => @with_lists.id,
                                     'query_id_lessons' => @lessons.id, 'query_id_risks' => 999_999,
                                     'proj_id_risks' => 999_999)
    tab.save!

    save_block(tab, report_template_id: @plain.id.to_s, query_id: '')
    assert_select "#reporter-block-#{BLOCK} h3", text: /Plain/
    assert_select "#reporter-block-#{BLOCK} .contextual a.icon-settings"
    assert_select "#reporter-block-#{BLOCK} p.warning", 0

    save_block(tab, report_template_id: other.id.to_s, query_id: '', query_id_todo: @risks.id.to_s)
    assert_include 'T=1 L=|', css_select("#reporter-block-#{BLOCK} iframe").first['srcdoc']
    assert_select "#reporter-block-#{BLOCK} p.warning", 0

    assert_equal [['news', BLOCK], ['calendar']], tab.reload.block_rows
    assert_equal @lessons.id, tab.block_settings(BLOCK)[:query_id_lessons]
  end

  # m5 — a reader who cannot open the block's settings is not told to go there.
  def test_a_reader_without_the_manage_permission_gets_the_non_actionable_sentence
    role = Role.find(1)
    role.remove_permission!(:manage_reporter_project_page)
    tab = ReporterProjectTab.create!(project: @project, title: 'H2', layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @with_lists.id } })

    get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }

    assert_response :success
    assert_select "#reporter-block-#{BLOCK} p.reporter-extra-list-unset",
                  text: l(:text_reporter_degradation_extra_list_unset, label: 'Lessons')
    assert_select "#reporter-block-#{BLOCK} a.icon-settings", 0
    assert_select "##{BLOCK}-settings", 0
  end

  # ------------------------------------------------------------------ optional lists (2026-12-18)

  # Fails on 8c3e4a4: the form has no Optional column, and the flag is not permitted.
  def test_the_form_offers_and_saves_the_optional_flag
    get "/projects/#{@project.identifier}/reporter/templates/new"
    assert_select 'fieldset#reporter-extra-lists th', text: 'Optional'
    assert_select 'fieldset#reporter-extra-lists input[type=checkbox][name=?][value="1"]',
                  'template[extra_lists][4][optional]'

    post "/projects/#{@project.identifier}/reporter/templates",
         params: { template: { name: 'Optional lists', content: '{{ queries.a.size }}{{ queries.b.size }}',
                               source: 'issues', output: 'combined', page_size: 'A4',
                               orientation: 'portrait',
                               extra_lists: { '0' => { name: 'a', label: 'First' },
                                              '1' => { name: 'b', label: 'Second', optional: '1' } } } }

    created = Template.find_by!(name: 'Optional lists')
    assert_equal [['a', false], ['b', true]],
                 created.extra_lists.map { |list| [list.name, list.optional == true] }

    get "/projects/#{@project.identifier}/reporter/templates/#{created.id}/edit"
    assert_select 'input[type=checkbox][name=?][checked]', 'template[extra_lists][1][optional]'
    assert_select 'input[type=checkbox][name=?][checked]', 'template[extra_lists][0][optional]', 0
  end

  # Fails on 8c3e4a4: both unset lists are named above the block.
  def test_an_unset_optional_list_gets_no_notice_on_my_page_and_a_required_one_does
    @with_lists.update!(extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons' },
                                      { 'name' => 'risks', 'label' => 'Open risks', 'optional' => true }])
    configure_my_page(@with_lists)

    get '/my/page'

    assert_response :success
    assert_select "#block-#{BLOCK} p.reporter-extra-list-unset", count: 1
    assert_select "#block-#{BLOCK} p.reporter-extra-list-unset", count: 1,
                  text: l(:text_reporter_extra_list_choose, label: 'Lessons')
    assert_include 'R=0', css_select("#block-#{BLOCK} iframe").first['srcdoc']
    assert_select my_page_form, "fieldset[data-rrd-template-id='#{@with_lists.id}'] em.info",
                  count: 1, text: l(:text_reporter_extra_list_may_be_empty)
  end

  # Fails on 8c3e4a4: the optional list is named, to a manager and to a reader alike.
  def test_an_unset_optional_list_gets_no_notice_on_a_project_dashboard
    @with_lists.update!(extra_lists: [{ 'name' => 'lessons', 'label' => 'Lessons', 'optional' => true },
                                      { 'name' => 'risks', 'label' => 'Open risks', 'optional' => true }])
    tab = ReporterProjectTab.create!(project: @project, title: 'Opt', layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @with_lists.id } })

    get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }

    assert_response :success
    assert_select "#reporter-block-#{BLOCK} iframe"
    assert_select "#reporter-block-#{BLOCK} p.reporter-extra-list-unset", 0
  end

  # m4 — the preview offers what a block in this project could offer: not another project's
  # queries.
  def test_the_preview_pickers_offer_this_projects_and_global_queries_only
    elsewhere = IssueQuery.new(name: 'Elsewhere', project: Project.find(2), user: @admin,
                               visibility: Query::VISIBILITY_PUBLIC)
    elsewhere.filters = {}
    elsewhere.add_filter('status_id', '*', [''])
    elsewhere.save!

    get "/projects/#{@project.identifier}/reporter/templates/#{@with_lists.id}/edit"

    assert_select 'select[name=?] option[value=?]', 'preview_list_query_ids[lessons]',
                  @lessons.id.to_s
    assert_select 'select[name=?] option[value=?]', 'preview_list_query_ids[lessons]',
                  elsewhere.id.to_s, 0
  end

  # ------------------------------------------------- Build AZ: one picker, a project per list

  # My page offers every query the owner can see, grouped "For all projects" first, the
  # owner's own private ones included; each list gets a project picker defaulting to the
  # block's, hidden for a query that brings its own project, which the note then names.
  def test_my_page_groups_the_queries_and_offers_a_project_per_list
    mine = issue_query('Mine', [1], user: @jsmith, visibility: Query::VISIBILITY_PRIVATE)
    global = issue_query('Everywhere', [1], project: nil)
    configure_my_page(@with_lists, 'query_id_lessons' => @lessons.id.to_s,
                                   'query_id_risks' => global.id.to_s,
                                   'proj_id_risks' => @project.id.to_s)

    assert_select my_page_form, "fieldset[data-rrd-template-id='#{@with_lists.id}']" do
      assert_select "select[name=?] > optgroup:first-of-type[label=?] option[value=?]",
                    "settings[#{BLOCK}][query_id_lessons]", 'For all projects', global.id.to_s
      assert_select "select[name=?] optgroup[label=?] option[value=?]",
                    "settings[#{BLOCK}][query_id_lessons]", @project.name, mine.id.to_s
      assert_select 'label.rrd-list-project[hidden] select[name=?]', "settings[#{BLOCK}][proj_id_lessons]"
      assert_select 'em.info.rrd-query-project:not([style])',
                    text: l(:text_reporter_query_project, project: @project.name)
      assert_select 'em.info.rrd-query-project[style=?]', 'display: none', text: ''
      assert_select 'label.rrd-list-project:not([hidden]) select[name=?]', "settings[#{BLOCK}][proj_id_risks]" do
        assert_select 'option:first-child', text: l(:label_reporter_list_project_block)
        assert_select 'option[selected][value=?]', @project.id.to_s
      end
    end
  end

  # The project dashboard offers queries of other projects too, never a private one (it is
  # shared), and marks a "roles" query in core's words with a note under the pickers.
  def test_the_project_block_offers_other_projects_queries_but_no_private_ones
    elsewhere = issue_query('Elsewhere', [4], project: Project.find(2))
    mine = issue_query('Mine', [1], user: @jsmith, visibility: Query::VISIBILITY_PRIVATE)
    issue_query('Managers', [1], visibility: Query::VISIBILITY_ROLES)
    tab = ReporterProjectTab.create!(project: @project, title: 'AZ', layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @with_lists.id,
                                                            'query_id_lessons' => elsewhere.id } })

    get "/projects/#{@project.identifier}/reporter/report_settings",
        params: { tab: tab.id, block: BLOCK }, xhr: true, as: :js

    assert_response :success
    body = response.body
    assert_match(/option selected=\\"selected\\" value=\\"#{elsewhere.id}\\"/, body)
    assert_match(/optgroup label=\\"#{Project.find(2).name}\\"/, body)
    # Within the query selects only: a template option elsewhere in the form can carry the
    # same id as the private query.
    query_selects = body.scan(%r{<select[^>]*data-rrd-query-select[^>]*>.*?<\\/select>}m)
    assert_equal 3, query_selects.size, 'the block query and the two extra lists'
    query_selects.each do |select|
      assert_no_match(/value=\\"#{mine.id}\\"/, select)
      assert_not_include '>Mine<', select
    end
    assert_include "Managers (#{l(:label_visibility_roles)})", body
    assert_include ERB::Util.html_escape(l(:text_reporter_roles_queries_note, roles: l(:label_visibility_roles))), body
    assert_include "settings[#{BLOCK}][proj_id_risks]", body
  end

  # A manager may not see every query or project a colleague chose. The form keeps those
  # choices, without a name, so a save for another reason does not clear them for everybody.
  def test_the_project_form_keeps_a_stored_choice_the_manager_cannot_see
    # jsmith is not in the "Developer" role, and project 5 is private.
    hidden = issue_query('Developers only', [1], visibility: Query::VISIBILITY_ROLES)
    hidden.update!(role_ids: [2])
    assert_not hidden.reload.visible?(@jsmith), 'fixture precondition'
    global = issue_query('Everywhere', [1], project: nil)
    secret = Project.generate!(name: 'Secret dock', is_public: false)
    tab = ReporterProjectTab.create!(project: @project, title: 'AZ', layout: [[BLOCK]],
                                     settings: { BLOCK => { 'report_template_id' => @with_lists.id,
                                                            'query_id' => hidden.id,
                                                            'query_id_lessons' => hidden.id,
                                                            'query_id_risks' => global.id,
                                                            'proj_id_risks' => secret.id } })

    get "/projects/#{@project.identifier}/reporter/report_settings",
        params: { tab: tab.id, block: BLOCK }, xhr: true, as: :js

    assert_response :success
    form = response.body[/\.html\('(.*)'\)\.show/m, 1].gsub('\n', "\n").gsub(/\\(.)/, '\1')
    form = Nokogiri::HTML.fragment(form)
    kept = lambda do |key|
      form.css("select[name='settings[#{BLOCK}][#{key}]'] option[selected]").map { |option| [option['value'], option.text] }
    end
    text = l(:text_reporter_stored_choice_hidden)
    assert_equal [[hidden.id.to_s, text]], kept.call('query_id')
    assert_equal [[hidden.id.to_s, text]], kept.call('query_id_lessons')
    assert_equal [[secret.id.to_s, text]], kept.call('proj_id_risks')
    assert_not_include 'Developers only', response.body
    assert_not_include 'Secret dock', response.body
  end

  def test_the_project_block_saves_a_list_project
    tab = ReporterProjectTab.create!(project: @project, title: 'AZ', layout: [[BLOCK]])

    patch "/projects/#{@project.identifier}/reporter",
          params: { tab: tab.id,
                    settings: { BLOCK => { report_template_id: @with_lists.id.to_s,
                                           query_id_lessons: @lessons.id.to_s,
                                           proj_id_lessons: '3' } } },
          xhr: true

    stored = tab.reload.block_settings(BLOCK)
    assert_equal 3, stored['proj_id_lessons'] || stored[:proj_id_lessons]
  end

  private

  # Saves the block's settings as its form does and opens the dashboard again.
  def save_block(tab, settings)
    patch "/projects/#{@project.identifier}/reporter",
          params: { tab: tab.id, settings: { BLOCK => settings } }, xhr: true
    assert_response :success
    get "/projects/#{@project.identifier}/reporter", params: { tab: tab.id }
    assert_response :success
  end

  def issue_query(name, ids, user: @admin, visibility: Query::VISIBILITY_PUBLIC, project: @project)
    query = IssueQuery.new(name: name, project: project, user: user, visibility: visibility)
    query.role_ids = [1] if visibility == Query::VISIBILITY_ROLES
    query.filters = {}
    query.add_filter('status_id', '*', [''])
    query.add_filter('issue_id', '=', [ids.join(',')])
    query.sort_criteria = [%w[id asc]]
    query.save!
    query
  end

  # The rows the query lists for jsmith, in the query's own order.
  def ordered(query)
    ids = query.filters['issue_id'][:values].first.split(',').map(&:to_i)
    ids.select { |id| Issue.visible(@jsmith).exists?(id: id) }.sort
  end

  def configure_my_page(template, extra = {})
    pref = @jsmith.pref
    pref.my_page_layout = { 'left' => [BLOCK], 'right' => [] }
    # Symbol keys, as core's `UserPreference#update_block_settings` stores them.
    pref.my_page_settings = { BLOCK => { 'report_template_id' => template.id.to_s }.merge(extra).symbolize_keys }
    pref.save!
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
