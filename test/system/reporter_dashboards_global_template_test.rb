# frozen_string_literal: true

require File.expand_path('../system_test_case', __dir__)

# UX-05 — the project picker under a global template's editor is the PREVIEW's data source and
# says so, saving keeps the template global, and a global template opened from a project is
# marked Global in its heading as it is in the list.
class ReporterDashboardsGlobalTemplateSystemTest < ReporterDashboardsSystemTestCase
  def setup
    super
    @global = Template.create!(project: nil, author: User.find(1), name: 'Everywhere',
                               content: '<p>g</p>', visibility: Template::VISIBILITY_PUBLIC)
    Capybara.reset_sessions!
    log_user('admin', 'admin')
  end

  def test_the_preview_project_is_labelled_as_the_previews_and_saving_keeps_it_global
    visit '/admin/reporter_dashboards'
    within("#reporter-admin-template-#{@global.id}") { click_link 'Everywhere' }

    assert_equal 'Preview with data from', find('label[for=preview_project_id]').text
    assert_selector '#reporter-preview-project select#preview_project_id'
    assert_no_selector 'label[for=preview_project_id]', text: /\AProject\z/

    click_button 'Save'
    assert_selector '#flash_notice'
    assert_nil @global.reload.project_id
    assert_selector "#reporter-admin-template-#{@global.id}", text: 'Global'
  end

  def test_a_long_project_name_should_not_push_the_project_lists_out_of_the_page
    @project.update_column(:name, 'A long name ' * 20)
    { '/admin/reporter_dashboards' => 'project_id',
      "/admin/reporter_dashboards/templates/#{@global.id}/edit" => 'preview_project_id' }.each do |path, id|
      visit path
      assert_selector "##{id} option", text: 'A long name', visible: :all
      over = evaluate_script(<<~JS)
        document.getElementById('#{id}').getBoundingClientRect().right -
          document.getElementById('content').getBoundingClientRect().right
      JS
      assert_operator over, :<=, 0, path
    end
  end

  def test_a_global_template_opened_from_a_project_is_marked_global
    visit project_reporter_template_path(@project, @global)

    assert_selector '#content h2', text: 'Everywhere (Global)'
  end
end
