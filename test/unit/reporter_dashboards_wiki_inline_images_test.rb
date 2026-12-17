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

  def setup
    @actor = User.find(2)
    @issue = Issue.find(1)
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

  def test_a_journal_image_points_at_an_attachment_of_its_issue
    shot = attach(@issue, 'shot.png')
    Journal.create!(journalized: @issue, user: @actor, notes: 'See !shot.png!')

    with_settings(text_formatting: 'textile') do
      html = render('{% for journal in issue.journals %}{{ journal.notes | wiki: journal }}{% endfor %}')

      assert_includes srcs(html), "/attachments/download/#{shot.id}/shot.png"
    end
  end
end
