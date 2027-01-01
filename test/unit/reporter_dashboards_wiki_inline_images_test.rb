# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# `{{ issue.description | wiki: issue }}` and `{{ journal.notes | wiki: journal }}` show an inline
# image that names one of the issue's attachments, as the issue page does
# (`Formatting::InlineImages`). Without the owner the src stays a bare file name, which the asset
# layer then refuses: what a template migrated from Jira got for every image.
class ReporterDashboardsWikiInlineImagesTest < ActiveSupport::TestCase
  fixtures :projects, :users, :roles, :members, :member_roles, :issues, :issue_statuses, :trackers,
           :projects_trackers, :enabled_modules, :enumerations, :journals

  Liquid = RedmineReporterDashboards::Liquid

  # Writes attachments, so into Redmine's temporary store: a rolled-back row would otherwise
  # leave its bytes in the checkout (see the asset wiring test).
  def setup
    set_tmp_attachments_directory
    @actor = User.find(2)
    @issue = Issue.find(1)
    # With redmine_view_issue_description installed, the files of an issue take its permission too.
    Role.find(1).add_permission!(:view_issue_description) if Redmine::AccessControl.permission(:view_issue_description)
  end

  def attach(issue, filename, description: nil, created_on: nil)
    attachment = Attachment.new(file: uploaded_test_file('hello.pdf', 'image/png'), author: @actor,
                                container: issue, description: description)
    attachment.filename = filename
    attachment.save!
    attachment.update_column(:created_on, created_on) if created_on
    attachment
  end

  def render(source)
    context = Liquid::RenderContext.new(actor: @actor)
    result = Liquid::TemplateRenderer.new(policy: Liquid::ExecutionPolicy.report)
                                     .render(source, render_context: context,
                                                     assigns: { 'issue' => Liquid::Drops::IssueDrop.new(@issue.reload, context: context) })
    assert result.success?, -> { "render failed: #{result.to_h}" }
    result.body
  end

  def srcs(html)
    Nokogiri::HTML::DocumentFragment.parse(html).css('img').map { |img| img['src'] }
  end

  def test_an_issue_image_points_at_its_attachment
    shot = attach(@issue, 'shot.png')
    @issue.update_column(:description, "Before\n\n!SHOT.png!\n\n!https://example.com/a.png!")

    with_settings(text_formatting: 'textile') do
      assert_equal ["/attachments/download/#{shot.id}/shot.png", 'https://example.com/a.png'],
                   srcs(render('{{ issue.description | wiki: issue }}'))
      assert_equal ['SHOT.png', 'https://example.com/a.png'], srcs(render('{{ issue.description | wiki }}'))
    end
  end

  def test_markdown_images_resolve_the_same_way
    shot = attach(@issue, 'shot 1.png')
    @issue.update_column(:description, '![](shot%201.png)')

    with_settings(text_formatting: 'common_mark') do
      assert_equal ["/attachments/download/#{shot.id}/shot%201.png"], srcs(render('{{ issue.description | wiki: issue }}'))
    end
  end

  def test_the_newest_attachment_of_that_name_wins_and_lends_its_description
    attach(@issue, 'shot.png', created_on: Time.utc(2026, 1, 1))
    newest = attach(@issue, 'shot.png', description: 'Quay "north" wall', created_on: Time.utc(2026, 6, 1))
    @issue.update_column(:description, '!shot.png!')

    with_settings(text_formatting: 'textile') do
      img = Nokogiri::HTML::DocumentFragment.parse(render('{{ issue.description | wiki: issue }}')).at_css('img')

      assert_equal "/attachments/download/#{newest.id}/shot.png", img['src']
      assert_equal 'Quay north wall', img['alt']
      assert_equal 'Quay north wall', img['title']
    end
  end

  def test_another_issue_s_attachment_is_not_used
    attach(Issue.find(2), 'shot.png')
    @issue.update_column(:description, '!shot.png!')

    with_settings(text_formatting: 'textile') do
      assert_equal ['shot.png'], srcs(render('{{ issue.description | wiki: issue }}'))
    end
  end

  # Review of round 4. The attachments come from the drop, which has none for an issue whose
  # description the actor may not open (redmine_view_issue_description): no attachment path,
  # even with the description passed in from elsewhere.
  def test_an_issue_the_actor_may_not_open_lends_no_attachment
    attach(@issue, 'shot.png')
    Liquid::Batch.any_instance.stubs(:openable?).returns(false)

    with_settings(text_formatting: 'textile') do
      html = render('{% assign text = "!shot.png!" %}{{ text | wiki: issue }}')
      assert_equal ['shot.png'], srcs(html)
      assert_not_includes html, '/attachments/'
    end
  end

  # Anything but an issue or a journal formats the text and resolves nothing, without raising.
  def test_any_other_argument_resolves_nothing
    attach(@issue, 'shot.png')
    @issue.update_column(:description, '!shot.png!')

    with_settings(text_formatting: 'textile') do
      ['"shot.png"', '3', 'nil', 'nothing_here', 'issue.project', 'issue.attachments'].each do |argument|
        assert_equal ['shot.png'], srcs(render("{{ issue.description | wiki: #{argument} }}")), argument
      end
    end
  end

  def test_a_blank_description_adds_no_alt_text
    attach(@issue, 'shot.png', description: '   ')
    @issue.update_column(:description, '!shot.png!')

    with_settings(text_formatting: 'textile') do
      img = Nokogiri::HTML::DocumentFragment.parse(render('{{ issue.description | wiki: issue }}')).at_css('img')
      assert_nil img['title']
    end
  end

  def test_a_journal_image_points_at_an_attachment_of_its_issue
    shot = attach(@issue, 'shot.png')
    Journal.create!(journalized: @issue, user: @actor, notes: 'See !shot.png!')

    with_settings(text_formatting: 'textile') do
      html = render('{% for journal in issue.journals %}{{ journal.notes | wiki: journal }}{% endfor %}')

      assert_includes srcs(html), "/attachments/download/#{shot.id}/shot.png"
    end
  end
end
