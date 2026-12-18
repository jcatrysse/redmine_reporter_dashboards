# frozen_string_literal: true

# Trusted templates (Jan, 2026-12-18). A template an administrator, or a project member with
# "Trust report templates", has trusted runs in the reader's browser with the reader's own
# Redmine session. The trust is pinned to a digest of everything that decides what the
# template does (`Template#trust_digest`), and the four columns say who pinned it, when, and
# to which body version. The events table is the trust history: every trust, every kept trust
# and every revocation, with who and why, so Administration and the template history can show
# it after the columns have been cleared.
class AddTrustToReporterDashboardsTemplates < ActiveRecord::Migration[6.1]
  def change
    add_column :reporter_dashboards_templates, :trusted_digest, :string, limit: 64
    add_column :reporter_dashboards_templates, :trusted_by_id, :integer
    add_column :reporter_dashboards_templates, :trusted_at, :datetime
    add_column :reporter_dashboards_templates, :trusted_version_id, :integer

    create_table :reporter_dashboards_trust_events do |t|
      t.integer  :template_id, null: false
      t.integer  :user_id
      t.string   :action, null: false, limit: 16
      t.string   :reason, limit: 16
      t.string   :digest, limit: 64
      t.integer  :version_id
      t.datetime :created_at, null: false
    end

    add_index :reporter_dashboards_trust_events, [:template_id, :created_at],
              name: 'index_rd_trust_events_on_template_and_created'
  end
end
