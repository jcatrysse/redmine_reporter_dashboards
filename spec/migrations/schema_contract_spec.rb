# frozen_string_literal: true

# T-22 — the schema the migrations describe, asserted against `technical-spec.md` §7.
#
# Every example here is a sentence from §7 or from an FR, turned into a check. That is
# deliberate: §7's table list is prose, and CLAUDE.md §Phase 2 names "specified as
# mechanical, implemented as a comment" as a review failure. Four of the requirements are
# security decisions rather than conveniences — recipients being `user_id` only, the
# scheduler's unique index, the append-only version trail, the mandatory document TTL — and
# a security decision that only a comment defends is one a later task removes without
# noticing.
#
# The schema is read by EXECUTING the migration DSL against a recorder, in a subprocess.
# `spec/migrations/schema_recorder.rb` says why it is a subprocess (§Findings E-7, one
# dependency over) and why it executes rather than parses.
#
# This runs with no Rails, no ActiveRecord and no database, so it runs everywhere. What it
# cannot see is whether the database AGREES — `script/migrate_updown.sh` is where the same
# table list is checked against a live engine.

require 'json'
require 'open3'

require_relative '../spec_helper'

RSpec.describe 'the migration schema contract (technical-spec.md §7)' do
  # A method rather than a constant. A constant assigned inside an `RSpec.describe` block
  # lands on `Object`, not on the example group — see the long note in
  # `reversibility_spec.rb`, where that cost two of T-16's examples in the full run.
  def self.plugin_root
    File.expand_path('../..', __dir__)
  end

  def plugin_root
    self.class.plugin_root
  end

  # One subprocess PER EXAMPLE GROUP, not one per file — the memo is on `self`, and RSpec
  # gives each nested `describe` its own subclass. Measured: seven groups, seven spawns.
  # Said accurately rather than fixed, because the cost is ~40 ms each and hoisting the memo
  # onto a shared constant is exactly the top-level-constant hazard that broke T-16's chart
  # examples (see `reversibility_spec.rb`). The comment was the defect, not the code.
  def self.recorded_schema
    @recorded_schema ||= begin
      recorder = File.join(plugin_root, 'spec', 'migrations', 'schema_recorder.rb')
      migrations = File.join(plugin_root, 'db', 'migrate')
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, recorder, migrations)

      unless status.success?
        raise "schema_recorder.rb failed (#{status.exitstatus}); NOTHING was checked:\n#{stderr}"
      end

      JSON.parse(stdout)
    end
  end

  let(:schema)  { self.class.recorded_schema }
  let(:tables)  { schema['tables'] }
  let(:indexes) { schema['indexes'] }

  def columns_of(table)
    tables.fetch(table).fetch('columns')
  end

  def column(table, name)
    columns_of(table).find { |c| c['name'] == name }
  end

  def column_names(table)
    columns_of(table).map { |c| c['name'] }
  end

  def index_named(name)
    indexes.find { |i| i['name'] == name }
  end

  # ---------------------------------------------------------------------------
  # The recorder itself — same reasoning as the AST reader's meta-test. A recorder that
  # silently records nothing makes every example below pass.
  # ---------------------------------------------------------------------------
  describe 'the recorder itself' do
    it 'read every migration and produced a non-trivial schema' do
      expect(schema['migrations'].size).to be >= 7
      expect(tables.size).to be >= 8
      expect(indexes.size).to be >= 15
    end

    it 'expands t.timestamps into two columns' do
      expect(column_names('reporter_dashboards_templates')).to include('created_at', 'updated_at')
    end

    it 'records the implicit primary key, and its absence' do
      expect(tables['reporter_dashboards_schedule_recipients']['id']).to be(true)
      expect(tables['reporter_dashboards_templates_roles']['id']).to be(false)
    end
  end

  # ---------------------------------------------------------------------------
  # §7's table list
  # ---------------------------------------------------------------------------
  describe 'the tables' do
    # The six §7 marks "new", plus the visibility join table 002 creates with them, plus
    # the one §7 marks "exists", plus the two §7b.5 needs (T-32) and the two §7b.1 names
    # explicitly (T-28: `reporter_dashboards_share_links` and its access log), plus build
    # H1's per-user report state (migration 012), plus the trust history of trusted
    # templates (migration 014). Listed
    # rather than derived: a migration silently not running should be a failure, not a
    # shorter list.
    def expected_tables
      %w[
        reporter_project_tabs
        reporter_dashboards_templates
        reporter_dashboards_templates_roles
        reporter_dashboards_template_versions
        reporter_dashboards_schedules
        reporter_dashboards_schedule_runs
        reporter_dashboards_schedule_recipients
        reporter_dashboards_documents
        reporter_dashboards_mail_sends
        reporter_dashboards_mail_send_recipients
        reporter_dashboards_share_links
        reporter_dashboards_share_link_accesses
        reporter_dashboards_user_states
        reporter_dashboards_trust_events
      ]
    end

    it 'is exactly the set §7 names' do
      expect(tables.keys.sort).to eq(expected_tables.sort)
    end

    # THE COLUMN LIST §7 ACTUALLY NAMES, table by table.
    #
    # The review of T-36 found this missing, and the finding was right: a file called "the
    # schema contract (technical-spec.md §7)" asserted §7's TABLE list, several individual
    # columns it cared about, and never the column list itself — so a migration could drop
    # `email_template` or `page_size` and every example here would still pass.
    #
    # Only the columns §7 writes down are required. Extra columns are permitted and listed
    # separately below, because four of them are deviations the pull request argues for and
    # a reader should be able to see the whole set in one place.
    def section_7_columns
      {
        'reporter_dashboards_templates' => %w[
          name description content project_id author_id orientation page_size margins
          engine_hint enabled lock_version
        ],
        'reporter_dashboards_template_versions' => %w[
          template_id author_id content content_digest created_at
        ],
        'reporter_dashboards_schedules' => %w[
          project_id template_id query_id query_type repeat start_date end_date
          email_subject email_template render_as timezone enabled
          last_run_on last_attempted_at last_status last_error last_duration_ms
          consecutive_failures next_run_on
        ],
        'reporter_dashboards_schedule_runs' => %w[
          schedule_id occurrence_date started_at finished_at status error duration_ms
          recipients_count document_count bytes_total correlation_id
        ],
        'reporter_dashboards_schedule_recipients' => %w[user_id]
      }
    end

    it 'creates every column technical-spec.md §7 names, table by table' do
      missing = section_7_columns.each_with_object({}) do |(table, required), acc|
        absent = required - column_names(table)
        acc[table] = absent if absent.any?
      end

      expect(missing).to eq({})
    end

    it 'adds these columns beyond §7, and each one is argued in the pull request' do
      # Pinned as an exact set so a later task cannot slip a column in without this spec
      # going red and somebody having to say why. §7 names no column at all for
      # `reporter_dashboards_documents`, so the whole of it is listed here.
      extra = section_7_columns.each_with_object({}) do |(table, required), acc|
        beyond = column_names(table) - required - %w[id created_at updated_at]
        acc[table] = beyond.sort if beyond.any?
      end

      expect(extra).to eq(
        # `failure_document` is T-30's FR-59 opt-in, added by migration 008 — the first
        # migration in this plugin that grows an existing table. §7 rule 6 pins
        # `lock_version` and unique indexes to their table's own migration and this is
        # neither; rule 5 is the one that applies, and `Template#failure_document?` reads
        # it through `Compat.column_present?` for exactly that reason.
        #
        # `page_header` and `page_footer` are migration 011's two plain-text columns (build
        # D2): the page furniture a template prints on every PDF page. Rule 5 again, read
        # through `Template.page_furniture_supported?`.
        #
        # `extra_lists` is migration 013's nullable text column (build H2): the saved-query
        # slots a dashboard block fills. Rule 5 again, read through
        # `Template.extra_lists_supported?`.
        #
        # `trusted_*` are migration 014's four nullable columns (trusted templates, Jan,
        # 2026-12-18): the digest the trust is pinned to, who gave it, when, and which saved
        # version it was. Rule 5 again, read through `Template.trust_supported?`.
        'reporter_dashboards_templates' => %w[extra_lists failure_document output page_footer
                                              page_header source source_digest
                                              source_template_id trusted_at trusted_by_id
                                              trusted_digest trusted_version_id visibility],
        'reporter_dashboards_schedules' => %w[author_id render_as_user_id],
        'reporter_dashboards_schedule_recipients' => %w[schedule_id]
      )
    end

    # T-32's two tables, pinned as EXACT column sets rather than as a minimum.
    #
    # §7's table list stops at `reporter_dashboards_documents` and names no column for
    # either of these — it was written before T-32 — so there is no §7 row to compare
    # against and the ordinary "required plus argued extras" split has nothing to split.
    # They are pinned whole instead, which is stricter: adding a column to an AUDIT table
    # should cost somebody an argument, because the reason to add one is almost always to
    # make the audit do a second job.
    #
    # The columns are derived from FR-61's own sentence — "who, when, which template, which
    # issues, which recipients" — plus the outcome fields the scheduled path already
    # records under the same names. See §Findings S-19: the derivation is recorded for the
    # curator, exactly as `reporter_dashboards_documents`' columns were in T-22.
    it 'pins T-32 audit tables to exactly the columns FR-61 needs' do
      expect(column_names('reporter_dashboards_mail_sends')).to contain_exactly(
        'id',
        # who, when
        'author_id', 'created_at', 'project_id',
        # which template — as a reference AND as the name and source it had at the time,
        # because a renamed or deleted template must not be able to make the audit describe
        # something other than what was sent
        'template_id', 'template_name', 'source',
        # which issues, and which saved query narrowed them
        'issue_ids', 'query_id', 'query_type',
        # what happened
        'status', 'error', 'correlation_id', 'recipients_count', 'external_count',
        'document_count', 'bytes_total', 'duration_ms', 'finished_at'
      )

      expect(column_names('reporter_dashboards_mail_send_recipients')).to contain_exactly(
        'id', 'mail_send_id', 'user_id', 'address', 'created_at'
      )
    end

    # Migration 014's trust history, pinned whole like T-32's audit tables: what was done,
    # by whom, when, why, and to which content and saved version. A history row is never
    # updated, so it has no `updated_at`.
    it 'pins the trust history to exactly the columns it records' do
      expect(column_names('reporter_dashboards_trust_events')).to contain_exactly(
        'id', 'template_id', 'user_id', 'action', 'reason', 'digest', 'version_id', 'created_at'
      )
    end

    it 'prefixes every new table with reporter_dashboards_, so both plugins can be installed at once' do
      # `technical-spec.md`: "Namespaced classes + new tables mean both plugins
      # can be installed simultaneously … Decisive." The base plugin's tables are
      # `report_templates`, `report_schedules` and `report_schedules_users`
      # (`lib/redmine_reporter_dashboards/import/survey.rb:45-47`); a collision would make
      # the A/B comparison this whole design rests on impossible.
      reporter_tables = %w[report_templates report_schedules report_schedules_users]

      expect(tables.keys & reporter_tables).to eq([])
      (tables.keys - ['reporter_project_tabs']).each do |name|
        expect(name).to start_with('reporter_dashboards_')
      end
    end
  end

  # ---------------------------------------------------------------------------
  # FR-39 / §7's "the unique index is the whole scheduler fix"
  # ---------------------------------------------------------------------------
  describe 'the at-most-once constraint (FR-39)' do
    it 'puts a UNIQUE index on [schedule_id, occurrence_date]' do
      index = index_named('index_rd_runs_on_schedule_and_occurrence')

      expect(index).not_to be_nil
      expect(index['table']).to eq('reporter_dashboards_schedule_runs')
      expect(index['columns']).to eq(%w[schedule_id occurrence_date])
      expect(index['unique']).to be(true),
                                 'FR-39 puts the guarantee on the database, "not only by ' \
                                 'application logic". A non-unique index enforces nothing.'
    end

    it 'creates it in the SAME migration as its table (§7 rule 6)' do
      # "an index added in a later migration is an index a partially-migrated install does
      # not have, and the scheduler's at-most-once guarantee is only as strong as that
      # index." The recorder replays migrations in order, so an index for a table that has
      # not been created yet would be visible as exactly that.
      runs_migration = schema['migrations'].find { |m| m['file'].include?('schedule_runs') }

      expect(runs_migration).not_to be_nil
      source = File.read(File.join(plugin_root, 'db', 'migrate', runs_migration['file']),
                         encoding: 'UTF-8')
      expect(source).to include('create_table :reporter_dashboards_schedule_runs')
      expect(source).to include('index_rd_runs_on_schedule_and_occurrence')
    end

    it 'stores the occurrence as a date, not a datetime' do
      # A datetime would make the unique index useless: two runs a second apart would be
      # two different occurrences.
      expect(column('reporter_dashboards_schedule_runs', 'occurrence_date')['type']).to eq('date')
    end
  end

  # ---------------------------------------------------------------------------
  # §7: "Reporter stores these dates as datetime while every comparison is date-based"
  # ---------------------------------------------------------------------------
  describe 'schedule dates (the defect §7 names)' do
    %w[start_date end_date last_run_on next_run_on].each do |name|
      it "stores #{name} as a date" do
        expect(column('reporter_dashboards_schedules', name)['type']).to eq('date')
      end
    end

    it 'still uses datetime where an instant really is meant' do
      # The rule is "a date where the comparison is by date", not "never a datetime". If
      # this flipped to `date` the run log would lose the ability to say how long ago an
      # attempt was.
      expect(column('reporter_dashboards_schedules', 'last_attempted_at')['type']).to eq('datetime')
    end
  end

  # ---------------------------------------------------------------------------
  # §7: "user_id only — no free-text to/cc/bcc/from … A security-motivated schema decision"
  # ---------------------------------------------------------------------------
  describe 'recipients (the exfiltration-and-spoofing-relay finding)' do
    def forbidden_mail_columns
      %w[to cc bcc from to_address from_address sender recipients_raw]
    end

    it 'carries user_id and nothing that could hold an address' do
      expect(column_names('reporter_dashboards_schedule_recipients'))
        .to contain_exactly('id', 'schedule_id', 'user_id', 'created_at')
    end

    it 'has no free-text address column in ANY table this plugin creates' do
      # Asserted across the whole schema rather than one table, because the next place
      # somebody would add one is the schedule itself, or the document. §7b.5 keeps the
      # capability of mailing an external address — through an admin setting and a domain
      # allowlist (FR-61), which is a policy about the installation, never a string typed
      # into a per-project form.
      offenders = tables.flat_map do |table, definition|
        definition['columns']
          .map { |c| c['name'] }
          .select { |name| forbidden_mail_columns.include?(name) }
          .map { |name| "#{table}.#{name}" }
      end

      expect(offenders).to eq([])
    end

    # T-32 TIGHTENED THIS RATHER THAN LOOSENING IT, and the direction is the point.
    #
    # `address` was not on the forbidden list, so T-32's audit table could have added one
    # and no example would have moved. That is the shape T-26 describes as a ratchet that
    # only tightens: a name nobody thought to forbid is not a name that was permitted.
    #
    # `reporter_dashboards_mail_send_recipients.address` is the ONE address column in this
    # schema, and what makes it a different thing from the columns above is the DIRECTION
    # of the data. The ones §7 refuses are delivery inputs: a stored string a later run
    # reads and mails to, which is *"a report over any issue in the instance, mailed
    # anywhere"*. This one is written AFTER `Reporting::MailPolicy` has accepted the
    # address against the administrator's setting and domain allowlist, and nothing reads
    # it back to send anything — `spec/reporting/adhoc_delivery_spec.rb` asserts that
    # against the delivery's source rather than against this comment.
    #
    # Without it the audit cannot answer the only question an external address makes
    # anybody ask, which is *where did it go*.
    it 'permits exactly one address column, on the audit table, and nowhere else' do
      carrying = tables.flat_map do |table, definition|
        definition['columns']
          .map { |c| c['name'] }
          .select { |name| name == 'address' }
          .map { |name| "#{table}.#{name}" }
      end

      expect(carrying).to eq(['reporter_dashboards_mail_send_recipients.address'])
    end

    # AND IT IS NULLABLE, which is what makes "recipients are Redmine users" the common
    # case rather than a claim. A Redmine recipient stores `user_id` and no address at all,
    # so the ordinary send writes none.
    it 'leaves the audit address nullable, so a Redmine recipient stores no address' do
      column = column("reporter_dashboards_mail_send_recipients", "address")

      expect(column).not_to be_nil
      expect(column['null']).to be(true)
    end

    it 'gains an id, unlike the join row §7 criticises' do
      # "replaces `report_schedules_users` (which is `id: false`, so a join row is
      # unaddressable). Gains `id`".
      expect(tables['reporter_dashboards_schedule_recipients']['id']).to be(true)
    end

    it 'refuses the same person twice by index, not only by validation' do
      index = index_named('index_rd_recipients_ids')

      expect(index['unique']).to be(true)
      expect(index['columns']).to eq(%w[schedule_id user_id])
    end
  end

  # ---------------------------------------------------------------------------
  # §7 rule 6 and T-40's visibility column
  # ---------------------------------------------------------------------------
  describe 'the templates table' do
    it 'carries lock_version, created with the table (§7 rule 6)' do
      lock = column('reporter_dashboards_templates', 'lock_version')

      expect(lock).not_to be_nil
      expect(lock['type']).to eq('integer')
      expect(lock['null']).to be(false)
      expect(lock['default']).to eq('0')
    end

    it 'carries visibility as an integer defaulting to private (T-40, §4.1)' do
      # Redmine's own values, `app/models/query.rb:259-261`: PRIVATE 0, ROLES 1, PUBLIC 2.
      # `manage_public_reporter_dashboards_templates` governs nothing without this column,
      # and §7 rule 6 forbids adding it in a later migration than its table.
      visibility = column('reporter_dashboards_templates', 'visibility')

      expect(visibility['type']).to eq('integer')
      expect(visibility['default']).to eq('0')
      expect(visibility['null']).to be(false)
    end

    it 'ships the roles join table visibility = ROLES needs' do
      # Not in §7's list. Shipping the column without the table would ship a value an
      # administrator can select and the code can never honour, and rule 6 forbids adding
      # the table later.
      expect(column_names('reporter_dashboards_templates_roles')).to contain_exactly('template_id', 'role_id')

      index = index_named('index_rd_templates_roles_ids')
      expect(index['unique']).to be(true)
    end

    it 'carries the two axes reporter conflated into one `type`' do
      # `implementation-plan.md`: "template types by `source` field (T-31), not a
      # subclass tree". A column literally named `type` is Rails' STI discriminator, which
      # is the subclass tree four documents forbid — so there is deliberately not one.
      expect(column('reporter_dashboards_templates', 'source')['type']).to eq('string')
      expect(column('reporter_dashboards_templates', 'output')['type']).to eq('string')
      expect(column_names('reporter_dashboards_templates')).not_to include('type')
    end

    it 'carries the import provenance T-24 needs, with idempotency on the index' do
      expect(column_names('reporter_dashboards_templates')).to include('source_template_id', 'source_digest')
      expect(index_named('index_rd_templates_on_source_template_id')['unique']).to be(true)
    end
  end

  # ---------------------------------------------------------------------------
  # §7: "append-only"
  # ---------------------------------------------------------------------------
  describe 'the template version trail (FR-21)' do
    it 'has created_at and NO updated_at' do
      # The absence is the mechanism. A row that can be updated is not an audit trail, and
      # a schema offering an `updated_at` invites the first person in a hurry to write one.
      names = column_names('reporter_dashboards_template_versions')

      expect(names).to include('created_at')
      expect(names).not_to include('updated_at')
    end

    it 'records a digest of the content it stores' do
      expect(column_names('reporter_dashboards_template_versions')).to include('content', 'content_digest')
    end
  end

  # ---------------------------------------------------------------------------
  # §7: "opt-in with a mandatory TTL and a purge task"
  # ---------------------------------------------------------------------------
  describe 'the document store' do
    it 'makes expires_at NOT NULL, because that is how "mandatory" is said in a schema' do
      expires = column('reporter_dashboards_documents', 'expires_at')

      expect(expires['type']).to eq('datetime')
      expect(expires['null']).to be(false),
                                 '§7: "Persistence is opt-in with a mandatory TTL … That converts ' \
                                 'an unmanaged indefinite store into off-by-default, bounded-when-on." ' \
                                 'A nullable expiry IS the unmanaged indefinite store.'
    end

    it 'indexes the column the purge task scans' do
      expect(index_named('index_rd_documents_on_expires_at')).not_to be_nil
    end

    it 'records the identity the content was rendered as (FR-45, FR-47)' do
      expect(column_names('reporter_dashboards_documents')).to include('rendered_as_user_id')
    end

    it 'records the engine stamp FR-27 requires' do
      expect(column_names('reporter_dashboards_documents'))
        .to include('engine', 'engine_version', 'render_duration_ms', 'correlation_id')
    end
  end

  # ---------------------------------------------------------------------------
  # The defect the first real migration run found
  # ---------------------------------------------------------------------------
  describe 'index names' do
    it 'keeps every index name inside the tighter engine limit' do
      # PostgreSQL truncates identifiers at 63 characters and MySQL at 64. The derived name
      # for `[:project_id, :visibility]` on `reporter_dashboards_templates` is 64, so the
      # first run of migration 002 aborted on PostgreSQL — and would have SUCCEEDED on
      # MySQL. A plugin that installs on one engine and refuses on another, decided by the
      # length of a column name.
      too_long = indexes.select { |i| i['name'].length > 62 }
                        .map { |i| "#{i['name']} (#{i['name'].length})" }

      expect(too_long).to eq([])
    end

    it 'names every index on a new table explicitly rather than relying on the derivation' do
      derived = indexes.reject { |i| i['explicit_name'] }
                       .reject { |i| i['table'] == 'reporter_project_tabs' }
                       .map { |i| "#{i['table']}: #{i['name']}" }

      expect(derived).to eq([]),
                         'A derived name is a length nobody chose. reporter_project_tabs is ' \
                         'excluded because migration 001 predates this rule and its derived ' \
                         'name is 52 characters — changing it would rename an index on every ' \
                         'installed database for no benefit.'
    end
  end
end
