# frozen_string_literal: true

module RedmineReporterDashboards
  # A report template — the owned replacement for the base plugin's `ReportTemplate`.
  #
  # --- WHY THIS CLASS IS NAMESPACED, AND WHY THAT IS THE POINT OF T-22 ---
  #
  # `technical-spec.md`: "Both plugins define `Report`, `ReportTemplate`,
  # `ReportSchedule` at **top level**, so there is no 'install alongside and compare' path
  # today. Namespaced classes + new tables mean **both plugins can be installed
  # simultaneously**, which turns the riskiest single event in the project from a leap of
  # faith into a comparison. Decisive."
  #
  # So the namespace is load-bearing, not tidiness. `spec/migrations/schema_contract_spec.rb`
  # asserts that no model this plugin ships takes a top-level constant.
  #
  # --- WHY `self.table_name` IS SET BY HAND ---
  #
  # Rails would derive `redmine_reporter_dashboards_templates` from the namespaced class.
  # The table is `reporter_dashboards_templates`, because that is the name §7 gives it and
  # because the prefix an operator sees in `\dt` should match the plugin's own tables
  # (`reporter_project_tabs`) rather than its Ruby module.
  #
  # --- WHY THERE IS NO `enum` ANYWHERE IN THIS PLUGIN'S MODELS ---
  #
  # `enum` has changed signature three times inside this support span, and the base plugin
  # is broken on Redmine 7.0 for exactly that reason: `test/test_helper.rb` records that
  # merely REFERENCING reporter's `ReportTemplate` raises on Rails 8.1, because Rails 8.0
  # made `enum`'s first argument positional. Redmine core does not use `enum` for
  # `Query#visibility` either — it uses constants plus `validates :inclusion`
  # (`app/models/query.rb:259-274`). Copying core costs nothing, needs no `compat/enum.rb`
  # shim, and cannot break the same way.
  class Template < RedmineReporterDashboards::Compat.base_record
    include Redmine::I18n

    self.table_name = 'reporter_dashboards_templates'

    # Redmine's own three values and integers, from `app/models/query.rb:259-261`, so an
    # administrator meets ONE concept rather than two (technical-spec.md).
    #
    # **Finding S-4, settled by T-23.** The specs called the third value "project"; core
    # calls it PUBLIC and labels it *"to any users"* (`config/locales/en.yml:1076`). The
    # integer and the semantics were always core's — only the prose differed — and the
    # prose is now corrected in both documents. The labels this plugin shows are core's
    # own three keys (`label_visibility_private` / `_roles` / `_public`), so an
    # administrator reads the identical words on the template form and on the saved-query
    # form, already translated in every locale Redmine ships.
    VISIBILITY_PRIVATE = 0
    VISIBILITY_ROLES   = 1
    VISIBILITY_PUBLIC  = 2
    VISIBILITIES = [VISIBILITY_PRIVATE, VISIBILITY_ROLES, VISIBILITY_PUBLIC].freeze

    # The permission that lets somebody see a template at all. Named once: it is used by
    # the scope, by `#visible?`, and by `Project.allowed_to_condition`, and three
    # spellings of one permission name is three chances to guard nothing.
    VIEW_PERMISSION = :view_reporter_dashboards_reports

    # The two axes reporter's single `type` conflated — see migration 002's comment.
    SOURCES     = %w[issues time_entries].freeze
    OUTPUTS     = %w[per_record combined].freeze
    ORIENTATIONS = %w[portrait landscape].freeze
    PAGE_SIZES   = %w[A4 A3 A5 Letter Legal Tabloid].freeze

    # "top,right,bottom,left" in millimetres. Anchored, and each field bounded to three
    # digits: a page is not 4 000 mm wide, and an unbounded number here reaches the render
    # engine's own argument parser.
    MARGINS_FORMAT = /\A\d{1,3},\d{1,3},\d{1,3},\d{1,3}\z/

    belongs_to :project, optional: true
    belongs_to :author, class_name: 'User', optional: true

    has_many :versions,
             -> { order(created_at: :desc, id: :desc) },
             class_name: 'RedmineReporterDashboards::TemplateVersion',
             foreign_key: 'template_id',
             dependent: :delete_all,
             inverse_of: :template
    has_many :schedules,
             class_name: 'RedmineReporterDashboards::Schedule',
             foreign_key: 'template_id',
             dependent: :destroy,
             inverse_of: :template
    # NULLIFY, not destroy, and the difference is deliberate. A stored document is a frozen
    # SNAPSHOT — bytes that were already produced and may already have been shared (§7b.1).
    # Destroying it with the template would revoke a link somebody holds, silently, as a side
    # effect of an unrelated edit; leaving `template_id` dangling would point at a row that no
    # longer exists. Nullifying keeps the document and forgets which template made it, which
    # is what actually happened. Its own `expires_at` still bounds it, so nothing becomes
    # immortal by being orphaned.
    #
    # T-28 REVISITS THE SECOND HALF OF THAT ARGUMENT, because it stopped being true the
    # moment share links existed. *"Destroying it with the template would revoke a link
    # somebody holds"* — but `has_many :share_links` is `dependent: :destroy` (deleting a
    # report is the most emphatic revocation there is, and a test asserts it), so by the time
    # this runs there is no link left to revoke. The bytes are simply unreachable.
    #
    # So the ROW is still kept — an audit that can answer "a document existed here" is the
    # thing `nullify` was protecting — and the BYTES are purged, by `purge_orphaned_snapshots`
    # below. Before T-28's purge task the closing sentence above ("its own `expires_at` still
    # bounds it") described a bound nothing enforced; it is true now, and this makes the wait
    # unnecessary for the one case where nothing could ever read them again.
    has_many :documents,
             class_name: 'RedmineReporterDashboards::Document',
             foreign_key: 'template_id',
             dependent: :nullify,
             inverse_of: :template

    # `prepend: true` so it runs BEFORE the `dependent:` callbacks, while `documents` still
    # resolves to this template's rows.
    before_destroy :purge_orphaned_snapshots, prepend: true

    # T-28 — share links. `dependent: :destroy` and NOT `:nullify`, which is the opposite
    # of the two associations below it, so the difference is worth stating.
    #
    # A `Document` and a `MailSend` are records of something that HAPPENED and must outlive
    # the template. A share link is a live GRANT: it authorises somebody to fetch this
    # template's output, and a grant whose subject no longer exists must not keep working.
    # Destroying the template is the most emphatic revocation there is, and leaving links
    # behind would mean deleting a report quietly failed to un-share it.
    has_many :share_links,
             class_name: 'RedmineReporterDashboards::ShareLink',
             foreign_key: 'template_id',
             dependent: :destroy,
             inverse_of: :template

    # Build H1 — what readers remembered inside this template's blocks. `:delete_all`: a
    # remembered layout means nothing without the template it was a layout of, and there
    # is no callback on the rows to run.
    has_many :user_states,
             class_name: 'RedmineReporterDashboards::UserState',
             foreign_key: 'template_id',
             dependent: :delete_all,
             inverse_of: :template

    # T-32 — the ad-hoc mail audit, and `:nullify` for exactly the reason above one
    # sentence stronger. A document is a thing; an audit row is a RECORD OF SOMETHING THAT
    # HAPPENED, and deleting a template must not be able to delete the evidence that it
    # mailed sixty people last Tuesday. `template_name` and `source` are copied onto the
    # row for the same reason, so nullifying the reference costs the audit nothing.
    #
    # `MailSend#belongs_to :template` is `optional: true` because of this: after a
    # template is destroyed the row is legitimately parentless and must still validate.
    has_many :mail_sends,
             class_name: 'RedmineReporterDashboards::MailSend',
             foreign_key: 'template_id',
             dependent: :nullify,
             inverse_of: :template

    # The same shape as Redmine's `Query` (`app/models/query.rb:265`), including the
    # join-table name being stated rather than derived — Rails would derive
    # `reporter_dashboards_templates_roles` correctly here, but the derivation depends on
    # alphabetical ordering of two class names and would silently change if either were
    # renamed.
    has_and_belongs_to_many :roles,
                            join_table: 'reporter_dashboards_templates_roles',
                            foreign_key: 'template_id',
                            association_foreign_key: 'role_id'

    # Trusted templates (migration 014): the trust history, and who pinned the current trust.
    has_many :trust_events,
             -> { order(created_at: :desc, id: :desc) },
             class_name: 'RedmineReporterDashboards::TrustEvent',
             foreign_key: 'template_id',
             dependent: :delete_all,
             inverse_of: :template
    belongs_to :trusted_by, class_name: 'User', optional: true

    # LENGTHS ARE VALIDATED ON EVERY STRING COLUMN, and that is a cross-engine requirement
    # rather than politeness. `t.string` is `character varying` with NO limit on PostgreSQL
    # and `varchar(255)` on MySQL and MariaDB, so an over-long value VALIDATES AND SAVES on
    # one engine and raises `ActiveRecord::ValueTooLong` on the other — a form that works in
    # development and 500s in production, decided by the database somebody chose.
    MAX_STRING = 255

    validates :name, presence: true, length: { maximum: MAX_STRING }
    validates :engine_hint, :source_digest, length: { maximum: MAX_STRING }, allow_nil: true
    validates :author_id, presence: true
    validates :visibility, inclusion: { in: VISIBILITIES }
    validates :source, inclusion: { in: SOURCES }
    validates :output, inclusion: { in: OUTPUTS }
    validates :orientation, inclusion: { in: ORIENTATIONS }
    validates :page_size, inclusion: { in: PAGE_SIZES }
    validates :margins, format: { with: MARGINS_FORMAT }, allow_blank: true
    # Guarded, because the columns are migration 011's and a validation reads the attribute
    # whether or not it exists (§7 rule 5).
    validates :page_header, :page_footer, length: { maximum: MAX_STRING },
                                          if: -> { self.class.page_furniture_supported? }
    validate :page_furniture_parses, if: -> { self.class.page_furniture_supported? }
    validate :text_fits_its_column
    # Redmine's own rule for a roles-visible query (`app/models/query.rb:276-278`): a
    # visibility of ROLES with no roles named is not "visible to nobody", it is a form
    # somebody filled in wrong. The message is assembled from the two core keys core
    # itself uses, so it is already translated in all nine locales and reads identically
    # to the one an administrator sees on the saved-query form.
    validate :roles_present_when_visible_to_roles
    validate :extra_lists_well_formed, if: -> { self.class.extra_lists_supported? }

    # Mirrors `Query`'s `after_save` (`app/models/query.rb:280-284`) — and then closes a hole
    # in it, deliberately.
    #
    # Core clears the role list only when `saved_change_to_visibility?`. That misses CREATE:
    # `Template.create!(visibility: VISIBILITY_PRIVATE, roles: [r])` never marks `visibility`
    # dirty, because 0 is the column default — so the join row is written and survives. It is
    # inert while the template is private, and it goes LIVE the moment somebody switches the
    # template to ROLES, granting a role nobody chose in that edit. The review of T-36
    # demonstrated it.
    #
    # So the condition is "the visibility is not ROLES and there are roles", which subsumes
    # core's case. The extra cost is one `EXISTS` on a save that changed nothing else, and
    # the divergence is written down here rather than left for a reader to notice.
    after_save :clear_roles_unless_visible_to_roles
    # After the roles: the digest covers them, and the line above can still change them.
    after_save :settle_trust, if: -> { self.class.trust_supported? }

    def visibility_private?
      visibility == VISIBILITY_PRIVATE
    end

    def visibility_roles?
      visibility == VISIBILITY_ROLES
    end

    def visibility_public?
      visibility == VISIBILITY_PUBLIC
    end

    # ------------------------------------------------------------------------------
    # VISIBILITY — T-23. Core's shape, deliberately, down to the SQL.
    #
    # --- WHY THE ACTOR IS A REQUIRED ARGUMENT AND NOT `User.current` ---
    #
    # `Query.visible(*args)` defaults to `User.current` (`app/models/query.rb:384`) and
    # this one refuses to. INV-1 is the invariant this project loses most easily, and a
    # default argument is exactly how: a caller that forgets gets a plausible answer for
    # whoever happens to be logged in, which in a scheduled run at 06:00 is the Anonymous
    # user and in a preview is the author. A missing argument here is an ArgumentError at
    # the call site instead.
    #
    # --- WHY THE SQL IS COPIED RATHER THAN IMPROVED ---
    #
    # HANDOVER §1 records that MySQL 8 evaluates `projects.<col> IN (SELECT …)` inside a
    # LEFT JOIN's ON clause as TRUE (finding E-1) — an entitlement check written that way
    # passes for everyone, on that engine only. The rule that came out of it is: copy
    # Redmine's shape rather than inventing an equivalent one.
    #
    # This is `Query.visible`'s body (`redmine/app/models/query.rb:377`) with the view
    # permission and the join table substituted, and **one deliberate divergence in the
    # admin arm**, argued where it happens. The first version of this comment claimed
    # "and nothing else" while the roles arm was in fact two clauses short of core's —
    # a false statement about a security-bearing query is worse than no comment, because
    # it is what the next reader checks instead of the SQL. If you change this method,
    # re-diff it against core and re-write this paragraph.
    #
    # **NOT COVERED BY ANY MySQL OR MariaDB RUN** — finding S-9's shape exactly. This is
    # hand-written SQL with an EXISTS subquery and it executes only in the `minitest` job,
    # which is PostgreSQL only. Recorded rather than implied.
    # The byte capacity the database reports for a `text` column: 65 535 on MySQL/MariaDB,
    # nil (unbounded) on PostgreSQL. See #text_fits_its_column.
    def self.text_column_limit(name)
      columns_hash[name.to_s]&.limit
    end

    # What a project's template list shows: the templates this actor may see, in this project
    # and the global ones, by name. ONE definition for the two places that print the list
    # (`templates#index` and the project settings tab), so they cannot disagree about it.
    def self.listed(project, user)
      visible(user).where(project_id: [nil, project.id]).preload(:author, :project).order(:name, :id)
    end

    def self.visible(user)
      raise ArgumentError, 'Template.visible needs an actor (INV-1)' if user.nil?

      base = Project.allowed_to_condition(user, VIEW_PERMISSION)
      scope = joins("LEFT OUTER JOIN #{Project.table_name} ON " \
                    "#{table_name}.project_id = #{Project.table_name}.id")
              .where("#{table_name}.project_id IS NULL OR (#{base})")

      if user.admin?
        # THE ONE PLACE THIS DELIBERATELY DIVERGES FROM `Query.visible`, and the
        # divergence was found by a test rather than chosen in the abstract.
        #
        # Core's admin arm is `visibility <> PRIVATE OR user_id = ?`, so an administrator's
        # query LIST hides other people's private queries while `Query#visible?` answers
        # `true if user.admin?` for the same row. The two disagree, and core can afford it
        # because a saved query is cheap to reach another way.
        #
        # Here they must not, because `#editable_by?` also answers `true` for an
        # administrator: with core's arm an admin could edit and DELETE a template that
        # their own index does not list and whose page 404s. A list that hides rows the
        # same person may destroy is a worse surprise than a longer list, so an
        # administrator sees every template in the project — which is what the predicate,
        # the editability rule and Redmine's own "admin bypasses permissions" all already
        # say.
        scope
      elsif user.memberships.any?
        # ALL FOUR LINES OF CORE'S EXISTS SUBQUERY, and the two that were missing were a
        # cross-project leak. The independent review of T-23 found it, and it is worth
        # writing down because the shape is so plausible:
        #
        #   the `projects` join       an ARCHIVED project's roles stop counting
        #   `templates.project_id
        #    = m.project_id`          the membership that satisfies the role must be a
        #                             membership OF THIS TEMPLATE'S PROJECT
        #
        # Without the second line, a user who is a Manager in an unrelated project B and
        # merely a Reporter in project A satisfied a ROLES-visible template in A that
        # named Manager — the `EXISTS` matched through their membership in B. `#visible?`
        # asks `roles_for_project(project)` and correctly said no, so the index listed a
        # template whose page then 404'd: a disclosure AND the scope/predicate divergence
        # the matrix test exists to prevent.
        scope.where(
          "#{table_name}.visibility = ?" \
          " OR (#{table_name}.visibility = ? AND EXISTS (SELECT 1" \
          " FROM reporter_dashboards_templates_roles tr" \
          " INNER JOIN #{MemberRole.table_name} mr ON mr.role_id = tr.role_id" \
          " INNER JOIN #{Member.table_name} m ON m.id = mr.member_id AND m.user_id = ?" \
          " INNER JOIN #{Project.table_name} p ON p.id = m.project_id AND p.status <> ?" \
          " WHERE tr.template_id = #{table_name}.id" \
          " AND (#{table_name}.project_id IS NULL" \
          " OR #{table_name}.project_id = m.project_id)))" \
          " OR #{table_name}.author_id = ?",
          VISIBILITY_PUBLIC, VISIBILITY_ROLES, user.id, Project::STATUS_ARCHIVED, user.id
        )
      elsif user.logged?
        scope.where("#{table_name}.visibility = ? OR #{table_name}.author_id = ?",
                    VISIBILITY_PUBLIC, user.id)
      else
        # ANONYMOUS HAS NO `author_id` TO MATCH, and writing one would be a hole rather
        # than a shortcut: `User.anonymous.id` is a real row id, so a template authored
        # by the anonymous user — which nothing can create, but a database restore or a
        # user deletion could produce — would become visible to every unauthenticated
        # visitor. Public only.
        scope.where("#{table_name}.visibility = ?", VISIBILITY_PUBLIC)
      end
    end

    # The per-record answer. Not derived from the scope, and the duplication is core's
    # too (`Query#visible?`, `app/models/query.rb:412`): a scope answers "which rows may
    # this actor see" in SQL and this answers "may this actor see THIS row" in Ruby, and
    # a controller holding one record must not have to run a query to find out.
    #
    # A test asserts the two agree over a fixed matrix of actors and templates, because
    # two implementations of one rule is exactly the shape that drifts.
    def visible?(user)
      return false if user.nil?
      return true if user.admin?
      return false unless project.nil? || user.allowed_to?(VIEW_PERMISSION, project)
      # THE SCOPE'S `OR templates.author_id = ?` ARM, SAID HERE TOO.
      #
      # It applies to every visibility over there, and this predicate used to answer it
      # only inside the PRIVATE branch. On a PROJECT template that could not diverge: the
      # scope's author arm sits inside `Project.allowed_to_condition`, which is the same
      # gate the line above is, so an author who lost the view permission was refused by
      # both. A GLOBAL template has no such gate — `.visible` lets `project_id IS NULL`
      # through unconditionally — so the arm became reachable the moment T-45 started
      # listing global templates, and the author of a global ROLES template naming a role
      # they do not hold was listed-but-404'd. Measured by the agreement matrix once it
      # had a global row.
      return true if authored_by?(user)

      case visibility
      when VISIBILITY_PUBLIC
        true
      when VISIBILITY_ROLES
        # `user.roles_for_project` answers the built-in Non-member / Anonymous role for a
        # non-member, so this is not "any role" — it is the roles this user actually holds
        # here, intersected with the ones the author named.
        # `(a & b).any?` AND NOT `a.intersect?(b)`, which is what core writes
        # (`app/models/query.rb:422`). `Array#intersect?` is Ruby 3.1, this plugin
        # declares a 2.7 floor, and `.codex/check_ruby_floor.sh` is a CI job — so copying
        # core's line verbatim was a real regression on the two oldest supported Rubies.
        # Same answer, same cost at these list sizes.
        #
        # --- AND THE GLOBAL CASE, WHICH USED TO ANSWER `false` FOR EVERYBODY ---
        #
        # This line read `project ? … : false`, so a PROJECT-LESS template restricted to
        # roles was visible to nobody but an administrator — while the scope above matched
        # it for any holder of one of those roles in any non-archived project, through the
        # `templates.project_id IS NULL` disjunct in its `EXISTS`. Two implementations of
        # one rule, disagreeing, which is the exact thing the agreement matrix exists to
        # catch and did not, because the matrix had no global + ROLES row.
        #
        # Before T-45 the divergence could not bite: `#index` filtered on the project id, so
        # a global template was never listed. T-45 made the index use the scope, and the
        # result was a disclosure — a member holding the named role anywhere saw the
        # template's name, description, output and orientation in the list and got a 404 on
        # its page. An independent review found it.
        #
        # THE SCOPE'S READING IS THE ONE KEPT, for two reasons. It is what a global template
        # restricted to roles can usefully mean at all — there is no project to hold a role
        # in, so "holds this role somewhere" is the only non-empty answer — and it is what
        # the import advice walks an operator into: `import/import_report.rb` tells them to
        # open each imported template and set *visible to these roles only*, and imported
        # templates are global in the ordinary case. The alternative reading, "a global
        # roles template is nobody's", would make that instruction a trap.
        project ? (user.roles_for_project(project) & roles).any? : global_roles_match?(user)
      else
        # `authored_by?` AND NOT `author_id == user.id`, because the second one matches
        # for the ANONYMOUS user. `User.anonymous` is a real row with a real id, so a
        # template whose `author_id` happens to be it — nothing can create one, but a
        # database restore or a user deletion can produce one — would become visible to
        # every unauthenticated visitor. The scope's anonymous arm never matched on
        # authorship; this one did, and the two disagreeing is what the agreement matrix
        # caught.
        authored_by?(user)
      end
    end

    # --- EDITING: TWO PERMISSIONS, AND THE SECOND ONE IS THE INTERESTING ONE ---
    #
    # `edit_reporter_dashboards_templates` edits anything in the project.
    # `edit_own_reporter_dashboards_templates` edits what you authored, and "own" is
    # `author_id`, never "a template you can see" or "a private template". A template
    # somebody else authored and made public is emphatically not yours to rewrite —
    # rewriting it changes code that runs server-side under everyone else's report.
    #
    # `authored_by?` is separate from the permission test so the functional suite can
    # assert the case that looks right until it is tried: a holder of `edit_own_…`
    # against a template with a different author.
    def authored_by?(user)
      !user.nil? && user.logged? && author_id == user.id
    end

    # THE PREDICATE HALF OF THE SCOPE'S `templates.project_id IS NULL` DISJUNCT.
    #
    # Written to mirror that `EXISTS` line for line, because the whole defect this fixes was
    # two implementations of one rule drifting apart:
    #
    #   the `EXISTS` subquery                    this method
    #   `m.user_id = ?`                          `user.memberships`
    #   `p.status <> Project::STATUS_ARCHIVED`   the `status` guard below
    #   `tr.template_id = templates.id`          `named` — the roles this template names
    #
    # `preload` and not `includes`: there is no condition on the joined tables, so a join
    # would be two extra tables in one query for no filtering, and `member.roles` would
    # still be loaded per row. This costs two queries regardless of how many memberships the
    # actor has, which is the property FR-48 asks for — a controller may call this per row
    # of a list.
    def global_roles_match?(user)
      return false unless user.logged?

      named = roles.map(&:id)
      return false if named.empty?

      user.memberships.preload(:roles, :project).any? do |member|
        project = member.project
        next false if project.nil? || project.status == ::Project::STATUS_ARCHIVED

        member.roles.any? { |role| named.include?(role.id) }
      end
    end

    def editable_by?(user)
      return false if user.nil?
      return true if user.admin?
      # A template with no project is admin-only by construction: Redmine has no role
      # grant outside a project, so there is nothing to check a permission against
      # (technical-spec.md §4.1, "Deliberately not permissions").
      return false if project.nil?

      return true if user.allowed_to?(:edit_reporter_dashboards_templates, project)

      authored_by?(user) &&
        user.allowed_to?(:edit_own_reporter_dashboards_templates, project)
    end

    # UX-04 — WHAT A MOVE WOULD STRAND. Schedules and share links belong to a project and
    # resolve their template among that project's own and the global ones, so a template
    # moved to another project would leave them pointing at a template they can no longer
    # use. Answers `{schedules: n, share_links: n}` for those outside `target` (a Project,
    # or nil for "for all projects", where nothing is stranded). The move is refused while
    # either is non-zero, rather than the rows being moved or cut loose silently.
    #
    # Dashboard blocks count too (independent review): a report block resolves its template
    # among its own project's and the global ones (`WidgetReport.templates_for`), so a block
    # in a project the template leaves would fall back to its settings form.
    def move_blockers(target)
      return { schedules: 0, share_links: 0, blocks: 0 } if target.nil?

      { schedules: schedules.where.not(project_id: target.id).count,
        share_links: share_links.live.where.not(project_id: target.id).count,
        blocks: self.class.dashboard_block_counts([self], outside_project_id: target.id)[id].to_i }
    end

    # HOW MANY PROJECT DASHBOARD BLOCKS USE EACH OF `templates`, as Administration -> Reports
    # shows it (Build G) and a move checks it (UX-04). With `outside_project_id`, only blocks
    # on dashboards of other projects.
    #
    # The reference lives inside the YAML `settings` of `reporter_project_tabs`
    # (`settings[block][:report_template_id]`, the key `WidgetReport` reads), so SQL cannot
    # group it. The tabs whose settings mention the key are read in batches; a block counts
    # when it is still on its tab's layout, is a report block (`WidgetReport.source_for`),
    # and names a template the widget would actually resolve there: a global one, or one of
    # the tab's own project (`WidgetReport.templates_for` scopes to `[nil, project]`). The
    # cost grows with the number of dashboard tabs in the installation, not with issues.
    # My-page widgets live in each user's preferences and are not counted here.
    def self.dashboard_block_counts(templates, outside_project_id: nil)
      return {} if templates.empty?

      projects = templates.to_h { |template| [template.id, template.project_id] }
      counts = Hash.new(0)
      tabs = ::ReporterProjectTab.where('settings LIKE ?', '%report_template_id%')
      tabs = tabs.where.not(project_id: outside_project_id) if outside_project_id
      tabs.find_each do |tab|
        settings = tab.settings || {}
        tab.block_rows.flatten.each do |block|
          next if ::RedmineReporterDashboards::WidgetReport.source_for(block).nil?

          template_id = block_template_id(settings[block] || settings[block.to_sym])
          next unless template_id && projects.key?(template_id)
          next unless projects[template_id].nil? || projects[template_id] == tab.project_id

          counts[template_id] += 1
        end
      end
      counts
    end

    def self.block_template_id(block_settings)
      return nil unless block_settings.respond_to?(:[])

      raw = (block_settings[:report_template_id] || block_settings['report_template_id']).to_s
      raw.match?(/\A\d+\z/) ? raw.to_i : nil
    end
    private_class_method :block_template_id

    # Deleting is the same grant as editing — §4.1's rows say "Edit **and delete**" for
    # both. An alias would hide that this is a decision; a method saying so does not.
    def deletable_by?(user)
      editable_by?(user)
    end

    # Whether this actor may give the template a visibility wider than themselves. The
    # same question `manage_public_queries` answers for a saved query, and the reason the
    # column exists at all (§4.1, row 9).
    def visibility_editable_by?(user)
      return false if user.nil?
      return true if user.admin?
      return false if project.nil?

      user.allowed_to?(:manage_public_reporter_dashboards_templates, project)
    end

    # Whether the running database actually has the column. §7 rule 5: a user who rolls
    # the PLUGIN back one minor version while keeping the schema — or forward without
    # migrating — must not crash. Asked through `Compat` so the answer is in one place and
    # `compat_size.sh` can see it.
    def self.engine_hint_supported?
      RedmineReporterDashboards::Compat.column_present?(table_name, :engine_hint)
    end

    # Reads nil rather than raising when the column is absent. This is the whole point of
    # rule 5: "cheap, and it converts a support incident into a degraded feature".
    def engine_hint_or_nil
      self.class.engine_hint_supported? ? self[:engine_hint] : nil
    end

    # T-30's opt-in, read the same way and for the same reason (§7 rule 5). The column
    # arrives in migration 008, so an install one minor behind does not have it — and the
    # answer there is `false`, which is both the safe answer and the column's own default,
    # so a rolled-back install behaves exactly as it did before the feature existed.
    def self.failure_document_supported?
      RedmineReporterDashboards::Compat.column_present?(table_name, :failure_document)
    end

    # `!!` rather than the raw column: a nil in the column (an install that migrated but
    # whose row predates the default) must read as OFF. FR-59 says default off, and
    # "nil is falsey in Ruby" is not the same claim as "this predicate answers false".
    def failure_document?
      return false unless self.class.failure_document_supported?

      self[:failure_document] ? true : false
    end

    # Migration 011's two columns, read like `failure_document` (§7 rule 5): an install one
    # minor behind has no column, and the answer there is nil, which is also "no furniture".
    def self.page_furniture_supported?
      RedmineReporterDashboards::Compat.column_present?(table_name, :page_header) &&
        RedmineReporterDashboards::Compat.column_present?(table_name, :page_footer)
    end

    def page_header_or_nil
      self.class.page_furniture_supported? ? self[:page_header] : nil
    end

    def page_footer_or_nil
      self.class.page_furniture_supported? ? self[:page_footer] : nil
    end

    # --- BUILD H2: EXTRA LISTS (migration 013) ---
    #
    # Read through `Compat.column_present?` like 008's and 011's columns (§7 rule 5): an
    # install one migration behind has no lists and no section on the form, and nothing
    # raises. `ExtraLists` owns the shape; the model owns storage and validation.
    def self.extra_lists_supported?
      RedmineReporterDashboards::Compat.column_present?(table_name, :extra_lists)
    end

    # The declared lists, as `ExtraLists::List`, in the author's order. Always an Array.
    def extra_lists
      return [] unless self.class.extra_lists_supported?

      RedmineReporterDashboards::ExtraLists.parse(self[:extra_lists])
    end

    # Accepts what the form posts (a hash of rows, or an array), what a bundle carries (an
    # array of `{name, label}`) and what a spec writes. Blank rows are dropped; the rest is
    # stored as given and VALIDATED on save, so an author sees their own typo back rather
    # than having it silently corrected.
    def extra_lists=(value)
      return unless self.class.extra_lists_supported?

      self[:extra_lists] = RedmineReporterDashboards::ExtraLists.dump(
        RedmineReporterDashboards::ExtraLists.parse(value)
      )
    end

    def extra_list_names
      extra_lists.map(&:name)
    end

    # ------------------------------------------------------------------ trusted templates

    # Set by a controller, after it checked `Trust.may_trust?`, when the person saving ticked
    # "Stays trusted" and confirmed the changes: the save then re-pins the trust instead of
    # revoking it. Never set from params.
    attr_accessor :keep_trust_by

    def self.trust_supported?
      RedmineReporterDashboards::Compat.column_present?(table_name, :trusted_digest)
    end

    def trust_digest
      RedmineReporterDashboards::Trust.digest(self)
    end

    # A trust was recorded and not revoked. Whether it still holds is `trusted?`.
    def trust_stored?
      self.class.trust_supported? && self[:trusted_digest].present?
    end

    # A TEMPLATE THAT WAS TRUSTED IS AN INTERFACE, NOT A REPORT (Jan, 2026-12-19): it is never
    # made into a PDF, mailed, scheduled or shared by link. It stays one while its trust is not
    # in force, also after a change removed the trust (`revoke_trust!` keeps `trusted_by_id`
    # then); only removing the trust by hand makes it a report again. With the trusted-templates
    # setting off a recorded trust is ignored, not deleted, so the template is a report.
    def interface?
      RedmineReporterDashboards::Trust.enabled? && trust_recorded?
    end

    # A trust was given and not removed by hand, whether or not it still matches.
    def trust_recorded?
      trust_stored? || (self.class.trust_supported? && self[:trusted_by_id].present?)
    end

    # The recorded trust still matches the template as it is now. Says nothing about the
    # setting or the reader; `Trust.frame_mode` asks those.
    def trusted?
      trust_stored? && ActiveSupport::SecurityUtils.secure_compare(self[:trusted_digest], trust_digest)
    end

    # What a screen frame asks: the trust matches and whoever gave it still may. Remembered
    # for the instance, because a page asks once per section and the answer cannot change
    # while it renders; `reload` and a save forget it.
    def trust_in_force?
      return @trust_in_force if defined?(@trust_in_force)

      @trust_in_force = trusted? && RedmineReporterDashboards::Trust.may_trust?(self, trusted_by)
    end

    def reload(*)
      remove_instance_variable(:@trust_in_force) if defined?(@trust_in_force)
      super
    end

    def trusted_version
      return nil unless trust_stored? && self[:trusted_version_id]

      RedmineReporterDashboards::TemplateVersion.find_by(id: self[:trusted_version_id], template_id: id)
    end

    # Pins the trust to the template as it is now. `update_columns`: trusting changes nothing
    # in the template, so it is no version, no `updated_at` and no revocation.
    def trust!(user)
      pin_trust!(user, 'trusted')
    end

    # A change or a move (`reason` other than 'manual') keeps `trusted_by_id`, so the template
    # stays an interface (`interface?`) until somebody removes the trust by hand.
    def revoke_trust!(user, reason = 'manual')
      return false unless trust_recorded?

      remove_instance_variable(:@trust_in_force) if defined?(@trust_in_force)
      transaction do
        record_trust_event(user, 'revoked', reason: reason)
        update_columns(trusted_digest: nil, trusted_at: nil, trusted_version_id: nil,
                       trusted_by_id: reason == 'manual' ? nil : self[:trusted_by_id])
      end
      true
    end

    # The two texts as `PageFurniture` for a `DocumentRequest`, nil for "none". `values`
    # resolves `{{project}}` and `{{template}}`. A text that no longer parses (a token set
    # narrowed by a later release, a row written around validation) yields nil rather
    # than raising: a missing footer is a degraded report, a 500 is no report.
    def page_header_furniture(values = {})
      furniture_from(page_header_or_nil, values)
    end

    def page_footer_furniture(values = {})
      furniture_from(page_footer_or_nil, values)
    end

    private

    def pin_trust!(user, action)
      remove_instance_variable(:@trust_in_force) if defined?(@trust_in_force)
      digest = trust_digest
      version = RedmineReporterDashboards::TemplateVersion
                .where(template_id: id, content_digest: RedmineReporterDashboards::TemplateVersion.digest_for(content))
                .order(created_at: :desc, id: :desc).pick(:id)
      transaction do
        update_columns(trusted_digest: digest, trusted_by_id: user&.id, trusted_at: Time.zone.now,
                       trusted_version_id: version)
        record_trust_event(user, action, digest: digest)
      end
      true
    end

    def record_trust_event(user, action, reason: nil, digest: self[:trusted_digest])
      RedmineReporterDashboards::TrustEvent.create!(
        template_id: id, user_id: (user.id if user&.logged?), action: action, reason: reason,
        digest: digest, version_id: self[:trusted_version_id]
      )
    end

    # ANY SAVED CHANGE REVOKES THE TRUST, by whoever, through whichever path: the editor, the
    # bulk edit, a restore, an import. A move always does. Only a save whose controller set
    # `keep_trust_by` (the person may trust and confirmed the changes) keeps it, pinned anew.
    def settle_trust
      keeper = keep_trust_by
      self.keep_trust_by = nil
      remove_instance_variable(:@trust_in_force) if defined?(@trust_in_force)
      reload_trust_columns
      return unless trust_stored?
      return if trusted?

      if saved_change_to_project_id?
        revoke_trust!(User.current, 'moved')
      elsif keeper
        pin_trust!(keeper, 'kept')
      else
        revoke_trust!(User.current, 'changed')
      end
    end

    # The trust as stored NOW: one given after this instance was loaded (`update_columns`
    # moves no `lock_version`) must still be revoked by this save.
    def reload_trust_columns
      columns = %w[trusted_digest trusted_by_id trusted_at trusted_version_id]
      self.class.where(id: id).pick(*columns)&.each_with_index { |value, i| self[columns[i]] = value }
      clear_attribute_changes(columns)
    end

    def furniture_from(text, values)
      RedmineReporterDashboards::Render::PageFurniture.parse(text, values: values)
    rescue ArgumentError => e
      Rails.logger.warn("[template] #{id}: page furniture ignored, #{e.message}") if defined?(Rails) && Rails.logger
      nil
    end

    def page_furniture_parses
      { page_header: page_header, page_footer: page_footer }.each do |attribute, text|
        next if text.to_s.length > MAX_STRING

        begin
          RedmineReporterDashboards::Render::PageFurniture.parse(text)
        rescue RedmineReporterDashboards::Render::PageFurniture::TooManySlots
          errors.add(attribute, l(:error_reporter_template_page_furniture_slots,
                                  max: RedmineReporterDashboards::Render::PageFurniture::MAX_SLOTS))
        rescue RedmineReporterDashboards::Render::PageFurniture::UnknownToken
          tokens = RedmineReporterDashboards::Render::PageFurniture::TEMPLATE_TOKENS
          errors.add(attribute, l(:error_reporter_template_page_furniture_token,
                                  tokens: tokens.map { |t| "{{#{t}}}" }.join(' ')))
        end
      end
    end

    # THE SAME CROSS-ENGINE RULE AS MAX_STRING, for the two `text` columns. No limit on
    # PostgreSQL; TEXT on MySQL and MariaDB, which holds 65 535 bytes. A longer template
    # validated, then raised ActiveRecord::ValueTooLong on save there — a 500 in the editor,
    # decided by the engine (first full-app run on MariaDB). The limit is asked of the column
    # rather than written down, so PostgreSQL keeps storing templates of any size and a column
    # widened by an administrator is honoured. Measured in bytes, as the engine counts; the
    # message is Rails' own :too_long, as ReporterProjectTab's is. Only a value being changed
    # is measured, so a row stored before this rule (impossible on MySQL anyway) stays savable.
    TEXT_COLUMNS = %w[content description].freeze

    # Build H2. Every message names the list, because the section holds up to five rows and
    # "a name is invalid" would leave the author to guess which. Extra lists feed ISSUE
    # queries, so they are refused on a time-entry template rather than offered pickers
    # whose choices could not match the block's own query picker.
    def extra_lists_well_formed
      lists = extra_lists
      return if lists.empty?

      if source.to_s != 'issues'
        errors.add(:extra_lists, l(:error_reporter_extra_lists_issues_only))
      end
      RedmineReporterDashboards::ExtraLists.errors_for(lists).each do |key, values|
        errors.add(:extra_lists, l(key, **values))
      end
    end

    def text_fits_its_column
      TEXT_COLUMNS.each do |name|
        next unless attribute_changed?(name)

        limit = self.class.text_column_limit(name)
        value = self[name]
        next if limit.nil? || value.nil? || value.bytesize <= limit

        errors.add(name.to_sym, :too_long, count: limit)
      end
    end

    # T-28 — DELETING A REPORT TAKES ITS SNAPSHOTS' BYTES OFF THE DISK, and keeps the rows.
    #
    # Every share link to this template is destroyed by `dependent: :destroy` on the
    # association above, so no snapshot of it can be reached by anybody afterwards. Left
    # alone, the files would sit in `files/` until each document's own TTL expired and the
    # purge task next ran — bounded, but bytes nobody can read and nobody remembers.
    #
    # `purge!` rather than `destroy`: `purged_at` is the difference between "a document
    # existed here and was collected on this date" and "no document ever existed".
    def purge_orphaned_snapshots
      documents.find_each { |document| document.purge! }
      true
    end

    def roles_present_when_visible_to_roles
      return unless visibility == VISIBILITY_ROLES
      return if roles.present?

      errors.add(:base, "#{l(:label_role_plural)} #{l('activerecord.errors.messages.blank')}")
    end

    def clear_roles_unless_visible_to_roles
      return if visibility == VISIBILITY_ROLES
      return if roles.empty?

      roles.clear
    end
  end
end
