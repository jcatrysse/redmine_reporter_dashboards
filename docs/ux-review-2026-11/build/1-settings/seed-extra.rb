# frozen_string_literal: true

# Extra data for the build-1 screenshots, on top of mockup/seed.rb: one enabled weekly schedule
# that no scheduler tick has ever reached (so the FR-44 warning shows), and one sent-report row
# per status. Run on the e2e database:
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/ux-review-2026-11/build/1-settings/seed-extra.rb)
Template = RedmineReporterDashboards::Template
Schedule = RedmineReporterDashboards::Schedule
MailSend = RedmineReporterDashboards::MailSend

project = Project.find_by!(identifier: 'e2e-project')
manager = User.find_by!(login: 'manager')
template = Template.where(project_id: project.id).order(:id).first
unless Schedule.where(project_id: project.id).exists?
  Schedule.create!(project: project, template_id: template.id, author_id: manager.id,
                   repeat: 'weekly', enabled: true, start_date: Date.new(2026, 1, 5))
end
[[MailSend::STATUS_SUCCESS, nil], [MailSend::STATUS_FAILED, 'SMTP connection refused']].each do |status, error|
  next if MailSend.where(project_id: project.id, status: status).exists?

  MailSend.claim(author_id: manager.id, project_id: project.id, template_id: template.id,
                 template_name: template.name, created_at: Time.now)
          .finish(status: status, error: error)
end
puts "extra seed: #{Schedule.where(project_id: project.id).count} schedule(s), #{MailSend.where(project_id: project.id).count} sent report(s)"
