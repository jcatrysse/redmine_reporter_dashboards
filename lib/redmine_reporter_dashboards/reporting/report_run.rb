# frozen_string_literal: true

require 'securerandom'

require_relative 'diagnostic'
require_relative '../extra_lists'
require_relative 'attachment_mapper'
require_relative '../charts'
require_relative '../report_document'
require_relative '../liquid/render_context'
require_relative '../liquid/template_renderer'
require_relative '../liquid/execution_policy'
require_relative '../liquid/drops'
require_relative '../render/batch_guard'
require_relative '../render/readiness'
require_relative '../render/page_furniture'
require_relative '../render/asset_binding'
require_relative '../render/document_request'
require_relative '../render/engine_catalogue'
require_relative '../render/registry'
require_relative '../render/renderer'

module RedmineReporterDashboards
  module Reporting
    # Turns a stored template into documents.
    #
    #   phase A  Liquid  template + scope      -> HTML bodies
    #   phase B  render  HTML + page geometry  -> PDF bytes
    #
    # THE CAP SITS IN FRONT OF BOTH. `Render::BatchGuard` owns phase B by construction, and
    # cannot own phase A because phase A is what produces the `DocumentRequest`s it would be
    # handed — so a per-record report over 4 000 issues would render 4 000 Liquid templates
    # and only then be refused. The guard is asked up front (`#cap_refusal`) instead.
    #
    # --- WHY A TEMPLATE FAILURE ABORTS THE WHOLE PER-RECORD RUN ---
    #
    # One template produces every document in a per-record run, so a syntax error in it
    # is not "document 7 is missing", it is "this template does not work". Rendering 6 of
    # 200 and reporting a partial success would hand somebody an export with holes in it
    # and no way to tell which rows are missing. The DEADLINE is the opposite case and is
    # treated the opposite way — `BatchGuard` keeps what is finished, because there the
    # documents that exist are correct.
    class ReportRun
      # THE POLICY'S OWN LIST, NOT A SECOND COPY OF IT — and the copy had already drifted.
      #
      # This used to be `%i[report preview]` while
      # `Liquid::ExecutionPolicy::OUTPUT_CLASSES` has carried `:widget` since T-17. The two
      # are checked at different moments — this constructor refuses an unknown class before
      # anything is counted, the policy refuses one when the renderer is built — so nothing
      # ever compared them, and T-26a's `WidgetReport.render` raised
      # `ArgumentError: :widget is not a report output class` for every template that
      # actually resolved. Measured 2026-08-12 in a booted Redmine 7.0. The commit that
      # introduced that caller reported "OUTPUT_CLASSES accepts :widget" as evidence, which
      # was true of the policy's constant and not of this one.
      #
      # `preview` gets the widget's resource limits deliberately (see `ExecutionPolicy`):
      # an author should feel the limit at the keyboard, not at 06:00 in a scheduled run.
      #
      # Pointing at the policy rather than restating it means the early refusal and the
      # limits it selects cannot disagree again — there is one closed set, and a spec
      # asserts it is the SAME OBJECT rather than two lists that happen to match.
      OUTPUT_CLASSES = ::RedmineReporterDashboards::Liquid::ExecutionPolicy::OUTPUT_CLASSES

      # T-31. What each source is called in a template, and what one record of it is
      # called — the two assign names, so the branch below is a lookup rather than an `if`.
      # A Hash and not two constants because adding a third source should be one line here
      # plus a scope in the controller, which is §7b.4's whole argument for a field.
      SOURCES = {
        'issues' => { collection: 'issues', record: 'issue', drop: :IssuesDrop,
                      record_drop: :IssueDrop },
        'time_entries' => { collection: 'time_entries', record: 'time_entry',
                            drop: :TimeEntriesDrop, record_drop: :TimeEntryDrop }
      }.freeze

      # §9b.2's `preview_max_issues`. A CONSTANT and not a plugin setting: FR-21b makes
      # every capability of the reporting surface a role permission, and the only two
      # settings this plugin has are installation policy about egress and delivery. A cap
      # on how much of a report an author sees while typing is neither — and a setting
      # nobody can justify changing is a setting somebody will change.
      #
      # It is shown in the UI next to the total ("Preview of 50 of 1 284 issues") rather
      # than applied silently, which is INV-4's spirit and §9b.2's requirement.
      PREVIEW_MAX_ISSUES = 50

      # AND A PREVIEW DRAWS ONE DOCUMENT, not fifty.
      #
      # `PREVIEW_MAX_ISSUES` bounds how many ISSUES a preview reads, which is the number
      # §9b.2 asks to be shown. It says nothing about how many DOCUMENTS get drawn, and
      # for a per-record template those are the same number: a preview would have started
      # fifty PDF renders in one synchronous request, bounded only by `BatchGuard`'s
      # five-minute deadline. Any member holding one authoring permission could hold a
      # worker for five minutes, repeatedly, by pressing Preview.
      #
      # One document is also the better preview: what an author is checking is whether
      # THE TEMPLATE works, and the second document tells them nothing the first did not.
      PREVIEW_MAX_DOCUMENTS = 1

      # WHAT THE HTML PATH'S "ENGINE" CAN DO, and it is decided by a CSP rather than by a
      # binary. The report body is rendered into an `srcdoc` iframe under
      # `TemplatesHelper::CONTENT_SECURITY_POLICY`, which is `default-src 'none'; img-src
      # data:` — so `:asset_inline` is not merely the most restrictive model available
      # there, it is the ONLY one that produces a visible image. A URL of any kind is
      # blocked by the sandbox and draws blank, which is exactly the defect F-16 exists to
      # remove and which the first version of F-16 left in place on this path.
      HTML_CAPABILITIES = %i[asset_inline].freeze

      # THE RUN-LEVEL BYTE BUDGET. `Assets::Resolver::MAX_TOTAL_BYTES` is 32 MiB and it is
      # PER DOCUMENT. `bind_assets` builds every `DocumentRequest`, each holding its fully
      # inlined body, BEFORE the first one is drawn, so the resident total is documents ×
      # per-document budget: at `BatchGuard`'s default of 50 documents, 1.6 GiB, on a request
      # any member can make.
      #
      # What is counted is the document the ENGINE receives — the wrapped body, with doctype,
      # head and report stylesheet — because the budget exists to bound what is held in memory
      # and posted to an engine.
      #
      # 128 MiB is a ceiling rather than a target: four full-size documents or fifty ordinary
      # ones, and the worst case bounded twelve-fold. A CONSTANT and not a setting, for the
      # reason `Resolver`'s caps are: a safety property is not a preference, and a setting is
      # a thing an operator can be talked into raising.
      #
      # Past it the run is REFUSED, not truncated — half an export is the outcome the
      # per-record abort rule rejects — and `:resource_limit` says so without implicating the
      # engine.
      MAX_RUN_ASSET_BYTES = 128 * 1024 * 1024

      # The install-wide engine choice, as a value DISTINCT from "there is no choice".
      #
      # THE SENTINEL EXISTS BECAUSE `nil` ALREADY MEANS SOMETHING. The Gotenberg adapter's
      # `credential: nil` fell through to the environment, so `Gotenberg.new(credential: nil)`
      # — the exact subject of every security example — silently picked up
      # `RRD_GOTENBERG_USERNAME`: green on a clean laptop, red in the one CI job that exports
      # it, with no way to express "explicitly no credential" at all. This is the same shape
      # one layer up, so a DB-less example can say `engine_preference: nil` and mean it.
      FROM_SETTINGS = :from_settings

      # One document to produce. `record` is nil for a combined report and the one row for
      # a per-record one — an Issue or a TimeEntry, which is why T-31 renamed it from
      # `issue`: a field whose name says issue while holding a time entry is how the next
      # reader concludes the wrong thing about a branch. The correlation id is minted HERE,
      # per document, because FR-58's whole point is that the id in the diagnostics panel
      # is the id in the log line.
      Job = Struct.new(:record, :correlation_id, :label, keyword_init: true)

      # A rendered HTML body, before any engine has seen it.
      #
      # `charts` is the render's `Charts::Collector` and it travels with the body because
      # the BINDING happens later than the render (T-41). `{% chart %}` leaves a
      # placeholder and records a spec; which markup that placeholder becomes depends on
      # whether this run ends in `html_only` or in `with_pdf`, and that is not known while
      # Liquid is running. Re-rendering per output would double every query the template
      # makes, so the specs ride along instead.
      # `unpinned_assets`: the fetched files the body inlines that no pin or integrity
      # attribute fixes and that can change what the frame runs (`Resolver#outside_trust?`),
      # as shown to a reader; a trusted template's frame is trusted only when it is `[]`.
      Section = Struct.new(:job, :body, :duration_ms, :charts, :unpinned_assets, keyword_init: true)

      # What a run answers. One shape whether it succeeded, failed or was refused, so a
      # view never has to ask "which of these three objects am I holding".
      Outcome = Struct.new(:sections, :documents, :diagnostic, :total_count,
                           :shown_count, :truncated, :duration_ms, :degradations,
                           :engine_id, :engine_version, :pdf_attempted,
                           keyword_init: true) do
        def ok?
          diagnostic.nil?
        end

        def truncated?
          truncated ? true : false
        end

        def pdf_attempted?
          pdf_attempted ? true : false
        end
      end

      attr_reader :template, :actor, :scope, :query, :output_class, :guard

      # A per-record PREVIEW is bounded by documents rather than by issues — see
      # `PREVIEW_MAX_DOCUMENTS`. Read through a method rather than fixed in the
      # constructor because `per_record?` raises without a scope and the constructor has
      # no business asking.
      def limit
        return @limit unless output_class == :preview
        return @limit unless template.output == 'per_record'

        PREVIEW_MAX_DOCUMENTS
      end

      # scope   an issue relation ALREADY visibility-scoped by the caller. Required for a
      #         run that has issues to show; INV-1/INV-3 make constructing it the
      #         application layer's job, and re-deriving it here would be the archaeology
      #         T-07 deleted.
      # engine  a render adapter CLASS, or nil for "resolve the configured one". Injected
      #         so a test can drive the whole pipeline without a browser.
      # template_renderer
      #         the Liquid renderer, or nil for "build the one this output class needs".
      #         A constructor port for the same reason `logger` is one (mechanism E5): the
      #         branches this class actually owns — the cap, the truncation arithmetic, an
      #         engine that is absent, a template that failed — are decisions ABOUT a
      #         render rather than a render, and a test that has to boot Liquid to reach
      #         them is a test that will not be written for all of them. The full
      #         application suite drives the real renderer end to end.
      # asset_resolver
      #         a callable taking `engine_capabilities:` and answering an
      #         `Assets::Resolver`, or nil for "build the production one" (F-16). A port
      #         because the production factory reads `Setting.protocol`, `Setting.host_name`
      #         and the plugin settings, and because the interesting branches — a
      #         third-party URL refused under `:bundled`, a same-origin one inlined off
      #         disk — are properties of the RESOLVER's answer rather than of a render.
      # engine_preference
      #         the engine id this INSTALLATION selected (FR-27), `nil` for "it selected
      #         nothing", or `FROM_SETTINGS` — the default — for "read the plugin settings".
      #         A port for the same reason `asset_resolver` is one: resolving it reads
      #         `Setting.plugin_redmine_reporter_dashboards`, which does not exist in the
      #         DB-less suite, and the branches worth driving here are the PRECEDENCE ones.
      def initialize(template:, actor:, scope:, guard:, query: nil, output_class: :report,
                     limit: nil, engine: nil, logger: nil, template_renderer: nil,
                     asset_resolver: nil, engine_preference: FROM_SETTINGS,
                     extra_list_ids: nil, extra_list_surface: :none,
                     extra_list_project: nil, block_project: nil,
                     extra_list_projects: nil, extra_list_shared: false)
        unless OUTPUT_CLASSES.include?(output_class)
          raise ArgumentError, "#{output_class.inspect} is not a report output class"
        end
        raise ArgumentError, 'a report run needs an actor (INV-1)' if actor.nil?

        @template = template
        @actor = actor
        @scope = scope
        @query = query
        @output_class = output_class
        @limit = limit
        @guard = guard
        @engine = engine
        @logger = logger
        @template_renderer = template_renderer
        @asset_resolver = asset_resolver
        @engine_preference = engine_preference
        @extra_list_ids = extra_list_ids
        # The project the report's rows are bounded to (nil: unbounded), so an extra list is
        # bounded the way the main list is (independent review of H2, M1).
        @extra_list_project = extra_list_project
        # The project chosen per list (`ExtraLists.chosen_projects`), and whether the run is
        # on a shared surface (the project dashboard); `ExtraLists.resolve` reads both.
        @extra_list_projects = extra_list_projects
        @extra_list_shared = extra_list_shared
        # The project of the dashboard block this run draws (the project dashboard's, or the
        # one chosen in a My page block's settings); nil anywhere else.
        @block_project = block_project
        @extra_list_surface = EXTRA_LIST_SURFACES.include?(extra_list_surface) ? extra_list_surface : :none
      end

      # Build H2 — WHERE THIS RUN IS, as far as extra lists are concerned, because that
      # decides what an unconfigured list says and nothing else:
      #
      #   :none     PDF export, schedules, mail, share links, the template's own page. There
      #             is no picker here and none is built (the brief): every declared list is
      #             empty, and a degradation says the list is filled in a dashboard block.
      #   :block    a dashboard block. The block's own partial prints the actionable notice
      #             ("Choose a query for … in this block's settings") above the report, so
      #             the run records nothing and the reader is not told twice.
      #   :chosen   queries were chosen somewhere this run cannot point at: the editor's
      #             preview (pickers of its own) and a block's PDF export. An unset list
      #             records a degradation naming it.
      EXTRA_LIST_SURFACES = %i[none block chosen].freeze

      # `{ name => ExtraLists::Slot }`, resolved ONCE per run for the run's actor, and empty
      # for a template that declares no lists — the case for nearly everybody.
      def extra_list_slots
        @extra_list_slots ||= begin
          lists = template.respond_to?(:extra_lists) ? Array(template.extra_lists) : []
          ::RedmineReporterDashboards::ExtraLists.resolve(lists, @extra_list_ids, actor,
                                                          project: @extra_list_project,
                                                          projects: @extra_list_projects,
                                                          shared: @extra_list_shared)
        end
      end

      # ONE DIAGNOSTICS COLLECTOR FOR THE WHOLE RUN, and it was one per job — which meant
      # nothing a tag recorded ever reached a reader.
      #
      # An independent review measured it: `{% sql_aggregate %}` refusing a time-entry scope
      # wrote `aggregation_source_unsupported` into the `Diagnostics` object its own
      # `RenderContext` had built, `Outcome#degradations` was filled only from
      # `batch.successes.flat_map(&:degradations)` — render-ENGINE degradations — and the
      # per-job object was thrown away. The author got `0` with no explanation anywhere,
      # while the code comment claimed the panel showed it. INV-4 not held.
      #
      # Sharing one collector across every job also fixes the same silence for
      # `collection_truncated`, which the drop layer has recorded into the void since T-18,
      # and it is what makes a per-record run's degradations aggregate rather than the last
      # document's winning.
      def diagnostics
        @diagnostics ||= ::RedmineReporterDashboards::Liquid::Diagnostics.new
      end

      # The preview: bounded, both bindings, and honest about the second one.
      # `asset_resolver:` IS FORWARDED, and it was not — an independent review flagged the
      # omission as untestable-preview before the HTML path needed a resolver, and once it
      # did the preview specs failed outright. A constructor port that one of the two
      # entry points drops is a port that only half the callers have.
      def self.preview(template:, actor:, scope:, guard:, query: nil, engine: nil,
                       logger: nil, template_renderer: nil, asset_resolver: nil,
                       engine_preference: FROM_SETTINGS, extra_list_ids: {},
                       extra_list_project: nil)
        new(template: template, actor: actor, scope: scope, guard: guard, query: query,
            output_class: :preview, limit: PREVIEW_MAX_ISSUES, engine: engine,
            logger: logger, template_renderer: template_renderer,
            asset_resolver: asset_resolver, engine_preference: engine_preference,
            extra_list_ids: extra_list_ids, extra_list_surface: :chosen,
            extra_list_project: extra_list_project)
      end

      # `pdf: false` renders HTML only — the report view, and the fast half of a preview.
      def call(pdf: false)
        started = monotonic_ms

        # A trusted template is an interface, not a report: no PDF of it for any caller (the
        # export, a mail, a schedule, a share link's snapshot). The editor's preview keeps its
        # check that the template still renders; it hands no PDF out.
        return failed(interface_diagnostic, 0, started) if pdf && output_class != :preview && interface?

        # T-31: BOTH sources render now. What used to be here was a refusal, because
        # `source` was a column before it was a feature — see the deleted
        # `unsupported_source_diagnostic`. A value outside the closed set is still refused,
        # below, because a stored string that selects behaviour must never fall through to a
        # default branch (the shape T-25's review found reporting success while mailing one
        # person's view of the data to a list chosen for somebody else's).
        return failed(unknown_source_diagnostic, 0, started) unless known_source?

        record_unconfigured_lists

        total = count_scope

        # THE CAP IS ASKED BEFORE ANYTHING IS LOADED, let alone rendered. `document_count`
        # is arithmetic over a `COUNT(*)`, so a refused export of 40 000 per-record
        # documents costs one query and touches no ActiveRecord object at all.
        # A CORRELATION ID FOR THE REFUSAL TOO. It is minted here rather than left to
        # `BatchGuard`'s `'batch'` default, because FR-58 tells the reader to quote the id
        # from the panel and a literal word shared by every refusal in the installation
        # correlates with nothing.
        refusal = guard.cap_refusal_for_count(document_count(total),
                                              correlation_id: mint_id)
        return refused(refusal, total, started) if refusal

        jobs = build_jobs
        sections = []

        jobs.each do |job|
          section = render_section(job)
          if section.respond_to?(:failure?) && section.failure?
            return failed(Diagnostic.from_template_failure(section,
                                                           correlation_id: job.correlation_id,
                                                           template_name: template.name),
                          total, started)
          end

          sections << section
        end

        return html_only(sections, total, started) unless pdf

        with_pdf(sections, total, started)
      end

      private

      attr_reader :logger

      def count_scope
        return 0 if scope.nil?

        scope.count
      end

      # How many DOCUMENTS this run produces — which is not how many issues it reads. A
      # combined report is one document over any number of rows; a per-record report is
      # one per row, bounded by `limit` when there is one (a preview).
      def document_count(total)
        return 1 unless per_record?

        limit ? [total, limit].min : total
      end

      # How many ISSUES the reader is being shown, which is what §9b.2's
      # "preview of 50 of 1 284" counts. For a combined report that is the collection
      # drop's bound, and for a per-record one it is the number of documents.
      def shown_issue_count(total)
        return total if limit.nil?

        [total, limit].min
      end

      # THE JOB LIST IS BOUNDED BEFORE IT IS BUILT, and `limit` is applied to the SQL and
      # not to a loaded Array. A preview that loads 40 000 issues and then keeps 50 has
      # already spent the memory the bound exists to save.
      def build_jobs
        unless per_record?
          return [Job.new(record: nil, correlation_id: mint_id, label: template.name)]
        end

        bounded = limit ? scope.limit(limit) : scope
        bounded.to_a.map do |record|
          Job.new(record: record, correlation_id: mint_id, label: "##{record.id}")
        end
      end

      # A per-record template with no scope is a CALLER BUG, not a combined report.
      # Answering "combined" for it would silently produce one document where the author
      # asked for one per issue — a wrong answer that looks like a right one, which is
      # the failure mode this repository keeps deleting.
      def per_record?
        return false unless template.output == 'per_record'

        if scope.nil?
          raise ArgumentError,
                'a per-record report needs a record scope; the caller passed none'
        end

        true
      end

      def render_section(job)
        context = render_context(job)

        result = template_renderer.render(template.content.to_s,
                                          assigns: assigns_for(job, context),
                                          render_context: context,
                                          correlation_id: job.correlation_id)
        return result if result.failure?

        Section.new(job: job, body: result.body, duration_ms: result.duration_ms,
                    charts: context.charts)
      end

      # ONE renderer for the whole run, not one per document. `TemplateRenderer` holds an
      # `ExecutionPolicy` and nothing per-render — the budget is minted inside `#render` —
      # so building 4 000 of them for a 4 000-document export would allocate 4 000
      # identical policies to no purpose.
      def template_renderer
        @template_renderer ||= ::RedmineReporterDashboards::Liquid::TemplateRenderer.new(
          policy: ::RedmineReporterDashboards::Liquid::OutputLimits.current(logger: logger).policy(output_class),
          logger: logger
        )
      end

      # The owned `RenderContext`, built from an explicit actor. `output:` is what decides
      # whether `{% chart %}` becomes a `<canvas>` or an `<svg>` (§6), and it follows the
      # BINDING rather than the template: the same template previewed as HTML draws a
      # canvas and rendered to PDF draws an SVG, which is FR-34's "no engine-specific
      # workaround in a template".
      def render_context(job, output: :html)
        ::RedmineReporterDashboards::Liquid::RenderContext.new(
          actor: actor,
          scope: job.record ? nil : scope_for_render,
          query: drill_query,
          correlation_id: job.correlation_id,
          output: output,
          # THE SHARED COLLECTOR, so what a tag records survives the job it happened in.
          diagnostics: diagnostics,
          # SAID, NOT SNIFFED — §Findings S-13. This is what stops `{% sql_aggregate %}`
          # handing a time-entry relation to the issue kernel and getting plausible,
          # wrong numbers back.
          source: template.source.to_sym,
          # T-47 — the project this report is FOR, for the drill-through builder and for
          # nothing else. See `report_project`.
          project: report_project,
          # Build H2 — the extra lists, for `queries.<name>` and `query_slot:`.
          lists: extra_list_slots
        )
      end

      # A per-record document is about ONE issue, so the collection the template sees is
      # not the whole scope. Returning the full scope there would let `{{ issues.size }}`
      # print 4 000 on every one of 4 000 documents, each of which is about one row.
      # T-47, §Findings **M-9** — WHERE THE PROJECT COMES FROM, and both halves are needed.
      #
      # A saved query names a project explicitly and it is the right one on a dashboard: a
      # widget renders a template in ITS project, which is not necessarily the template's.
      # With no saved query there is no query to ask, and the template's own project is then
      # the only explicit answer left — which is exactly the case M-9 is about, because "no
      # saved query" is precisely when drill-through went silent.
      #
      # Both nil is a real answer and not a gap: a my-page widget has no project, and neither
      # has a global template rendered with no query. The builder then declines, which is the
      # behaviour that was there before this task, so nothing regresses into a guess.
      def report_project
        query&.project || template.project
      end

      def scope_for_render
        return scope if limit.nil? || scope.nil?

        scope.limit(limit)
      end

      def assigns_for(job, context)
        drops = ::RedmineReporterDashboards::Liquid::Drops
        assigns = {
          'template' => template.name,
          'project' => project_drop(context),
          'user' => drops::UserDrop.new(actor, context: context),
          # Build A. `query` is nil when the report has no saved query, or one the actor may
          # not see (`QueryDrop.for` checks again rather than trusting the caller).
          'query' => drops::QueryDrop.for(query, context: context),
          'site' => drops::SiteDrop.new(context: context),
          'block_project' => (drops::ProjectDrop.new(@block_project, context: context) if @block_project)
        }

        names = SOURCES.fetch(template.source.to_s)

        # `issue` / `issues` for an issue template, `time_entry` / `time_entries` for a
        # time one. The per-record variable is the RECORD and the combined one is the
        # COLLECTION, exactly as before — only the names and the drop classes move.
        if job.record
          assigns[names[:record]] = drops.const_get(names[:record_drop])
                                         .new(job.record, context: context)
        elsif scope
          assigns[names[:collection]] = drops.const_get(names[:drop])
                                             .new(scope_for_render, context: context)
        end

        # Build H2 — `queries` exists ONLY for a template that declares extra lists, so a
        # template that does not (or that assigns its own `queries`) renders as before. The
        # same `limit` as the main list: the preview's bound, or none.
        unless extra_list_slots.empty?
          assigns['queries'] = drops::QueriesDrop.new(extra_list_slots, context: context,
                                                                        limit: limit)
        end

        assigns
      end

      # Build H2 — an unconfigured list is EMPTY AND SAYS SO (INV-4): never a silent blank.
      # Recorded once per run, before any job, so a per-record run does not repeat it per
      # document. On a block the partial says it instead — see `EXTRA_LIST_SURFACES`.
      def record_unconfigured_lists
        return if @extra_list_surface == :block

        code = @extra_list_surface == :chosen ? :extra_list_unset : :extra_list_unavailable
        extra_list_slots.each_value do |slot|
          next if slot.configured?
          # Left empty on purpose where the queries are chosen; elsewhere it is empty for
          # the same reason as every other list, and says so.
          next if slot.optional? && code == :extra_list_unset

          diagnostics.degrade(code, detail: "extra list #{slot.name} has no query here",
                                    label: slot.label)
        end
      end

      # The main list's query as the tags see it: a query "For all projects" carries the
      # report's project bound, so its drill-through shows the rows the figures count.
      def drill_query
        @drill_query ||= ReportScope.drill_query(
          query, ReportScope.bound_project_ids(project: @extra_list_project, query: query)
        )
      end

      def project_drop(context)
        project = template.project
        return nil if project.nil?

        ::RedmineReporterDashboards::Liquid::Drops::ProjectDrop.new(project, context: context)
      end

      # --- phase B ---------------------------------------------------------------------

      # THE ENGINE IS RESOLVED AND INSTANTIATED BEFORE THE REQUESTS ARE BUILT, and that
      # ordering is the whole of F-16's difficulty.
      #
      # `Assets::Resolver` picks, per reference, the most restrictive asset model THE
      # ENGINE DECLARES — so it cannot be asked anything until the adapter is known. The
      # engine used to be chosen here and `document_request` called from inside the same
      # expression that instantiated it, which read as "already ordered" and was not:
      # `adapter.new` was an argument to `Renderer.new`, so nothing held the instance and
      # nothing could ask it for its capabilities. One local variable is the fix, and it is
      # the reason this method changed at all.
      #
      # The instance is built ONCE and shared by the binding and the renderer. Two
      # instances would be two `ProcessPool`s for `:chromium_cdp` — one of which would
      # never be used and both of which would be torn down separately — and, worse, a
      # capability answer that came from a different object than the one that draws.
      def with_pdf(sections, total, started)
        # BOUND ONCE, AT THE TOP, AND EVERY RETURN BELOW USES THE RESULT.
        #
        # The first version of T-41 bound the charts for the renderer and then handed the
        # caller the UNBOUND sections back. An independent review found it:
        # `TemplatesController#preview` calls `call(pdf: true)` and `preview.html.erb`
        # renders `@outcome.sections` inside a frame, so the author's own preview — the one
        # surface whose entire purpose is to show what the chart looks like — displayed the
        # raw placeholder `<div>`, which is M-1's exact symptom. Only a grep over this
        # file's source guarded it, and a source-text assertion cannot see a bound value
        # being discarded.
        #
        # It is hoisted ABOVE `resolve_engine` rather than merely assigned to a local,
        # because the failure returns are displayed too: an installation with no PDF engine
        # gets a diagnostic AND the sections, and those sections are read by a human. The
        # `:pdf` binding is correct on both surfaces — it emits inline SVG where the spec
        # supports it and the same Chart.js markup as the HTML binding where it does not.
        sections = bind_charts(sections, output: :pdf)

        adapter = resolve_engine
        if adapter.nil?
          # NOT SILENT, and not a success either. §9b.2: a preview that only proves the
          # easy path is a false signal, so "there is no engine" is reported in the same
          # panel a crash would be, with the remedy an operator can act on.
          return failed(no_engine_diagnostic(sections), total, started,
                        sections: sections, pdf_attempted: true)
        end

        engine = adapter.new
        bound = bind_assets(sections, engine)
        if bound.failure
          # NO ENGINE HAS RUN. `from_asset_refusal` and not `from_render_failure` for
          # exactly that reason — see `Diagnostic::ORIGINS`.
          return failed(Diagnostic.from_asset_refusal(bound.failure,
                                                      template_name: template.name),
                        total, started, sections: sections, pdf_attempted: true,
                        degradations: bound.degradations)
        end

        renderer = ::RedmineReporterDashboards::Render::Renderer.new(engine: engine,
                                                                     logger: logger)
        batch = guard.render_all(bound.requests, renderer: renderer)

        if batch.refused?
          return refused(batch.refusal, total, started, sections: sections)
        end

        first_failure = batch.failures.first
        if first_failure
          return failed(Diagnostic.from_render_failure(first_failure,
                                                      template_name: template.name),
                        total, started, sections: sections, pdf_attempted: true)
        end

        Outcome.new(sections: sections, documents: batch.successes, diagnostic: nil,
                    total_count: total, shown_count: shown_issue_count(total),
                    truncated: truncated?(total), duration_ms: elapsed(started),
                    degradations: diagnostics.degradations + bound.degradations +
                                  batch.successes.flat_map(&:degradations),
                    engine_id: batch.successes.first&.engine,
                    engine_version: batch.successes.first&.engine_version,
                    pdf_attempted: true)
      end

      # What one asset pass over every section produced: the requests to draw, the
      # degradations to report, and the FIRST refusal if there was one. A Struct rather
      # than three return values because a caller that can ignore the failure is a caller
      # that will.
      BoundRequests = Struct.new(:requests, :degradations, :failure, keyword_init: true)

      # ONE RESOLVER FOR THE WHOLE RUN, not one per section: it holds the policy, the
      # store and (when the policy permits one at all) the fetcher, none of which vary
      # per document, and `Resolver#call` is deliberately re-entrant — its `State` is a
      # local, which the class's own comment says exists so "a resolver is exactly the
      # kind of object somebody will reuse".
      #
      # THE FIRST REFUSAL STOPS THE RUN, and the alternative was considered: resolving
      # every section and reporting all of their refusals together would produce a longer
      # message about a report nobody can have either way. A refused document is a refused
      # run — the same reason a template failure aborts a per-record run rather than
      # producing an export with holes in it.
      def bind_assets(sections, engine)
        resolver = asset_resolver_for(engine_capabilities(engine))
        requests = []
        degradations = []

        spent = 0

        sections.each do |section|
          resolution = resolver.call(pdf_document(section.body))
          bound = ::RedmineReporterDashboards::Render::AssetBinding.apply(
            resolution: resolution,
            correlation_id: section.job.correlation_id,
            engine: engine.id,
            **request_options(section)
          )
          if bound.respond_to?(:failure?) && bound.failure?
            return BoundRequests.new(requests: requests, degradations: degradations,
                                     failure: bound)
          end

          spent += bound.body.bytesize
          if spent > MAX_RUN_ASSET_BYTES
            return BoundRequests.new(
              requests: requests, degradations: degradations,
              failure: run_budget_refusal(section, spent)
            )
          end

          requests << bound
          degradations.concat(
            ::RedmineReporterDashboards::Render::AssetBinding.degradations(resolution)
          )
        end

        BoundRequests.new(requests: requests, degradations: degradations, failure: nil)
      end

      # T-41 — THE OUTPUT BINDING, at the only two places that know which output this is.
      #
      # §Findings **M-1**: `Charts::ChartjsEmitter` and `Charts::SvgRenderer` were both
      # built, unit-tested and given ten goldens by T-16, and neither ever acquired a
      # caller — so `{% chart %}` produced an empty `<div>` in every browser and blank
      # space in every PDF, with nothing failing anywhere. These two lines are that caller.
      #
      # It runs BEFORE asset binding, and that ordering is forced rather than tidy: the
      # Chart.js path emits `<script src="/plugin_assets/…">` for the vendored library and
      # the two boot scripts, and `Assets::Resolver` is what turns those into a
      # self-contained document. Binding charts afterwards would hand the engine — and the
      # sandboxed frame, which has no network at all — three references nothing embeds.
      def bind_charts(sections, output:)
        sections.map do |section|
          result = ::RedmineReporterDashboards::Charts::Binding.apply(
            section.body, section.charts, output: output, logger: logger
          )
          next section if result.body.equal?(section.body)

          Section.new(job: section.job, body: result.body,
                      duration_ms: section.duration_ms, charts: section.charts)
        end
      end

      # T-38 — THE BODY BECOMES A DOCUMENT HERE, and this is the PDF binding's half of
      # "one stylesheet, two outputs".
      #
      # Phase A produces a FRAGMENT: `template.content` is what an author wrote, which
      # is `<h1>`s and tables and `{% chart %}` tags, not a `<!DOCTYPE>`. The HTML
      # binding has always wrapped it — `ReportFrame` builds a document for the srcdoc
      # iframe — and the PDF binding did not: `section.body` went to the engine as it
      # stood, and every browser-based engine parsed it into a document with its own
      # default stylesheet. That is why the two bindings could not share a type scale:
      # one of them had no head to put one in.
      #
      # WRAPPED BEFORE RESOLUTION, not after, and the ordering is forced: the resolver
      # takes a body and answers a `Resolution`, and `AssetBinding.apply` reads
      # `resolution.body` — so anything added afterwards would have to be spliced into a
      # frozen value object. Wrapping first also means the stylesheet is inside the
      # document the scanner walks, which costs nothing (it contains no `url()` and
      # therefore no reference) and keeps the byte budget honest: what is counted is
      # what the engine receives.
      def pdf_document(body)
        ::RedmineReporterDashboards::ReportDocument.wrap(body)
      end

      # NAMES BOTH NUMBERS, which is the same rule `BatchGuard`'s cap refusal follows: a
      # limit message that does not say what the limit is leaves the reader unable to tell
      # a report that is slightly too big from one that is absurd. It does NOT name the
      # section or the record — an asset budget is a property of the run, and naming one
      # document would read as an accusation against that document.
      def run_budget_refusal(section, spent)
        ::RedmineReporterDashboards::Render::Failure.new(
          code: :resource_limit,
          message: "This report's embedded files come to #{spent / (1024 * 1024)} MB, " \
                   "above the #{MAX_RUN_ASSET_BYTES / (1024 * 1024)} MB a single report " \
                   'may hold. Select fewer records, or reference smaller files.',
          correlation_id: section.job.correlation_id
        )
      end

      # A PORT, for the same reason `template_renderer` is one (mechanism E5). The
      # production factory reads two Redmine settings and touches the filesystem, so a
      # test that had to go through it could not drive the refusal branch — which is the
      # branch F-16's acceptance is mostly about.
      #
      # THE MAPPER CARRIES THE ACTOR, and this is the INV-1 line in this file: the
      # attachment a document may embed is the one THIS run's actor may see, never
      # `User.current`, which a scheduled render leaves as Anonymous until something else
      # sets it.
      # TAKES CAPABILITIES, NOT AN ENGINE, because the HTML path has no engine and still has
      # a capability set — the one its sandbox CSP permits. See `HTML_CAPABILITIES`.
      def asset_resolver_for(capabilities)
        return @asset_resolver.call(engine_capabilities: capabilities) if @asset_resolver

        ::RedmineReporterDashboards.asset_resolver(
          engine_capabilities: capabilities,
          mappers: [AttachmentMapper.new(actor: actor, logger: logger)],
          logger: logger
        )
      end

      # ASKING AN ADAPTER A QUESTION IS CALLING THIRD-PARTY CODE, AND `Render::Registry` IS
      # OPEN. Before F-16 nothing here called `#capabilities` — `adapter.new` went straight
      # into `Renderer.new`, and every adapter method was reached through `Renderer`, which
      # is where INV-5 is enforced. This call is outside it, so an adapter that raises took
      # the whole request out as an untyped exception: a 500, from a document with no
      # assets in it at all, which also falsified this change's own claim that an
      # asset-free report is unchanged. Found by an independent QA pass with a registered
      # engine whose `#capabilities` raises.
      #
      # An empty set is the FAIL-CLOSED answer and not a guess: `Resolver` refuses every
      # reference for an engine that declares neither `:asset_inline` nor `:asset_upload`,
      # so a broken adapter produces a NAMED refusal rather than either a crash or a
      # document with silently unresolved URLs in it. A report with no references still
      # renders, which is the behaviour that was there before.
      #
      # `StandardError` and not a wider rescue: `NoMemoryError` and `SignalException` must
      # still take the process (CLAUDE.md §5), and `Renderer` makes the same choice.
      def engine_capabilities(engine)
        Array(engine.capabilities)
      rescue StandardError => e
        warn_line("[reporting] engine #{engine.class} raised #{e.class} when asked for its " \
                  'capabilities; treating it as declaring none, so every asset reference ' \
                  'will be refused by name rather than silently passed through')
        []
      end

      # Everything a production `DocumentRequest` takes beyond body and assets: the three
      # geometry arguments, the template's page header and footer, and the readiness wait.
      # `AssetBinding.apply` passes whatever it is given straight through to
      # `DocumentRequest`, adding `body` and `assets`.
      def request_options(section)
        header = template.page_header_furniture(furniture_values)
        footer = template.page_footer_furniture(furniture_values)
        { page_size: template.page_size,
          orientation: template.orientation.to_sym,
          margins_mm: margins,
          header: header,
          footer: footer,
          required_capabilities: furniture_capabilities(header, footer),
          readiness: readiness_for(section.body) }
      end

      # REQUIRED BUT NOT ESSENTIAL, which is how the capability system says "degrade, and
      # say so": an engine that cannot print furniture still draws the report, and the
      # outcome carries a degradation naming the missing capability (an ESSENTIAL one would
      # refuse the whole report over a footer). All three shipped engines declare all
      # three, so today this is the contract for the engine somebody adds next.
      def furniture_capabilities(header, footer)
        caps = []
        caps << :header if header
        caps << :footer if footer
        caps << :page_furniture_tokens if [header, footer].compact.any? { |f| f.tokens_used.any? }
        caps
      end

      # ASKED ONLY WHEN THE DOCUMENT CAN ANSWER. The wait polls `window.__rd.ready`, and
      # only `chart_shell.js` defines `window.__rd` (it is emitted for every Chart.js chart
      # and is what an author's own script references to opt in). A document without it
      # would not be "not ready", it would be unanswerable: the engine would poll to the
      # timeout, and every plain server-side report would take ten seconds longer and
      # carry a `readiness_timeout` degradation. So the wait is requested exactly when the
      # shell is there. Before this, production requests carried no readiness at all and a
      # Chromium render printed whatever had drawn by `load`.
      def readiness_for(body)
        return nil unless ::RedmineReporterDashboards::Render::Readiness.shell_referenced?(body)

        ::RedmineReporterDashboards::Render::Readiness.new
      end

      # The two page-furniture tokens that are facts about this run. `PageFurniture.parse`
      # strips braces and the slot separator from them, so a project called `{{page}}` is
      # text.
      def furniture_values
        # The project name only when THIS actor may see that project (INV-1): the PDF is
        # mailed and shared, and a visible query or template does not imply a visible project.
        project = report_project
        visible = project && project.respond_to?(:visible?) && project.visible?(actor)
        { 'project' => visible ? project.name.to_s : '', 'template' => template.name.to_s }
      end

      # `margins` is "top,right,bottom,left" in millimetres, validated by the model's
      # `MARGINS_FORMAT`. Blank means "the request's own default", which is where the
      # documented default lives — duplicating it here would give the plugin two.
      def margins
        # `to_s.strip.empty?` and not `blank?`: nothing else in this file needs
        # ActiveSupport, and not needing it is what lets the whole decision surface be
        # driven in the DB-less suite rather than only inside a booted Redmine.
        if template.margins.to_s.strip.empty?
          return ::RedmineReporterDashboards::Render::DocumentRequest::DEFAULT_MARGINS_MM
        end


        top, right, bottom, left = template.margins.split(',').map { |part| Integer(part) }
        { top: top, right: right, bottom: bottom, left: left }
      end

      # `engine_hint` is READ THROUGH THE MODEL'S DEGRADING READER, not off the column.
      # §7 rule 5: an install whose schema is one minor behind must not 500 here, and
      # `engine_hint_or_nil` answers nil rather than raising when the column is absent.
      #
      # A hint naming an engine that is not registered is IGNORED with a log line rather
      # than being an error: the template was authored somewhere that had the engine, and
      # refusing to render it here would make a portable template unportable. The
      # configured default draws it instead, and the degradation is visible in the run.
      #
      # FR-27 ADDS A SECOND STEP, AND THE HINT STILL WINS. The order is: the template's hint,
      # then this INSTALLATION's selection, then the declared default, then any engine that
      # needs no service. A hint outranks the setting because a hint is a claim about a
      # DOCUMENT — "this report needs a modern JavaScript engine" — and the setting is a claim
      # about the installation; the narrower claim wins. That is also what keeps a template
      # portable: changing the installation's engine cannot silently change what an existing
      # document looks like.
      def resolve_engine
        return @engine if @engine

        registry = ::RedmineReporterDashboards::Render::Registry
        hint = template.engine_hint_or_nil
        named = !hint.to_s.strip.empty?
        return registry.fetch(hint) if named && registry.registered?(hint)

        if named
          warn_line("[reporting] template #{template.id} asks for engine #{hint.inspect}, " \
                    "which is not registered; using this installation's engine")
        end

        id = selected_engine_id(registry) || auto_detected_engine_id(registry)
        id && registry.fetch(id)
      end

      # FR-27 — the id an administrator chose in *Administration → Plugins*.
      #
      # AN ENGINE THAT `needs_service` IS DELIBERATELY ALLOWED HERE, and that is not a hole in
      # T-34's rule: that rule is "auto-detection never picks a service-backed engine FOR an
      # install", because an install with no container has not chosen — and this method is the
      # place where it HAS. `EngineCatalogue#auto_selectable?` still governs the fallback
      # below, which is the path the rule is about.
      #
      # AN UNREGISTERED SELECTION IS IGNORED WITH A LOG LINE rather than raising, for exactly
      # the reason a stale `engine_hint` is: a value stored on a host that had the engine must
      # not 500 every report on a host that does not. `EnginePreference` refuses such a value
      # at the settings boundary, so reaching this branch means the registry changed under a
      # stored value — §7 rule 5's routine case, an install one minor behind.
      def selected_engine_id(registry)
        id = engine_preference
        return nil if id.nil? || id.to_s.strip.empty?
        return id.to_s if registry.registered?(id)

        warn_line("[reporting] this installation selects render engine #{id.to_s.inspect}, " \
                  'which is not registered here; using the configured default')
        nil
      end

      # `FROM_SETTINGS` is resolved LAZILY and only on the path that needs it: a run given an
      # explicit `engine:` never reads a setting at all. NOT MEMOISED, and the word "once" was
      # in this comment until an independent review pointed out that it claimed a memo that
      # does not exist — it happens once per run because `resolve_engine` is called once, and
      # the boot file argues against memoising the read itself (an administrator who switches
      # away from a container must not keep POSTing to it until a restart).
      # ONE CALLER, DELIBERATELY, AND THERE WAS BRIEFLY A SECOND. A draft had
      # `no_engine_diagnostic` call this too, to name the stored selection in its `detail` —
      # which needed a per-run memo so one failing run did not read the setting twice and log
      # the same complaint twice. A review then measured that `Diagnostic#detail` is printed
      # NOWHERE (see `no_engine_diagnostic`), so the memo existed to serve a field with no
      # reader. Both are gone. If a second caller ever appears, the memo comes back with it,
      # and per-RUN is the shape it wants: the boot file's argument against memoising is about
      # an administrator who switches away from a container not having to restart Redmine.
      def engine_preference
        return @engine_preference unless @engine_preference == FROM_SETTINGS

        ::RedmineReporterDashboards.render_engine_id(logger: logger)
      end

      # THE FALLBACK USED TO BE `registry.ids.first`, WHICH IS ALPHABETICAL ORDER.
      #
      # It answered `:chromium_cdp` for two releases and answered it by accident:
      # `Registry.ids` is `keys.sort`, so the default of every install was whichever
      # adapter id happened to sort first. T-34 adds `:gotenberg`, which sorts AFTER
      # `chromium_cdp` and so changes nothing — and that is the point at which the
      # accident is worth removing rather than relied on again. An engine named
      # `:athena` would have become the default of every install in the release that
      # added it, with no line of code stating the change.
      #
      # `config/capabilities.yml` has said `default: true` on exactly one engine since
      # DoR-5, and `EngineCatalogue` validates that exactly one carries it. Nothing read
      # it. It is read here.
      #
      # The second clause is T-34's Accept in executable form: an engine that NEEDS A
      # SERVICE is never auto-detected, because an install with no container has not
      # chosen `:gotenberg` — it has simply not chosen. Selecting it deliberately is what
      # a template's `engine_hint` is for.
      def auto_detected_engine_id(registry)
        catalogue = ::RedmineReporterDashboards::Render::EngineCatalogue.load
        declared = catalogue.default_engine_id
        return declared if declared && registry.registered?(declared)

        registry.ids.find { |id| catalogue.auto_selectable?(id.to_s) }
      rescue StandardError => e
        # A catalogue that will not load must not take the render path down with it. The
        # old behaviour is the fallback, and it says so out loud rather than quietly
        # reverting to alphabetical order.
        warn_line("[reporting] config/capabilities.yml could not be read (#{e.class}); " \
                  'falling back to the first registered engine id')
        registry.ids.first
      end

      # A CLOSED SET, AND `else` IS NOT A BRANCH. `Template` validates `source` on save, and
      # that is not enough on its own: `update_columns` and `update_all` bypass validation
      # and this plugin uses both, and §7 rule 5 makes "an install one minor behind reading
      # a newer row" routine. So the set is closed HERE too, where the behaviour is chosen.
      def known_source?
        SOURCES.key?(template.source.to_s)
      end

      def interface?
        template.respond_to?(:interface?) && template.interface?
      end

      def interface_diagnostic
        id = mint_id
        logger&.warn("[reporting] #{id} no PDF of template #{template.id}: a trusted template is an " \
                     'interface, not a report')
        Diagnostic.new(
          origin: :template, code: :template_interface, template_name: template.name,
          message: 'this template was trusted, which makes it an interface rather than a report: ' \
                   'it is not made into a PDF, mailed, scheduled or shared by link. Remove its ' \
                   'trust to use it as a report again',
          correlation_id: id, detail: "template=#{template.id}"
        )
      end

      def unknown_source_diagnostic
        Diagnostic.new(
          origin: :template,
          code: :unsupported_source,
          template_name: template.name,
          message: "this template reports on #{template.source.inspect}, which is not a " \
                   'data source this version of the plugin knows',
          correlation_id: mint_id,
          detail: "template=#{template.id} source=#{template.source}"
        )
      end

      # TWO STATES, TWO SENTENCES. `resolve_engine` answers nil for two different
      # installations, and telling both "no render engine is registered" is untrue in the
      # second — an engine IS registered while the operator is told none is.
      #
      #   nothing registered      no adapter at all; the remedy is an install.
      #                           `:engine_unavailable`.
      #   registered, none usable every registered adapter needs a separate service, which is
      #                           the only thing `auto_selectable?` refuses on. The engines
      #                           are there, and the remedy is an operator's — so the sentence
      #                           points at the page carrying the control.
      #
      # THE SENTENCE SAYS NOTHING ABOUT WHAT WAS SELECTED. A third state exists — a stored
      # selection naming an engine that is no longer registered — which production cannot
      # reach (`EnginePreference` drops an unregistered id at the settings boundary) but the
      # `engine_preference:` port can. A claim the code cannot support does not belong here.
      #
      # THE DISCRIMINATOR IS NOT IN `detail`. `Diagnostic#detail` is printed nowhere:
      # `_diagnostics.html.erb` excludes it by name, `#to_h` omits it so no serialiser picks
      # it up, and `FailureDocument` excludes it. The stored value reaches the operator
      # through the log instead — `EnginePreference.from_settings` in production, and
      # `selected_engine_id`'s own line through the port.
      #
      # The menu path below is spelled with `>` and not `→` because `MinimalPdf` draws
      # Windows-1252 and would replace an unencodable string wholesale, and a sentence that
      # might reach an artefact has to stay drawable.
      def no_engine_diagnostic(sections)
        registry = ::RedmineReporterDashboards::Render::Registry
        ids = registry.ids
        correlation_id = sections.first&.job&.correlation_id || mint_id
        return no_engine_registered_diagnostic(correlation_id) if ids.empty?

        Diagnostic.new(
          origin: :engine,
          code: :engine_misconfigured,
          template_name: template.name,
          message: 'no render engine on this installation can be selected automatically: ' \
                   'every registered engine needs a separate service. Choose one under ' \
                   'Administration > Plugins, or install an engine that needs none',
          correlation_id: correlation_id,
          detail: "registered=#{ids.map(&:to_s).sort.join(',')} none auto-selectable"
        )
      end

      def no_engine_registered_diagnostic(correlation_id)
        Diagnostic.new(
          origin: :engine,
          code: :engine_unavailable,
          template_name: template.name,
          message: 'no render engine is registered on this installation, so no PDF could ' \
                   'be produced',
          correlation_id: correlation_id,
          detail: 'Render::Registry.ids is empty'
        )
      end

      # --- outcome constructors ----------------------------------------------------------

      def refused(refusal, total, started, sections: [])
        Outcome.new(sections: sections, documents: [],
                    diagnostic: Diagnostic.from_batch_refusal(refusal,
                                                              template_name: template.name),
                    total_count: total, shown_count: 0, truncated: false,
                    duration_ms: elapsed(started), degradations: diagnostics.degradations,
                    pdf_attempted: false)
      end

      # `degradations:` IS A KEYWORD BECAUSE A FAILURE STILL HAS THINGS TO SAY. It used to
      # pass `diagnostics.degradations` alone, so a run where section 1 collapsed an
      # `srcset` and section 2 hit a CDN lost the first fact entirely — and
      # `_degradations.html.erb` renders on the failure page too, deliberately and
      # unconditionally, so there was a panel with nothing in it. Everything already
      # collected is carried.
      def failed(diagnostic, total, started, sections: [], pdf_attempted: false,
                 degradations: [])
        Outcome.new(sections: sections, documents: [], diagnostic: diagnostic,
                    total_count: total, shown_count: shown_issue_count(total),
                    truncated: truncated?(total), duration_ms: elapsed(started),
                    degradations: diagnostics.degradations + degradations,
                    pdf_attempted: pdf_attempted)
      end

      # THE HTML PATH RESOLVES ASSETS TOO, and leaving it out was half a fix.
      #
      # F-16's first version wired only the PDF path, on the reasoning that a browser can
      # fetch a URL for itself. It cannot, HERE: the report body goes into an `srcdoc`
      # iframe whose CSP is `default-src 'none'; img-src data:` (T-23's opaque-origin
      # sandbox, `TemplatesHelper::CONTENT_SECURITY_POLICY`). A `/attachments/download/…`
      # reference is blocked by that policy and draws BLANK — so the surface an author
      # looks at FIRST was the one still showing the defect the change is named after.
      # Measured by an independent review: `show -> HTTP 200; raw attachment URL present:
      # true; data:image present: false`.
      #
      # Worse, the CSP's own comment justified `img-src data:` with "(T-33 has already
      # inlined them)" — a cited control with no call site on this path, in a file this
      # change edited. That is the defect class §Findings S-28 records shipping four times,
      # and it would have been five.
      #
      # `[:asset_inline]` is not a guess about a browser's capabilities: it is the only
      # model the CSP permits, and it is what makes the sentence above true.
      def html_only(sections, total, started)
        bound = bind_html_assets(bind_charts(sections, output: :html))
        if bound.failure
          return failed(Diagnostic.from_asset_refusal(bound.failure,
                                                      template_name: template.name),
                        total, started, sections: sections,
                        degradations: bound.degradations)
        end

        Outcome.new(sections: bound.requests, documents: [], diagnostic: nil,
                    total_count: total, shown_count: shown_issue_count(total),
                    truncated: truncated?(total), duration_ms: elapsed(started),
                    degradations: diagnostics.degradations + bound.degradations,
                    pdf_attempted: false)
      end

      # Same walk as `bind_assets`, answering SECTIONS rather than `DocumentRequest`s —
      # there is no engine here and no page geometry to carry, only a body whose references
      # have been replaced. Kept separate rather than parameterised because the two differ
      # in what they build and agree only in the loop, and a shared method taking a "make a
      # request or a section" flag would be harder to read than both.
      def bind_html_assets(sections)
        resolver = asset_resolver_for(HTML_CAPABILITIES)
        resolved = []
        degradations = []
        spent = 0

        sections.each do |section|
          resolution = resolver.call(section.body)
          # `blocking?`, not `refused?`: an unresolvable image is left out and named, not a
          # failure (decision of 2026-12-12; `Render::AssetBinding`).
          if resolution.blocking?
            failure = ::RedmineReporterDashboards::Render::AssetBinding.apply(
              resolution: resolution, correlation_id: section.job.correlation_id
            )
            return BoundRequests.new(requests: resolved, degradations: degradations,
                                     failure: failure)
          end

          spent += resolution.drawable_body.bytesize
          if spent > MAX_RUN_ASSET_BYTES
            return BoundRequests.new(requests: resolved, degradations: degradations,
                                     failure: run_budget_refusal(section, spent))
          end

          resolved << Section.new(job: section.job, body: resolution.drawable_body,
                                  duration_ms: section.duration_ms, charts: section.charts,
                                  unpinned_assets: resolution.unpinned)
          degradations.concat(
            ::RedmineReporterDashboards::Render::AssetBinding.degradations(resolution)
          )
        end

        BoundRequests.new(requests: resolved, degradations: degradations, failure: nil)
      end

      # §9b.2's "never silently truncated". True whenever the reader is seeing fewer
      # issues than exist — which is a question about the ISSUE bound and not about the
      # document count, so it is answered the same way for a combined report (whose
      # collection drop is bounded) as for a per-record one (whose document list is).
      def truncated?(total)
        total > shown_issue_count(total)
      end

      def mint_id
        SecureRandom.uuid
      end

      def elapsed(started)
        (monotonic_ms - started).round
      end

      def monotonic_ms
        Process.clock_gettime(Process::CLOCK_MONOTONIC) * 1000.0
      end

      def warn_line(line)
        logger.warn(line) if logger.respond_to?(:warn)
      end
    end
  end
end
