# frozen_string_literal: true

# SYNTHETIC data for the build G screenshots (docs/template-support-2026-12/g-admin-overview).
# Invented names only; nothing here comes from a production installation.
#
#   ./.codex/start_server.sh        # the generic e2e seed: users, e2e-project, e2e-private
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/g-admin-overview/seed.rb)
#
# Idempotent. LOCAL CHECKOUT ONLY.
Template = RedmineReporterDashboards::Template
Schedule = RedmineReporterDashboards::Schedule
ScheduleRecipient = RedmineReporterDashboards::ScheduleRecipient
ShareLink = RedmineReporterDashboards::ShareLink
MailSend = RedmineReporterDashboards::MailSend
RrdDocument = RedmineReporterDashboards::Document

admin = User.find_by!(login: 'admin')
manager = User.find_by!(login: 'manager')
reporter = User.find_by!(login: 'reporter')
project = Project.find_by!(identifier: 'e2e-project')
User.current = admin

def template_named(name, project:, author:, visibility: Template::VISIBILITY_PUBLIC)
  Template.find_by(name: name) ||
    Template.create!(name: name, project: project, author_id: author.id, visibility: visibility,
                     content: '<h1>{{ project.name }}</h1><p>{{ issues.size }} issues</p>',
                     source: 'issues', output: 'combined')
end

global = template_named('Build G: company-wide status (global)', project: nil, author: admin)
template_named('Build G: quality checklist (global, private)', project: nil, author: admin,
               visibility: Template::VISIBILITY_PRIVATE)
weekly = template_named('Build G: weekly board pack', project: project, author: manager)

unless Schedule.exists?(template_id: weekly.id)
  s = Schedule.create!(project: project, template: weekly, author_id: manager.id, repeat: 'weekly',
                       start_date: Date.new(2026, 11, 2), enabled: true, last_status: 'success',
                       last_run_on: Date.new(2026, 12, 7))
  [manager, reporter].each { |u| ScheduleRecipient.create!(schedule: s, user: u) }
  f = Schedule.create!(project: project, template: global, author_id: manager.id, repeat: 'monthly',
                       start_date: Date.new(2026, 10, 1), enabled: false, last_status: 'failed',
                       last_run_on: Date.new(2026, 12, 1), consecutive_failures: 3)
  ScheduleRecipient.create!(schedule: f, user: manager)
end

if MailSend.where(template_id: weekly.id).none?
  MailSend.create!(author_id: manager.id, project_id: project.id, template_id: weekly.id,
                   template_name: weekly.name, status: 'success', recipients_count: 3,
                   external_count: 1, created_at: Time.zone.parse('2026-12-10 09:15'))
  MailSend.create!(author_id: manager.id, project_id: project.id, template_id: global.id,
                   template_name: global.name, status: 'failed', recipients_count: 0,
                   external_count: 0, created_at: Time.zone.parse('2026-12-11 14:02'))
end

if ShareLink.where(template_id: weekly.id).none?
  document = RrdDocument.create!(template_id: weekly.id, project_id: project.id,
                              expires_at: 80.days.from_now)
  live, = ShareLink.create_with_token!(template: weekly, project: project, created_by: manager,
                                       scope_kind: ShareLink::SCOPE_SNAPSHOT,
                                       rendered_document_id: document.id, purpose: 'Board',
                                       expires_at: 30.days.from_now, max_uses: 10)
  live.update_columns(use_count: 2)
  ShareLink.create_with_token!(template: weekly, project: project, created_by: manager,
                               scope_kind: ShareLink::SCOPE_SNAPSHOT, public_link: true,
                               rendered_document_id: document.id,
                               expires_at: 14.days.from_now)
  revoked, = ShareLink.create_with_token!(template: global, project: project, created_by: manager,
                                          scope_kind: ShareLink::SCOPE_SNAPSHOT,
                                          rendered_document_id: document.id,
                                          expires_at: 20.days.from_now)
  revoked.revoke!
end

tab = ReporterProjectTab.find_or_initialize_by(project: project, title: 'Build G overview')
tab.layout = [%w[report_by_issues]]
tab.settings = { 'report_by_issues' => { report_template_id: weekly.id } }
tab.save!

puts "Build G seed: #{Template.count} templates, #{Schedule.count} schedules, " \
     "#{MailSend.count} mail sends, #{ShareLink.count} share links"
