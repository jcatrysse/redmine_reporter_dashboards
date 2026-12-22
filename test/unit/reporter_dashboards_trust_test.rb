# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Trusted templates (Jan, 2026-12-18): the digest a trust is pinned to, what revokes it, who
# may trust, and that the setting off means no trusted frame at all.
class ReporterDashboardsTrustTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules

  Template = RedmineReporterDashboards::Template
  Trust = RedmineReporterDashboards::Trust
  TrustEvent = RedmineReporterDashboards::TrustEvent

  def setup
    User.current = nil
    @project = Project.find(1)
    @project.enable_module!(:reporter_dashboards_reports)
    @admin = User.find(1)
    @manager = User.find(2) # Manager in project 1
    @developer = User.find(3) # Developer in project 1
    @template = Template.create!(project: @project, author_id: @manager.id, name: 'Trusted',
                                 content: '<p>{{ project.name }}</p>',
                                 visibility: Template::VISIBILITY_PUBLIC)
  end

  def teardown
    User.current = nil
  end

  def on(&)
    settings = RedmineReporterDashboards.plugin_settings.merge(Trust::SETTING => '1')
    with_settings(plugin_redmine_reporter_dashboards: settings, &)
  end

  # A section whose assets were bound and found pinned: the only kind a frame is trusted for.
  def bound
    RedmineReporterDashboards::Reporting::ReportRun::Section.new(body: 'x', unpinned_assets: [])
  end

  def unpinned(*files)
    RedmineReporterDashboards::Reporting::ReportRun::Section.new(body: 'x', unpinned_assets: files)
  end

  def grant_trust(role_id = 1)
    Role.find(role_id).add_permission!(Trust::PERMISSION)
  end

  # ------------------------------------------------------------------ the setting

  def test_the_setting_is_off_by_default
    assert_equal '0', Redmine::Plugin.find(:redmine_reporter_dashboards).settings[:default][Trust::SETTING]
    assert_not Trust.enabled?({})
    assert_not Trust.enabled?(Trust::SETTING => '0')
    assert Trust.enabled?(Trust::SETTING => '1')
  end

  def test_with_the_setting_off_a_trusted_template_gets_no_trusted_frame
    @template.trust!(@admin)
    assert @template.trusted?

    assert_nil Trust.frame_mode(@template, @developer, bound)
    assert_nil Trust.frame_mode(@template, @admin, bound)
    assert_not Trust.may_trust?(@template, @admin)
    # Ignored, not deleted.
    assert @template.reload.trust_stored?
  end

  # ------------------------------------------------------------------ the digest

  def test_trust_pins_the_digest_who_when_and_the_version
    version = RedmineReporterDashboards::TemplateVersion.create!(template_id: @template.id,
                                                                  content: @template.content,
                                                                  author_id: @manager.id)
    travel_to Time.zone.parse('2026-12-18 10:00') do
      @template.trust!(@admin)
    end
    @template.reload

    assert_equal @template.trust_digest, @template.trusted_digest
    assert_equal @admin.id, @template.trusted_by_id
    assert_equal Time.zone.parse('2026-12-18 10:00'), @template.trusted_at
    assert_equal version.id, @template.trusted_version_id
    assert @template.trusted?
    event = @template.trust_events.first
    assert_equal ['trusted', @admin.id, version.id], [event.action, event.user_id, event.version_id]
  end

  def test_trusting_is_not_a_change_to_the_template
    updated = @template.updated_at
    @template.trust!(@admin)

    assert_equal updated.to_i, @template.reload.updated_at.to_i
    assert @template.trusted?
  end

  def test_the_digest_covers_content_extra_lists_visibility_roles_and_project
    base = @template.trust_digest

    assert_not_equal base, Template.find(@template.id).tap { |t| t.content = 'x' }.trust_digest
    assert_not_equal base, Template.find(@template.id).tap { |t| t.extra_lists = [{ name: 'open', label: 'Open' }] }.trust_digest
    assert_not_equal base, Template.find(@template.id).tap { |t| t.visibility = Template::VISIBILITY_PRIVATE }.trust_digest
    assert_not_equal base, Template.find(@template.id).tap { |t| t.project_id = 2 }.trust_digest
    assert_not_equal base, Template.find(@template.id).tap { |t| t.name = 'Renamed' }.trust_digest
    assert_equal base, Template.find(@template.id).trust_digest
  end

  # The body spells the URL another way than the pin (host case, default port): the resolver
  # still finds the pin, so the digest must change with it all the same.
  def test_the_digest_covers_the_pinned_hash_of_an_asset_the_body_names
    url = 'https://cdn.example.org/lib/chart.js'
    @template.update!(content: %(<script src="https://CDN.example.org:443/lib/chart.js"></script>))
    one = { 'asset_policy' => 'external', 'asset_allowlist' => "#{url} sha256-#{'A' * 43}=" }
    two = { 'asset_policy' => 'external', 'asset_allowlist' => "#{url} sha256-#{'B' * 43}=" }

    first = with_settings(plugin_redmine_reporter_dashboards: one) { @template.trust_digest }
    second = with_settings(plugin_redmine_reporter_dashboards: two) { @template.trust_digest }

    assert_not_equal first, second
  end

  def test_the_digest_covers_the_host_lines_and_the_mode
    bundled = with_settings(plugin_redmine_reporter_dashboards: { 'asset_policy' => 'bundled' }) { @template.trust_digest }
    hosts = { 'asset_policy' => 'external', 'asset_allowlist' => 'cdn.example.org' }
    listed = with_settings(plugin_redmine_reporter_dashboards: hosts) { @template.trust_digest }
    more = with_settings(plugin_redmine_reporter_dashboards: hosts.merge('asset_allowlist' => "cdn.example.org
other.example.org")) do
      @template.trust_digest
    end

    assert_equal 3, [bundled, listed, more].uniq.size
  end

  # Redmine and External fetch this Redmine's own https URLs without a host line, so its
  # host name and protocol decide what a template loads like a host line does.
  def test_a_new_host_name_or_protocol_leaves_the_trust_not_in_force
    with_settings(protocol: 'https', host_name: 'redmine.example') { @template.trust!(@admin) }

    assert with_settings(protocol: 'https', host_name: 'redmine.example') { @template.reload.trusted? }
    assert_not with_settings(protocol: 'https', host_name: 'other.example') { @template.reload.trusted? }
    assert_not with_settings(protocol: 'http', host_name: 'redmine.example') { @template.reload.trusted? }
  end

  # An install with no host name fetches nothing of its own and still keeps a trust.
  def test_a_trust_holds_while_the_host_name_stays_unset
    with_settings(host_name: '') { @template.trust!(@admin) }

    assert with_settings(host_name: '') { @template.reload.trusted? }
    assert_not with_settings(host_name: 'redmine.example') { @template.reload.trusted? }
  end

  # ------------------------------------------------------------------ render time

  def test_a_section_that_inlined_an_unpinned_fetched_asset_is_never_trusted
    section = RedmineReporterDashboards::Reporting::ReportRun::Section
    @template.trust!(@admin)
    on do
      assert_equal :run, Trust.frame_mode(@template, @developer, section.new(body: 'x', unpinned_assets: []))
      assert_nil Trust.frame_mode(@template, @developer, section.new(body: 'x', unpinned_assets: ['/rrd/x.js']))
    end
  end

  def test_a_trust_is_not_in_force_once_its_truster_may_no_longer_trust
    grant_trust
    @template.trust!(@manager)
    on do
      assert_equal :run, Trust.frame_mode(Template.find(@template.id), @developer, bound)
      Role.find(1).remove_permission!(Trust::PERMISSION)
      assert_nil Trust.frame_mode(Template.find(@template.id), @developer, bound)
      grant_trust
      @manager.update_column(:status, User::STATUS_LOCKED)
      assert_nil Trust.frame_mode(Template.find(@template.id), @developer, bound)
    end
    assert Template.find(@template.id).trust_stored?
  end

  # ------------------------------------------------------------------ revocation

  # A trust given after this instance was loaded moves no lock_version; the save of the
  # stale instance must still see it and revoke it.
  def test_a_save_on_an_instance_loaded_before_the_trust_still_revokes_it
    stale = Template.find(@template.id)
    Template.find(@template.id).trust!(@admin)
    stale.update!(content: '<p>changed by a stale editor</p>')

    assert_not Template.find(@template.id).trust_stored?
    assert_equal %w[revoked changed], [TrustEvent.order(:id).last.action, TrustEvent.order(:id).last.reason]
  end

  def test_any_saved_change_revokes_the_trust_also_by_an_administrator
    @template.trust!(@admin)
    User.current = @admin
    @template.update!(description: 'only the description')

    @template.reload
    assert_not @template.trust_stored?
    assert_not @template.trusted?
    event = @template.trust_events.first
    assert_equal %w[revoked changed], [event.action, event.reason]
    assert_equal @admin.id, event.user_id
  end

  def test_a_change_of_roles_alone_revokes_the_trust
    @template.trust!(@admin)
    @template.visibility = Template::VISIBILITY_ROLES
    @template.role_ids = [1]
    @template.save!

    assert_not @template.reload.trust_stored?
  end

  def test_moving_the_template_revokes_the_trust_even_when_kept
    @template.trust!(@admin)
    @template.keep_trust_by = @admin
    @template.update!(project_id: 2)

    @template.reload
    assert_not @template.trust_stored?
    assert_equal %w[revoked moved], [@template.trust_events.first.action, @template.trust_events.first.reason]
  end

  def test_a_save_with_keep_trust_by_re_pins_the_trust
    @template.trust!(@admin)
    @template.keep_trust_by = @manager
    @template.update!(content: '<p>changed</p>')

    @template.reload
    assert @template.trusted?
    assert_equal @manager.id, @template.trusted_by_id
    assert_equal 'kept', @template.trust_events.first.action
  end

  def test_a_save_without_changes_keeps_the_trust
    @template.trust!(@admin)
    @template.save!

    assert @template.reload.trusted?
  end

  def test_a_change_written_around_the_callbacks_still_breaks_the_trust
    @template.trust!(@admin)
    @template.update_column(:content, '<p>written around</p>')

    @template.reload
    assert @template.trust_stored?
    assert_not @template.trusted?
    on { assert_nil Trust.frame_mode(@template, @developer, bound) }
  end

  def test_revoke_records_who_and_clears_the_columns
    @template.trust!(@admin)
    assert @template.revoke_trust!(@manager)

    @template.reload
    assert_nil @template.trusted_digest
    assert_nil @template.trusted_by_id
    event = @template.trust_events.first
    assert_equal ['revoked', 'manual', @manager.id], [event.action, event.reason, event.user_id]
    assert_not @template.revoke_trust!(@manager), 'nothing to revoke a second time'
  end

  # ------------------------------------------------------------------ who may trust

  def test_an_administrator_may_trust_every_template_with_the_setting_on
    global = Template.create!(project: nil, author_id: @admin.id, name: 'Global')
    on do
      assert Trust.may_trust?(@template, @admin)
      assert Trust.may_trust?(global, @admin)
    end
  end

  def test_a_member_with_the_permission_may_trust_a_template_of_that_project_only
    grant_trust
    global = Template.create!(project: nil, author_id: @admin.id, name: 'Global')
    elsewhere = Template.create!(project: Project.find(2), author_id: @admin.id, name: 'Elsewhere')
    on do
      assert Trust.may_trust?(@template, @manager)
      assert_not Trust.may_trust?(global, @manager), 'a global template is for administrators'
      assert_not Trust.may_trust?(elsewhere, @manager), 'not a member with the permission there'
    end
  end

  def test_a_member_without_the_permission_may_not_trust
    on do
      assert_not Trust.may_trust?(@template, @developer)
      assert_not Trust.may_trust?(@template, User.anonymous)
    end
  end

  # ------------------------------------------------------------------ the reader

  def test_a_reader_gets_the_trusted_frame_an_administrator_is_offered_it
    @template.trust!(@admin)
    on do
      assert_equal :run, Trust.frame_mode(@template, @developer, bound)
      assert_equal :offer, Trust.frame_mode(@template, @admin, bound)
      # A section from a path that never bound its assets is not trusted.
      assert_nil Trust.frame_mode(@template, @developer, nil)
      assert_nil Trust.frame_mode(@template, @developer, RedmineReporterDashboards::Reporting::ReportRun::Section.new(body: 'x'))
    end
  end

  def test_never_trusted_for_an_anonymous_reader
    @template.trust!(@admin)
    on do
      assert_nil Trust.frame_mode(@template, User.anonymous, bound)
      assert_nil Trust.frame_mode(@template, nil, bound)
    end
  end

  def test_an_untrusted_template_gets_no_trusted_frame
    on { assert_nil Trust.frame_mode(@template, @developer, bound) }
  end

  # ------------------------------------------------------------------ why it does not run trusted

  def test_no_reason_is_given_while_the_trust_is_in_force
    @template.trust!(@admin)
    on do
      assert_nil Trust.lapse(@template, @developer, bound)
      assert_nil Trust.lapse(@template, @admin, bound)
    end
  end

  def test_a_template_changed_after_it_was_trusted_says_so
    @template.trust!(@admin)
    @template.update_column(:content, '<p>changed</p>')
    lapse = on { Trust.lapse(Template.find(@template.id), @developer, bound) }

    assert_equal :changed, lapse.reason
    assert_nil lapse.detail
    assert_not lapse.editable
  end

  def test_a_truster_who_may_no_longer_trust_is_named
    grant_trust
    @template.trust!(@manager)
    @manager.update_column(:status, User::STATUS_LOCKED)
    lapse = on { Trust.lapse(Template.find(@template.id), @developer, bound) }

    assert_equal :truster, lapse.reason
    assert_equal @manager.name, lapse.detail
  end

  def test_the_unpinned_files_are_named_the_first_three_of_them
    @template.trust!(@admin)
    on do
      lapse = Trust.lapse(@template, @developer, unpinned('/rrd/a.js', '/rrd/b.svg'))
      assert_equal :unpinned, lapse.reason
      assert_equal '/rrd/a.js, /rrd/b.svg', lapse.detail

      lapse = Trust.lapse(@template, @developer, unpinned('/1.js', '/2.js', '/3.js', '/4.js'))
      assert_equal '/1.js, /2.js, /3.js, …', lapse.detail
    end
  end

  def test_a_reader_who_may_trust_it_may_be_sent_to_it_others_not
    grant_trust
    @template.trust!(@admin)
    on do
      assert Trust.lapse(@template, @admin, unpinned('/rrd/a.js')).editable
      assert Trust.lapse(@template, @manager, unpinned('/rrd/a.js')).editable
      assert_not Trust.lapse(@template, @developer, unpinned('/rrd/a.js')).editable
    end
  end

  def test_no_reason_with_the_setting_off_for_a_never_trusted_template_or_an_anonymous_reader
    assert_nil on { Trust.lapse(@template, @developer, unpinned('/rrd/a.js')) }

    @template.trust!(@admin)
    assert_nil Trust.lapse(@template, @developer, unpinned('/rrd/a.js'))
    on do
      assert_nil Trust.lapse(@template, User.anonymous, unpinned('/rrd/a.js'))
      assert_nil Trust.lapse(@template, nil, unpinned('/rrd/a.js'))
      assert_nil Trust.lapse(nil, @developer, unpinned('/rrd/a.js'))
      # A path that never bound its assets (mail, schedules, PDF, share links) owes none.
      assert_nil Trust.lapse(@template, @developer, RedmineReporterDashboards::Reporting::ReportRun::Section.new(body: 'x'))
      assert_nil Trust.lapse(@template, @developer, nil)
    end
  end

  # ------------------------------------------------------------------ the shields in the heading

  def shields(user, *sections)
    context = ApplicationController.new.tap { |c| c.request = ActionDispatch::TestRequest.create }.view_context
    html = on { RedmineReporterDashboards::ReportFrame.trust_shields(context, @template, user, sections) }
    Nokogiri::HTML5.fragment(html).css('.reporter-trust-shield')
  end

  # One heading for all frames of a report: one shield per state, not one per frame.
  def test_a_report_of_many_frames_has_one_shield_per_state
    @template.trust!(@admin)
    assert_empty shields(@developer)
    assert_equal ['icon-only icon-ok reporter-trust-shield'],
                 shields(@developer, bound, bound, bound).pluck('class')

    mixed = shields(@developer, bound, unpinned('/a.js'), bound, unpinned('/b.js'))
    assert_equal ['icon-only icon-ok reporter-trust-shield', 'icon-only icon-error reporter-trust-shield'],
                 mixed.pluck('class')
    assert_match(%r{/a\.js}, mixed.last['title'])
  end

  def test_the_text_of_a_shield_is_escaped
    @template.trust!(@admin)
    shield = shields(@developer, unpinned('/a.js"><b>x</b>')).first
    assert_includes shield['title'], '/a.js"><b>x</b>'
    assert_equal shield['title'], shield['aria-label']
    assert_empty shield.css('b')
  end

  def test_deleting_the_template_deletes_its_trust_history
    @template.trust!(@admin)
    @template.destroy

    assert_equal 0, TrustEvent.where(template_id: @template.id).count
  end

  # ------------------------------------------------------------------ an interface, not a report

  # Jan, 2026-12-19: a template that carries a trust is an interface, also once a change or a
  # move removed the trust; only removing the trust by hand makes it a report again.
  def test_a_trusted_template_is_an_interface_until_its_trust_is_removed_by_hand
    on do
      assert_not @template.interface?

      @template.trust!(@admin)
      assert @template.reload.interface?

      @template.update!(content: '<p>changed</p>')
      @template.reload
      assert_not @template.trust_stored?
      assert @template.interface?, 'a change removed the trust; it is still an interface'
      assert_equal @admin.id, @template.trusted_by_id

      assert @template.revoke_trust!(@admin)
      @template.reload
      assert_not @template.interface?
      assert_nil @template.trusted_by_id
      assert_equal [['trusted', nil], %w[revoked changed], %w[revoked manual]],
                   TrustEvent.where(template_id: @template.id).order(:id).pluck(:action, :reason)
    end
  end

  def test_a_move_keeps_it_an_interface
    on do
      @template.trust!(@admin)
      @template.reload.update!(project_id: 2)

      assert_not @template.reload.trust_stored?
      assert @template.interface?
    end
  end

  def test_with_the_setting_off_the_trust_is_kept_but_it_is_no_interface
    on { @template.trust!(@admin) }
    @template.reload

    assert_not @template.interface?
    assert @template.trust_recorded?
    assert_not_equal :template_interface, report_run(:report).call(pdf: true).diagnostic&.code
    on { assert @template.interface? }

    @template.update!(content: '<p>changed</p>')
    @template.reload
    assert_not @template.trust_stored?, 'a change still removes the trust with the setting off'
    assert_equal @admin.id, @template.trusted_by_id
    assert_equal %w[revoked changed],
                 TrustEvent.where(template_id: @template.id).order(:id).last.slice(:action, :reason).values
    on { assert @template.interface? }
  end

  def test_with_the_setting_off_a_move_still_removes_the_trust
    on { @template.trust!(@admin) }
    @template.reload.update!(project_id: 2)

    assert_not @template.reload.trust_stored?
    assert_equal @admin.id, @template.trusted_by_id
    assert_equal %w[revoked moved],
                 TrustEvent.where(template_id: @template.id).order(:id).last.slice(:action, :reason).values
    on { assert @template.interface? }
  end

  def report_run(output_class)
    RedmineReporterDashboards::Reporting::ReportRun.new(
      template: @template, actor: @admin, scope: Issue.visible(@admin).where(project_id: @project.id),
      guard: RedmineReporterDashboards::Render::BatchGuard.new, output_class: output_class
    )
  end

  def test_no_pdf_of_an_interface_whoever_asks
    on do
      @template.trust!(@admin)
      @template.reload

      [:report, :widget].each do |output_class|
        outcome = report_run(output_class).call(pdf: true)
        assert_not outcome.ok?, output_class
        assert_equal :template_interface, outcome.diagnostic.code, output_class
        assert_empty outcome.documents, output_class
      end
      assert report_run(:report).call(pdf: false).ok?, 'the page itself still renders'
      assert_not_equal :template_interface, report_run(:preview).call(pdf: true).diagnostic&.code,
                       "the editor's preview is not a PDF anybody receives"
    end
  end
end
