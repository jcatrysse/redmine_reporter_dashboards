# frozen_string_literal: true

require 'cgi'
require_relative 'liquid/html_scanner'
require_relative 'liquid/filters'

require_relative 'liquid/html_context'

module RedmineReporterDashboards
  # Reads a stored template body and says two different things about it.
  #
  #   findings  what will BREAK — each with a line number, because the editor's lint panel
  #             shows these and a finding without a line number is not actionable there.
  #   usage     what the template DEPENDS ON. Not defects.
  #
  # Keeping them apart is the whole design. A tool that reported "your template uses
  # issue.story_points" as a finding would be telling an operator to fix something that is
  # not broken, and the one thing a linter cannot survive is crying wolf.
  #
  # --- Where the rules come from ---
  #
  # Every rule cites the spec line or the verification document that established it.
  # The Chart.js list is the six migrations `technical-spec.md` §6 enumerated **from
  # the shipped examples**, not a general v2->v4 checklist: this list grows on
  # evidence, never on intuition, because one false positive costs more credibility
  # than one miss costs work.
  #
  # --- Two ways this stays honest ---
  #
  # SCOPE. Every rule declares where it may match. `legend:` in a stylesheet is not a
  # Chart.js option and `color:` in CSS is not `issue.color`, so the JS rules search
  # only inside `<script>` bodies and the usage markers search only inside Liquid
  # expressions. Scope removes whole classes of false positive that no amount of
  # regex cleverness would.
  #
  # AMBIGUITY IS DECLARED. Three Chart.js keys exist in BOTH versions and only moved
  # (`legend`, `tooltips`, `beginAtZero`). No pattern can tell `options.legend` from
  # `options.plugins.legend`. Those are :warning and their message says why. Flagging
  # them as errors would make the error count untrustworthy; dropping them would miss
  # the most common v2 idiom there is.
  module TemplateLinter
    # A single result. `excerpt` is bounded (EXCERPT_LIMIT) because a body is
    # operator-supplied and one minified line can be 40 KB.
    # `count` is how many times the rule matched on that line. One finding per
    # (rule, line) with a count, rather than one per match: a line is the unit an
    # author fixes, and `<footer>[page] / [topage]</footer>` printing the same message
    # and the same excerpt twice is noise that teaches the reader to skim.
    #
    # --- `column` (T-37) ---
    #
    # `technical-spec.md` §9b.1 spells the shape of a finding as
    # `{line, column, severity, code, message}`, and T-37's lint panel is where that
    # column is finally read: the panel is beside a `<textarea>` rather than in a
    # gutter (`[OQ-M]` closed that off), so "line 42, column 17" is the only way it can
    # point at a place. Three properties of it, all deliberate:
    #
    #   1-BASED and in CHARACTERS, not bytes — it is compared against what a person
    #   counts in an editor, and the offsets it is derived from are character offsets
    #   (`Regexp#match(str, pos)`), so a template full of `é` would be off by one per
    #   character if this were a byte column.
    #
    #   IT IS THE FIRST MATCH ON THAT LINE, because `collapse` keeps one finding per
    #   (rule, line) with a count. A line with three `fontSize:` on it reports the
    #   column of the first and `count: 3`; reporting three findings was rejected
    #   before this field existed and the reason has not changed.
    #
    #   IT IS DERIVED FROM THE SAME SLICE AS `line`, in `finding` below, so the two
    #   cannot disagree — a line computed one way and a column another is how a panel
    #   ends up pointing confidently at the wrong place.
    Finding = Struct.new(:rule, :severity, :line, :column, :excerpt, :message, :count,
                         keyword_init: true) do
      def error?
        severity == :error
      end

      def count
        self[:count] || 1
      end

      # THE ONE PLACE A POSITION IS SPELLED. `rake …:lint_templates`,
      # `migrate_from_reporter:plan` and the editor's panel all print this method rather
      # than formatting `line` and `column` themselves — T-37's `Accept:` line is that
      # the panel and the rake task are fed by the same linter, and two surfaces that
      # agree on the numbers while disagreeing on how a position reads are still two
      # vocabularies for one thing (CLAUDE.md §6).
      #
      # Degrades to the line alone rather than printing a trailing colon: every Finding
      # this module builds carries a column, but a Finding assembled elsewhere (a spec,
      # a future caller) must not turn into `"42:"` in front of a reader.
      def position
        column.nil? ? line.to_s : "#{line}:#{column}"
      end
    end

    # One `new Chart(` and the type it declares. Not a Finding: a chart is inventory,
    # not a defect, and the summary counts them separately.
    Chart = Struct.new(:line, :type, keyword_init: true)

    # `scope` is :body or :script — see the header.
    #
    # `suppressed_by` is how an ambiguous rule stops crying wolf. `legend:` means
    # Chart.js 2 only if the surrounding script has not been migrated at all; in a v3+
    # config it is `options.plugins.legend`, and no pattern can see the nesting. So the
    # rule asks a question about the REGION instead: if `plugins:` appears anywhere in
    # this script, this config has already been migrated and its `legend:` is nested.
    #
    # A region-wide test rather than a look-behind window on purpose. A window has to
    # pick a number, and both answers are wrong: too small misses
    # `plugins: {\n  title: …,\n  legend: …}`, too large suppresses a genuine v2
    # `legend:` that happens to sit below an unrelated `plugins:`. Nobody
    # half-migrates one chart's options, so "does this script know about plugins at
    # all" is the question that actually discriminates.
    Rule = Struct.new(:id, :severity, :pattern, :message, :scope, :suppressed_by,
                      keyword_init: true)

    SEVERITIES = %i[error warning].freeze

    # `:liquid` joined :body and :script in T-19. A rule about a Liquid IDIOM — a
    # reversed comparison, `| size` on a reference, `.all` on a collection — must not
    # match the same text sitting in prose or in a JS comment, and the only way to say
    # that is to search inside `{{ … }}` / `{% … %}` and nowhere else. Same discipline as
    # the :script rules, one construct further in.
    SCOPES = %i[body script liquid].freeze

    # One line of context, at most this many characters. A finding is a pointer, not
    # a copy of the template.
    EXCERPT_LIMIT = 120

    # Bodies larger than this are linted up to the limit and the truncation is
    # REPORTED as a finding, never silently. Reporter's largest shipped template is
    # ~750 lines; 512 KiB is far past anything real, and the point of the bound is
    # that one pathological row cannot make the survey unbounded.
    MAX_BODY_BYTES = 512 * 1024

    # How far after `new Chart(` to look for the `type:` it declares. Bounded rather
    # than brace-parsed: a JS parser is not what this tool is, and a window that
    # misses an unusually-formatted config reports "(type not found)" — honest —
    # instead of guessing. On the MODULE, not inside `class << self`, where it would
    # land on the singleton class and `TemplateLinter::CHART_TYPE_WINDOW` would not
    # resolve (the same trap adapter_helper.rb records for CORPUS_TIME_ZONE).
    CHART_TYPE_WINDOW = 400

    # `{% comment %}` / `{% raw %}` and their bodies — the spans a :liquid rule must not
    # look inside. An UNCLOSED opener produces no span, so the rest of the document is
    # still linted: a missed exclusion costs one false finding, an over-eager one
    # silences the file from that point on. On the MODULE for the same reason
    # CHART_TYPE_WINDOW is.
    INERT_BLOCK_RE = /\{%-?\s*(comment|raw)\s*-?%\}.*?\{%-?\s*end\1\s*-?%\}/m

    # ------------------------------------------------------------------
    # Rules — what breaks
    # ------------------------------------------------------------------

    # `technical-spec.md` §6: "Chart.js 2->4 is a work package, not a free win.
    # Present in the shipped examples: scales.xAxes[]->scales.x;
    # options.legend->options.plugins.legend; type:'horizontalBar'->type:'bar' +
    # indexAxis:'y' (all three charts); getElementAtEvent->getElementsAtEventForMode
    # (the drill-through handler); ticks.fontSize->ticks.font.size; ticks.max /
    # beginAtZero -> the scale object."
    CHARTJS_RULES = [
      Rule.new(id: 'chartjs2.scales_axes', severity: :error, scope: :script,
               pattern: /\b[xy]Axes\b/,
               message: 'Chart.js 2 axis array. v3+ replaced scales.xAxes[]/yAxes[] with ' \
                        'scales.x/scales.y: the axis is silently ignored until it is moved'),
      Rule.new(id: 'chartjs2.horizontal_bar', severity: :error, scope: :script,
               pattern: /horizontalBar/,
               message: "Chart.js 2 chart type. v3+ removed type:'horizontalBar': it is " \
                        "type:'bar' with indexAxis:'y'"),
      Rule.new(id: 'chartjs2.element_at_event', severity: :error, scope: :script,
               pattern: /getElementAtEvent\b/,
               message: 'Chart.js 2 hit-testing, renamed to getElementsAtEventForMode in v3+. ' \
                        'A drill-through handler using it stops responding to clicks'),
      Rule.new(id: 'chartjs2.font_size', severity: :error, scope: :script,
               pattern: /\bfontSize\s*:/,
               message: 'Chart.js 2 font option. v3+ nests it as font: { size: n }'),
      Rule.new(id: 'chartjs2.scale_label', severity: :error, scope: :script,
               pattern: /\bscaleLabel\b/,
               message: 'Chart.js 2 axis title. v3+ calls it title, on the scale object'),
      # `tooltips` PLURAL only ever existed in v2 — v3+ is `options.plugins.tooltip`,
      # singular — so unlike `legend` this one is unambiguous whatever the nesting.
      # It was drafted as a warning "for symmetry with legend" and the first run of
      # the spec showed the symmetry was imaginary.
      Rule.new(id: 'chartjs2.tooltips_plural', severity: :error, scope: :script,
               pattern: /\btooltips\s*:/,
               message: 'Chart.js 2 spelling. v3+ has options.plugins.tooltip, singular: ' \
                        'the plural key is ignored, so every tooltip option in it is lost'),
      # The two that MOVED rather than disappeared. See Rule#suppressed_by.
      Rule.new(id: 'chartjs2.legend_moved', severity: :warning, scope: :script,
               pattern: /\blegend\s*:/, suppressed_by: /\bplugins\s*:/,
               message: 'Chart.js moved legend under options.plugins in v3. Reported because ' \
                        'this script mentions no plugins: block at all, so the key is very ' \
                        'likely still at the v2 position'),
      Rule.new(id: 'chartjs2.begin_at_zero_moved', severity: :warning, scope: :script,
               pattern: /\bbeginAtZero\b/,
               message: 'beginAtZero still exists in v3+, but on the scale rather than under ' \
                        'ticks. Check which one this is: the nesting cannot be told apart ' \
                        'by pattern, so this may be a false positive')
    ].freeze

    # The readiness handshake `technical-spec.md` §6 deletes outright: nothing reads
    # window.status today (":703 — dead code"), and the replacement protocol belongs
    # to the engine, not to the template.
    HANDSHAKE_RULES = [
      Rule.new(id: 'handshake.window_status', severity: :error, scope: :script,
               pattern: /window\s*\.\s*status\s*=/,
               message: 'Hand-rolled readiness handshake. Nothing reads it today, and the ' \
                        'owned render path sets readiness itself: a template that assigns ' \
                        'window.status will fight the engine that replaces it'),
      Rule.new(id: 'handshake.geo_chart_counter', severity: :error, scope: :script,
               pattern: /geoChartBegin|geoChartEnd|__geoChartsPending/,
               message: "Hand-rolled pending-chart counter, replaced by the render path's " \
                        'own readiness protocol. Left in, it is a counter nothing decrements'),
      # :body rather than :script — it is typically read in a src attribute.
      Rule.new(id: 'handshake.chartjs_src_global', severity: :error, scope: :body,
               pattern: /GEO_CHARTJS_SRC/,
               message: 'Chart.js located through a global set outside the template. The ' \
                        'owned path vendors Chart.js with a recorded digest, so this global ' \
                        'will not exist')
    ].freeze

    CDN_SCRIPT_RULE_ID = 'assets.cdn_script'

    ENGINE_RULES = [
      Rule.new(id: 'canvas.set_line_dash', severity: :error, scope: :script,
               pattern: /setLineDash\s*\(/,
               message: "Canvas2D setLineDash is absent from wkhtmltopdf's 2011 WebKit: the " \
                        'dashed line is drawn solid, with no error. Dashes belong to the ' \
                        'chart layer, which decides them per engine capability'),
      Rule.new(id: 'footer.engine_page_token', severity: :error, scope: :body,
               pattern: /\[(?:page|topage|frompage|section|subsection|webpage)\]/,
               message: 'wkhtmltopdf-native footer markup. It renders literally on every ' \
                        'other engine. Page furniture is supplied by the document request, ' \
                        'not written into the body'),
      # Silent for a URL the asset policy allows AND pins to a hash (round 3): its bytes are
      # then checked at every render. See `#cdn_script_pinned?`.
      Rule.new(id: CDN_SCRIPT_RULE_ID, severity: :warning, scope: :body,
               pattern: %r{<script[^>]+src\s*=\s*["'][^"']*(?:cdnjs|jsdelivr|unpkg|googleapis)},
               message: 'Library loaded from a CDN and not pinned. Rendering then depends on the ' \
                        'Redmine host reaching the internet, and the file may change under the ' \
                        'report. An administrator can pin this exact URL with its hash in ' \
                        'the plugin settings (Administration, Plugins, Redmine Reporter Dashboards ' \
                        'plugin, External scripts, External hosts), or use the bundled library instead')
    ].freeze

    # FR-19 / INV-9, matched structurally rather than by pattern (see
    # #script_interpolation_findings).
    #
    # WHAT HAPPENS NOW, said plainly (curator decision 2026-12-12: strict, made friendly). Since
    # escape-by-default the engine decides each value inside a script: written as JavaScript
    # code, a value from data is LEFT OUT and a notice names the line; inside a quoted string it
    # is escaped for JavaScript. The SyntaxError story this message used to tell is no longer what
    # a reader sees. The classic `[{{ x | join: "," }}]` gets its own hint
    # (`SCRIPT_JOIN_HINT`): about ten production templates use it and are rewritten to `| json`.
    SCRIPT_INTERPOLATION_RULE =
      Rule.new(id: 'script.unfiltered_interpolation', severity: :error, scope: :script,
               pattern: nil,
               message: 'A value inside <script> without `| json` or `| js`. Written as ' \
                        'JavaScript code, a value from the report\'s data is left out when the ' \
                        'report is drawn, a notice names the line, and a chart that reads it ' \
                        'stays empty. Write `var created = {{ x.created | json }};`, not ' \
                        '`var created = [{{ x.created | join: "," }}];`. Inside quotes, ' \
                        '`\'{{ x | js }}\'` says the same explicitly').freeze

    # The extra sentence for an expression that ends in `| join`.
    SCRIPT_JOIN_HINT = 'Here: replace `| join: …` by `| json` and drop the brackets around it, so ' \
                       '`[{{ x | join: "," }}]` becomes `{{ x | json }}`'

    # ESCAPE BY DEFAULT (curator decision 2026-12-12). Every `{{ }}` is HTML-escaped unless its
    # value is marked safe, `| json`/`| js` are escaped for a script inside `<script>` and for
    # HTML elsewhere, and `| raw` is the one explicit way to print markup. HTML escaping is the
    # right escaping for text and for a QUOTED attribute; these three rules are the contexts
    # where it is not, matched structurally (see the methods named after them).
    #
    # `raw` on data is a :warning, as decided: it is legitimate on markup the template wrote
    # (`{% capture %}`, a literal), and a static check cannot always tell a derived variable
    # apart, so it says what it saw rather than refusing. A value in an event handler is an
    # :error: HTML escaping is undone by the browser before the handler runs, so a quote in the
    # value ends the JavaScript string (independent review E2). An unquoted attribute is a
    # :warning: a space in the value starts a new attribute whatever the escaping (E3).
    RAW_ON_DATA_RULE =
      Rule.new(id: 'html.raw_on_data', severity: :warning, scope: :liquid, pattern: nil,
               message: '`| raw` prints its input as markup, unescaped, and here the input ' \
                        'comes from data (an issue, project, user or custom-field value, or a ' \
                        'variable built from one). Markup someone wrote into a ticket would then ' \
                        'run in the report of whoever opens it. Output is escaped by default, so ' \
                        'remove `| raw`; to combine markup with data, write the markup in a ' \
                        '`{% capture %}` and print the data inside it with `{{ }}`').freeze

    HANDLER_INTERPOLATION_RULE =
      Rule.new(id: 'html.handler_interpolation', severity: :error, scope: :body, pattern: nil,
               message: 'a value inside an event-handler attribute (`onclick="…"`) that is not ' \
                        'passed through `js` or `json`. HTML escaping is undone by the browser ' \
                        'before the handler runs, so a quote in the value ends the JavaScript ' \
                        "string and the rest runs as code. Use `'{{ value | js }}'` or " \
                        '`{{ value | json }}`, or better, a `<script>` that adds the listener').freeze

    UNQUOTED_ATTRIBUTE_RULE =
      Rule.new(id: 'html.unquoted_attribute', severity: :warning, scope: :body, pattern: nil,
               message: 'a value printed into an UNQUOTED attribute (`class={{ x }}`). A space ' \
                        'in the value starts a new attribute, which escaping cannot prevent. ' \
                        'Put quotes around it: write the attribute as `class="{{ x }}"`').freeze

    # §Findings E-8, and these two are NOT optional. The curator's decision on
    # 2026-08-06 was to keep `NamedRefDrop` as a `Liquid::Drop` rather than make it a
    # String subclass — which keeps `{{ status.id }}` and `{{ status.url }}` and keeps the
    # path that dissolves `{% geo_version_map %}`'s 295 lines. The decision COSTS two
    # idioms, both measured, and it was taken *on condition that the linter flags them*:
    #
    #   "Without those two rules the decision is only half taken: a template that uses
    #    either one gets a silently wrong branch instead of an error, and the whole reason
    #    for choosing the Drop was that a visible authoring error beats a silent wrong
    #    answer. Whoever builds T-19 should treat these as acceptance criteria for T-19,
    #    not as a nice-to-have inherited from another task."
    #
    # So they are here, they are :error, and each one names the working spelling — a rule
    # that says "this is wrong" without saying "write this instead" costs the author the
    # same afternoon the finding was meant to save.
    LIQUID_IDIOM_RULES = [
      Rule.new(id: 'liquid.reversed_comparison', severity: :error, scope: :liquid,
               pattern: /\A\{%-?\s*(?:if|elsif|unless)\s+(?:"[^"]*"|'[^']*')\s*(?:==|!=)/,
               message: 'a literal on the LEFT of a comparison against a reference is ' \
                        'always false. Ruby asks the left operand, so this is ' \
                        '`String#==(drop)`, which answers false for anything that is not ' \
                        'a String. Write the reference first: `issue.status == "Closed"`. ' \
                        'Measured, §Findings E-8'),

      # Scoped to the five accessors that ARE references, rather than to every `| size`.
      # `{{ issue.subject | size }}` is correct and common; flagging it would be a false
      # positive on the most ordinary expression in any template.
      Rule.new(id: 'liquid.size_on_reference', severity: :error, scope: :liquid,
               pattern: /\.(?:status|tracker|priority|category|version|target_version)\s*\|\s*size\b/,
               message: '`| size` asks the OBJECT for its size, and a reference drop has ' \
                        'none: it answers 0 where the string it replaced answered its ' \
                        'length. Ask the name: `issue.status.name | size`. Measured, ' \
                        '§Findings E-8'),

      # BUILD C. The third idiom of the same family as the two above, and the one a survey
      # of real templates found: `{% if closed_statuses contains issue.status %}`. Liquid's
      # `contains` asks an Array whether it INCLUDES the right operand (or a String whether
      # it contains that substring), and the right operand here is a reference DROP — never
      # equal to a name string or an id, never a String — so the comparison is false for every
      # issue, silently, and the template counts everything as "not in the list".
      #
      # Scoped to the accessors that ARE references and to a right operand that STOPS there:
      # `contains issue.status.name` and `contains issue.status_id` are the correct spellings
      # and must not match, which is what the negative lookahead on `.` and `[` is for.
      Rule.new(id: 'liquid.contains_reference', severity: :error, scope: :liquid,
               pattern: /\bcontains\s+issue\s*\.\s*
                         (?:status|tracker|priority|category|version|target_version|project|
                            author|assignee|parent)\b(?!\s*[.\[])/xi,
               message: '`contains` compares with the object itself, and a reference drop ' \
                        '(`issue.status`, `issue.tracker`, …) is never equal to a name or an ' \
                        'id: this is false for every issue. Write the comparison on what the ' \
                        'list holds: `closed_names contains issue.status.name`, or ids with ' \
                        '`closed_ids contains issue.status_id`'),

      # §3.2: "A template calling it gets a parse-time lint warning and a render-time
      # Degradation(:unbounded_collection)." This is the parse-time half; the drop layer
      # ships the other.
      #
      # NOT on the already-loaded lists (`issue.journals.all`, `relations_from.all`,
      # `relations_to.all`, restored 2026-11-25): their rows are in memory and bounded
      # (`BatchRelated::JOURNALS_PER_ISSUE`), so `all` answers there, as it did in the base
      # plugin. Flagging GEOxyz's `issue.journals.all | sort: 'created_on'` would cry wolf.
      Rule.new(id: 'liquid.collection_all', severity: :warning, scope: :liquid,
               pattern: /(?<!\bjournals|\brelations_from|\brelations_to)\.all\s*(?:\||%\}|\}\})/,
               message: '`all` is not implemented on a collection: it builds one object ' \
                        'per record however many there are, which is the materialisation ' \
                        'the aggregator exists to avoid. Use the collection directly in a ' \
                        '`{% for %}`, or an aggregate. At render time this produces ' \
                        'Degradation(:unbounded_collection) and no value. (`issue.journals.all` ' \
                        'and `issue.relations_from.all`/`relations_to.all` are bounded lists ' \
                        'and answer.)')
    ].freeze

    # A filter this layer removed ON PURPOSE, with the reason. Built from
    # `Liquid::Filters::LINTABLE_REMOVED`, which is the subset Liquid itself does NOT
    # provide — flagging `| round` (a Liquid-core duplicate, still perfectly valid) would
    # be the worst kind of false positive, and that list exists to prevent it.
    #
    # The message carries §3.6's stated reason rather than "unknown filter", because an
    # author who wrote `| md5` needs to know it was taken away and why, not that it was
    # never there.
    REMOVED_FILTER_RULES = Liquid::Filters::LINTABLE_REMOVED.map do |name|
      reason = Liquid::Filters::REMOVED[name]
      # `filter.removed_<name>`, two segments, because that is this file's id convention
      # and a spec asserts it. One rule per filter rather than one rule with a union
      # pattern: the whole value of the finding is the SPECIFIC reason §3.6 gives, and a
      # shared message could only say "some removed filter".
      Rule.new(id: "filter.removed_#{name}", severity: :error, scope: :liquid,
               pattern: /\|\s*#{Regexp.escape(name)}\b/,
               message: "`| #{name}` is not provided by this plugin's filter set: #{reason}")
    end.freeze

    # A surface of this plugin's OWN that is on its way out. Different from a removed
    # filter (which is gone now, with a security reason) and from a Chart.js 2 idiom
    # (which is somebody else's code): this is a name this plugin published, still
    # answers, and will stop answering.
    #
    # :warning rather than :error, and the distinction is the whole point of having two
    # severities. The template WORKS today. `Analysis#rework?` is `errors.any?`, and it
    # is what `import:plan` uses to answer "which templates need rework" — calling a
    # working template broken would make that answer useless in the release where an
    # operator most needs it. It becomes an error when the shim goes.
    #
    # Scoped to :liquid so the tag name in a `{% comment %}` explaining the migration,
    # or in prose pasted into a template header, is not a finding. That is the same
    # lesson §Findings E-14 records about `<script>` in prose.
    DEPRECATED_SURFACE_RULES = [
      Rule.new(id: 'deprecated.geo_version_map', severity: :warning, scope: :liquid,
               pattern: /\bgeo_version_map\b/,
               message: '`{% geo_version_map %}` is deprecated and is removed in the ' \
                        'next minor version. It existed because the vendor gem returned ' \
                        '`issue.version` as a bare name; the owned drop layer answers the ' \
                        'same four facts directly: use the version itself: ' \
                        '`issue.version.id`, `.effective_date`, `.status`, `.project`, ' \
                        'plus `.url`, `.roadmap_url`, `.open_issues_url`, ' \
                        '`.closed_issues_url` and `.time_url`')
    ].freeze

    # T-38 / FR-76 — "a chart whose meaning rests on colour alone fails a lint".
    #
    # --- WHY THE ONLY ERROR HERE IS ABOUT A PIE -----------------------------------------
    #
    # The plugin already does most of FR-76 by construction: `Palette` is Okabe-Ito, every
    # fill carries a darker stroke, `SvgRenderer` puts the value in a `<title>` on each
    # element and a `<desc>` on the chart, and the legend prints each series name beside its
    # swatch. What an AUTHOR can still take away is the legend, and `legend:` is the one
    # parameter that does it (`ChartSpec#default_legend` otherwise decides it from the data).
    #
    # The two cases are not equally decidable, and pretending they were is how a linter
    # starts crying wolf:
    #
    #   A PIE OR DOUGHNUT has no category axis. The legend is THE ONLY PLACE a slice is
    #   named, so switching it off leaves coloured wedges and nothing else — which is not a
    #   hypothetical: `ChartSpec#default_legend`'s own comment records shipping exactly that
    #   ("three unlabelled coloured wedges") because the default keyed on series rather than
    #   categories. Decidable from the tag alone, so it is an :error.
    #
    #   EVERY OTHER FAMILY labels its categories on the axis, so a legend is redundant for
    #   ONE series and load-bearing for several — and the series count comes from `from:` at
    #   render time, which no pattern can see. That is a :warning whose message says so, the
    #   same discipline `chartjs2.begin_at_zero_moved` follows. Making it an error would flag
    #   every single-series bar chart whose author wrote down the default.
    #
    # `suppressed_by` does the per-tag work: a `:liquid` region is ONE `{% … %}` span, so a
    # `type:` in the same tag suppresses the rule for that tag and for no other.

    # A `legend:` value `ChartTag#bool_param` reads as FALSE, matched without a callback.
    # `bool_param` answers `%w[true yes 1].include?(raw.downcase)` — so `legend: 0`,
    # `legend: off` and `legend: 10` all switch the legend off, and a rule that matched only
    # the word `false` would miss three spellings of the same defect.
    #
    # THREE THINGS HERE ARE LOAD-BEARING, and the first draft had none of them. Each was
    # measured, and each of the first two produced a false `:error` — the crying-wolf outcome
    # this rule pair's own header says it exists to avoid.
    #
    # THE TWO ATOMIC GROUPS. Written `\s*["']?(?!(?:true|yes|1)\b)`, the engine backtracks the
    # optional parts until the lookahead lands somewhere harmless: `legend: true` matched
    # because `\s*` gave back the space and `(?!true)` was then evaluated against the space,
    # and `legend: "true"` matched because `["']?` gave back the quote. An optional element in
    # front of a negative lookahead makes the lookahead optional too. `(?> … )` cannot give
    # anything back.
    #
    # `/i`, BECAUSE `bool_param` DOWNCASES. Found by an independent review: `legend: TRUE`,
    # `legend: True` and `legend: YES` all switch the legend ON and all three were reported as
    # errors. The rules that interpolate this carry `i` for the same reason —
    # `ChartSpec#resolve_type` downcases too, so `type: PIE` was a pie the pie rule could not
    # see and `type: Progress` was a progress bar the exemption did not reach.
    #
    # THE SECOND LOOKAHEAD, for the EMPTY value. `bool_param` returns its FALLBACK when the
    # raw value is nil or empty, so `legend: ""` leaves the legend at the default — on. Without
    # `(?![\s,%"'])` the pattern matched the closing quote and called that a switched-off
    # legend.
    LEGEND_OFF = /(?>[ \t]*)(?>["']?)(?!(?:true|yes|1)\b)(?![\s,%"'])/i.freeze

    CHART_ACCESSIBILITY_RULES = [
      Rule.new(id: 'chart.pie_legend_disabled', severity: :error, scope: :liquid,
               pattern: /\A\{%-?\s*chart\b(?=[\s\S]*\btype\s*:\s*["']?(?:pie|doughnut)\b)
                         [\s\S]*\blegend\s*:#{LEGEND_OFF}/xmi,
               message: 'a pie has no category axis, so its legend is the only place a ' \
                        'slice is named: switching it off leaves coloured wedges and ' \
                        'nothing else, which is meaning carried by colour alone (FR-76). ' \
                        'Colour-blind readers and greyscale printers both lose the chart. ' \
                        'Leave `legend:` off the tag and the plugin shows it whenever there ' \
                        'is more than one slice'),

      Rule.new(id: 'chart.legend_disabled', severity: :warning, scope: :liquid,
               pattern: /\A\{%-?\s*chart\b[\s\S]*\blegend\s*:#{LEGEND_OFF}/mi,
               suppressed_by: /\btype\s*:\s*["']?(?:pie|doughnut|progress)\b/i,
               message: 'the legend is what names a series. With one series that is ' \
                        'redundant and this is a false positive; with two or more it is ' \
                        'the only thing telling them apart, and colour alone is what FR-76 ' \
                        'forbids. The series count comes from `from:` at render time, so ' \
                        'no linter can tell which this is: check it, or leave `legend:` ' \
                        'off and let the plugin decide from the data')
    ].freeze

    # BUILD C — THREE RULES THAT ASK THE RUNTIME, NOT A PATTERN.
    #
    # A survey of production templates found real faults the pattern rules could not see,
    # each of which breaks at render time and none of which a regexp can decide, because the
    # answer lives in the code that will render the template:
    #
    #   liquid.parse_error       the template does not parse in STRICT mode, so the render
    #                            returns a syntax Failure and no document at all
    #   liquid.unknown_filter    `| nl2br`: strict filters make an unknown filter an error, and
    #                            the whole report fails for the sake of one line break
    #   liquid.unknown_accessor  `issue.assigned_to`: not on the drop, so it renders as an
    #                            empty string and every figure built on it is silently wrong
    #
    # Their facts come from `Knowledge` (below), which asks Liquid and the drop reference
    # rather than keeping a second list that could drift. Where the runtime cannot answer —
    # the DB-less specs load a stub Liquid — the rule says nothing instead of guessing.
    PARSE_ERROR_RULE =
      Rule.new(id: 'liquid.parse_error', severity: :error, scope: :body, pattern: nil,
               message: 'the template does not parse in strict mode, which is how it is ' \
                        'rendered: the render stops with a syntax failure and produces no ' \
                        'document. Use the line and the parser message shown to correct the ' \
                        'construct').freeze
    UNKNOWN_FILTER_RULE =
      Rule.new(id: 'liquid.unknown_filter', severity: :error, scope: :liquid, pattern: nil,
               message: 'a filter that neither Liquid nor this plugin provides. Filters are ' \
                        'strict, so the render fails here instead of printing something ' \
                        "else. Use a filter from the template guide's filter list, or write the " \
                        'transformation another way').freeze
    UNKNOWN_ACCESSOR_RULE =
      Rule.new(id: 'liquid.unknown_accessor', severity: :error, scope: :liquid, pattern: nil,
               message: 'an accessor the drop does not have. It renders as an empty value, ' \
                        'without an error, so whatever is computed from it is silently ' \
                        "wrong. Use the drop reference (the editor's sidebar) to find the accessor that exists").freeze
    RUNTIME_RULES = [PARSE_ERROR_RULE, UNKNOWN_FILTER_RULE, UNKNOWN_ACCESSOR_RULE].freeze

    PATTERN_RULES = (CHARTJS_RULES + HANDSHAKE_RULES + ENGINE_RULES +
                     LIQUID_IDIOM_RULES + REMOVED_FILTER_RULES +
                     DEPRECATED_SURFACE_RULES + CHART_ACCESSIBILITY_RULES).freeze
    RULES         = (PATTERN_RULES + [SCRIPT_INTERPOLATION_RULE, RAW_ON_DATA_RULE,
                                       HANDLER_INTERPOLATION_RULE, UNQUOTED_ATTRIBUTE_RULE] +
                     RUNTIME_RULES).freeze

    # The drop variables whose accessors are checked. Only the names a template means one
    # thing by: `version`, `user` or `field` are loop variables for all sorts of things, and
    # one false "unknown accessor" costs more credibility than a miss costs work. A variable
    # a template REBINDS (`{% assign issue = … %}`, `{% capture issue %}`) is skipped for that
    # template, because from there on nobody can say what it holds.
    CHECKED_DROP_VARIABLES = %w[issue issues project time_entry time_entries].freeze

    # What authors typed instead, to what they meant. Not exhaustive and not meant to be:
    # the rest are suggested by spelling (`DidYouMean`), and a name with no near neighbour is
    # reported without a suggestion rather than with a wrong one.
    FILTER_ALIASES = {
      'nl2br' => 'newline_to_br', 'br' => 'newline_to_br', 'strip_tags' => 'strip_html',
      'length' => 'size', 'count' => 'size', 'to_json' => 'json', 'tojson' => 'json',
      'upper' => 'upcase', 'uppercase' => 'upcase', 'lower' => 'downcase',
      'lowercase' => 'downcase', 'trim' => 'strip', 'capitalise' => 'capitalize',
      'date_format' => 'date', 'format_date' => 'date'
    }.freeze

    ACCESSOR_ALIASES = {
      'assigned_to' => 'assignee', 'assigned' => 'assignee', 'assigned_user' => 'assignee',
      'fixed_version' => 'version', 'target' => 'version', 'name' => 'subject',
      'title' => 'subject', 'created_at' => 'created_on', 'updated_at' => 'updated_on',
      'closed_at' => 'closed_on', 'due' => 'due_date', 'start' => 'start_date',
      'percent_done' => 'done_ratio', 'progress' => 'done_ratio', 'estimated' => 'estimated_hours',
      'spent' => 'spent_hours', 'is_closed' => 'closed?', 'is_private' => 'is_private?'
    }.freeze

    # What the runtime can answer, gathered once per `analyse` call (a module singleton is
    # shared by every worker thread, so nothing here is memoised on it).
    #
    #   filter?      is this name a filter the renderer will accept?  nil when unknowable
    #   accessors    { variable => [accessor names] } for CHECKED_DROP_VARIABLES, or nil
    #   syntax_check ->(body) { nil | [line, message] }, or nil when no parser is loaded
    #
    # A field that is nil switches its rule off. The specs inject their own.
    # The filter names the renderer accepts. `include?` also asks the strainer class the render
    # uses (`Liquid::IsolatedEnvironment.strainer_class`), when Liquid exposes one.
    class FilterSet
      def initialize(names, strainer)
        @names    = names.to_set
        @strainer = strainer
      end

      def include?(name)
        @names.include?(name.to_s) || (@strainer ? @strainer.invokable?(name.to_s) : false)
      end

      def names
        @names.to_a
      end
    end

    #   pinned_script ->(url) { true when the asset policy allows and pins url }, or nil
    Knowledge = Struct.new(:filters, :accessors, :syntax_check, :pinned_script,
                           keyword_init: true) do
      def pinned_script?(url)
        pinned_script ? pinned_script.call(url) == true : false
      end

      def filter?(name)
        return nil if filters.nil?

        filters.include?(name.to_s)
      end

      def accessors_of(variable)
        accessors && accessors[variable.to_s]
      end
    end

    # The filters that make an interpolation safe inside <script>.
    # `jsonify` is the vendor gem's spelling. It escapes correctly, so it is not an
    # escaping finding — but it is gem-coupled, so it is counted under usage instead.
    SAFE_SCRIPT_FILTERS = %w[json js].freeze

    # ------------------------------------------------------------------
    # Usage markers — what the template depends on
    # ------------------------------------------------------------------
    #
    # Counted inside LIQUID EXPRESSIONS ONLY, which is what makes `issue.color`
    # countable at all: a stylesheet has dozens of `color:` declarations and none of
    # them is a drop accessor.
    #
    # Grouped by the question each group answers, because different people read them:
    # the first two say which base-plugin accessors a template leans on — since
    # 2026-11-25 all of them answer again, the first group only with its providing plugin
    # installed — the third which vendor filters need replacements, the fourth is this
    # plugin's own surface and says what a re-seam may not break.
    USAGE_GROUPS = {
      # Restored on 2026-11-25 (Jan, option A): these answer again, so counting them says
      # which templates depend on the providing plugin, not what is broken. Empty or nil
      # without it.
      'base plugin accessors: need another plugin (tags: redmine_tags; story_points, color, ' \
      'day_in_state: redmine_agile; checklists: redmine_checklists; helpdesk_ticket: ' \
      'redmine_contacts_helpdesk), empty without it' => {
        'tags' => /\.\s*tags\b/,
        'story_points' => /\.\s*story_points\b/,
        'color' => /\.\s*color\b/,
        'day_in_state' => /\.\s*day_in_state\b/,
        'checklists' => /\.\s*checklists\b/,
        'helpdesk_ticket' => /\.\s*helpdesk_ticket\b/
      },
      'base plugin accessors: core' => {
        'journals' => /\.\s*journals\b/,
        'notes' => /\bissue\s*\.\s*notes\b/,
        'relations_from' => /\.\s*relations_from\b/,
        'relations_to' => /\.\s*relations_to\b/,
        'subtasks' => /\.\s*subtasks\b/,
        'custom_field_values' => /\.\s*custom_field_values\b/,
        'issues.all: one object materialised per row' => /\bissues\s*\.\s*all\b/
      },
      'gem filters' => {
        'call_method' => /\|\s*call_method\b/,
        'regex_replace' => /\|\s*regex_replace(?:_once)?\b/,
        'jsonify' => /\|\s*jsonify\b/,
        'textile / textilize' => /\|\s*textil(?:e|ize)\b/,
        'tagged_with (redmine_tags)' => /\|\s*tagged_with\b/,
        'where_exp' => /\|\s*where_exp\b/,
        'md5' => /\|\s*md5\b/,
        'group_by_custom_field' => /\|\s*group_by_custom_field\b/,
        'where_custom_field' => /\|\s*where_custom_field\b/
      },
      "this plugin's own surface" => {
        '{% sql_aggregate %}' => /\bsql_aggregate\b/,
        '{% geo_aggregate %}: legacy alias' => /\bgeo_aggregate\b/,
        '{% version_rollup %}' => /\bversion_rollup\b/,
        # Counted as well as flagged, and those are different questions: the finding
        # says "this breaks next minor", the count says "this many templates have to be
        # touched before it can be removed". Removing the count when the rule arrived
        # would have taken the second answer away at the moment it became useful.
        '{% geo_version_map %}: deprecated' => /\bgeo_version_map\b/,
        'issue.target_version' => /\.\s*target_version\b/,
        'issue.custom_field_value[…]' => /\.\s*custom_field_value\b/,
        '| json: already safe' => /\|\s*json\b/
      }
    }.freeze

    # ------------------------------------------------------------------
    # Analysis
    # ------------------------------------------------------------------

    Analysis = Struct.new(:findings, :usage, :charts, :lines, :truncated, keyword_init: true) do
      def errors
        findings.select(&:error?)
      end

      def warnings
        findings.reject(&:error?)
      end

      # "Which templates need rework" (T-02's Accept list) is exactly this.
      def rework?
        errors.any?
      end

      def chart_types
        charts.map { |chart| chart.type || '(type not found)' }
      end
    end

    class << self
      # --- THE TWO REGION LISTS ARE COMPUTED ONCE HERE AND PASSED DOWN (T-37) ---
      #
      # They used to be recomputed by every caller that wanted them: once per :script
      # rule, once per :liquid rule, and once more for the usage table — so a template
      # with 4 000 Liquid expressions scanned itself about fifty times. Measured on a
      # 116 KB body of `<p>x {{ issue.subject }}</p>`: **1.21 s**, and 11.7 s for the
      # same body written with one multi-byte character per line, because character
      # indexing into a multi-byte String is O(index) and every one of those passes pays
      # it again.
      #
      # T-37 is the task that puts the linter behind a synchronous page request, so it is
      # the task that has to care. Both lists are PURE functions of `text`, which is why
      # threading them through is a safe change rather than a rewrite — and why they are
      # passed as arguments rather than memoised in an ivar: this is a module, its
      # singleton is shared by every Puma thread, and a memo on it would be a race
      # between two authors' templates.
      #
      # `extra_lists:` (build H2) is the list NAMES the template declares, or nil for a
      # caller that does not know them (the import survey, the rake task, the gallery
      # check). Only the editor passes it, and only then are the two extra-list rules asked.
      def analyse(body, knowledge: runtime_knowledge, extra_lists: nil)
        text, truncated = bound(body.to_s)
        text = scannable(text)
        scripts = script_regions(text)
        liquid  = liquid_regions_with_offsets(text)
        findings = findings_for(text, truncated, scripts, liquid, knowledge)
        unless extra_lists.nil?
          findings = (findings + extra_list_findings(text, liquid, extra_lists))
                     .sort_by { |finding| [finding.line, finding.rule] }
        end

        Analysis.new(
          findings: findings,
          usage: usage_for(liquid),
          charts: charts_for(text),
          lines: text.count("\n") + 1,
          truncated: truncated
        )
      end

      # FR-71's editor panel wants findings alone.
      def lint(body)
        analyse(body).findings
      end

      def rules
        RULES
      end

      # ----------------------------------------------------------------
      # Bounding
      # ----------------------------------------------------------------

      def bound(text)
        return [text, false] if text.bytesize <= MAX_BODY_BYTES

        # byteslice can cut a multi-byte character in half; scrub rather than raise,
        # and report the truncation so no reader mistakes a short finding list for a
        # clean template.
        [text.byteslice(0, MAX_BODY_BYTES).to_s.scrub(''), true]
      end

      # --- THE BODY IS SCANNED AS BYTES, AND THE REASON IS MEASURED (T-37) ---
      #
      # Every offset in this module is an index into `text`, and `String#[]` /
      # `String#index` / `Regexp#match(str, pos)` are **O(index)** on a multi-byte String:
      # Ruby has to walk the encoding from the start to find the nth character. So a
      # template containing one accented letter made the whole analysis quadratic —
      # `analyse` took **35.6 s** on a 512 KiB body of `é`, which is exactly
      # MAX_BODY_BYTES, so the bound did not protect it. Reported to the curator during
      # T-38 as a hold-a-worker defect; T-37 is the task that puts this behind a
      # synchronous page request, so it is the task that fixes it.
      #
      # `String#b` gives a BINARY copy, where a character is a byte and indexing is O(1).
      # Three properties make it safe rather than clever, and each is asserted:
      #
      #   EVERY PATTERN IN THIS FILE IS ASCII-ONLY, so matching is unchanged — a
      #   spec walks PATTERN_RULES, USAGE_GROUPS and the interpolation rule and fails on
      #   the first non-ASCII source, because a UTF-8 regexp against a BINARY subject
      #   raises Encoding::CompatibilityError rather than quietly matching differently.
      #
      #   THE LINE NUMBER IS UNCHANGED, because it counts `\n` and a newline is one byte
      #   which cannot appear inside a UTF-8 sequence (continuation bytes are all ≥ 0x80).
      #
      #   THE COLUMN AND THE EXCERPT ARE DECODED BACK before they leave, so both are still
      #   counted in CHARACTERS. That is what `#finding` and `#excerpt_at` do, and the
      #   multi-byte examples in the spec are what hold it.
      #
      # It also stops `analyse` RAISING on a body that is not valid UTF-8 (a stray byte in
      # a pasted template used to reach `Regexp#match` and produce
      # `ArgumentError: invalid byte sequence`) — the bytes are now scrubbed out of the
      # excerpt instead, which is the visible-degradation answer rather than a 500.
      def scannable(text)
        text.b
      end

      # Back to UTF-8 for anything a reader sees. `scrub` because the body may have been
      # cut mid-character by `bound`, or may never have been valid UTF-8 at all.
      def decode(bytes)
        bytes.to_s.dup.force_encoding(Encoding::UTF_8).scrub('')
      end

      # ----------------------------------------------------------------
      # Findings
      # ----------------------------------------------------------------

      def findings_for(text, truncated, scripts, liquid, knowledge)
        found = PATTERN_RULES.flat_map { |rule| pattern_findings(text, scripts, liquid, rule, knowledge) }
        found += script_interpolation_findings(text, scripts)
        found += raw_on_data_findings(text, liquid)
        found += attribute_context_findings(text, scripts, liquid)
        found += runtime_findings(text, liquid, knowledge, truncated)
        found << truncation_finding(text) if truncated
        collapse(found).sort_by { |finding| [finding.line, finding.rule] }
      end

      # ----------------------------------------------------------------
      # Extra lists (build H2)
      # ----------------------------------------------------------------

      EXTRA_LIST_USE_RE  = /(?<![\w.\-])queries\s*\.\s*([A-Za-z_][A-Za-z0-9_]*)/
      EXTRA_LIST_SLOT_RE = /\bquery_slot\s*:\s*(?:"([^"]*)"|'([^']*)'|([A-Za-z_][A-Za-z0-9_]*))/
      # `queries["lessons"]` names a list; `queries[slot]` may read any of them, so a template
      # that indexes by a variable is not told a declared list goes unread (the multiview
      # loops over its list names that way).
      EXTRA_LIST_INDEX_RE = /(?<![\w.-])queries\s*\[\s*(?:"([^"]*)"\s*\]|'([^']*)'\s*\]|(?=[A-Za-z_]))/

      # Two warnings, both about the "Extra lists (advanced)" section of the same form:
      #
      #   extra_lists.undeclared   `queries.<x>` or `query_slot: x` for a list the template
      #                            does not declare — it renders as nothing, silently.
      #   extra_lists.unused       a declared list nothing reads — every block owner is
      #                            asked to choose a query that changes nothing.
      #
      # Warnings, not errors: the template renders either way, and the second one is a
      # normal state while an author is still writing. A template that rebinds `queries`
      # itself (`{% assign queries = … %}`) is not checked for the first rule, because the
      # variable is then not ours.
      def extra_list_findings(text, liquid, declared)
        declared = Array(declared).map(&:to_s)
        rebound = rebound_variables(liquid).include?('queries')
        used = {}
        dynamic = false
        found = []

        liquid.each do |region_offset, region|
          uses = []
          unless rebound
            each_match(mask_strings(region), EXTRA_LIST_USE_RE).each do |match|
              uses << [decode(match[1]), match.begin(1)]
            end
          end
          each_match(region, EXTRA_LIST_SLOT_RE).each do |match|
            group = (1..3).find { |index| match[index] }
            uses << [decode(match[group]), match.begin(group)] if group
          end
          unless rebound
            each_match(region, EXTRA_LIST_INDEX_RE).each do |match|
              group = match[1] ? 1 : 2
              if match[group].nil?
                dynamic = true
              elsif !match[group].empty?
                uses << [decode(match[group]), match.begin(group)]
              end
            end
          end

          uses.each do |name, offset|
            used[name] = true
            next if declared.include?(name)

            found << finding('extra_lists.undeclared', :warning, text, region_offset + offset,
                             "`#{name}` is not an extra list this template declares, so it " \
                             'is always empty. Declare it under "Extra lists (advanced)", or ' \
                             'correct the name.')
          end
        end

        (dynamic ? [] : declared - used.keys).each do |name|
          found << finding('extra_lists.unused', :warning, text, 0,
                           "The extra list `#{name}` is declared but the template never reads " \
                           "it. Use `queries.#{name}` or `query_slot: #{name}`, or remove it " \
                           'from "Extra lists (advanced)".')
        end
        collapse(found)
      end

      # One finding per (rule, line), carrying how many times it matched there.
      def collapse(findings)
        findings.group_by { |finding| [finding.rule, finding.line] }.map do |_key, group|
          group.first.dup.tap { |finding| finding.count = group.length }
        end
      end

      def pattern_findings(text, scripts, liquid, rule, knowledge = nil)
        regions = case rule.scope
                  when :script then scripts
                  when :liquid then liquid
                  else [[0, text]]
                  end

        regions.flat_map do |region_offset, region|
          next [] if rule.suppressed_by && rule.suppressed_by.match?(region)

          match_offsets(region, rule.pattern).filter_map do |offset|
            next if rule.id == CDN_SCRIPT_RULE_ID && cdn_script_pinned?(region, offset, knowledge)

            finding(rule.id, rule.severity, text, region_offset + offset, rule.message)
          end
        end
      end

      # The `src` of the `<script>` the CDN rule matched at `offset`, asked of the asset policy.
      def cdn_script_pinned?(region, offset, knowledge)
        return false if knowledge.nil?

        # `\G` anchors at `offset` without copying the rest of the body, and `\s` before `src`
        # keeps a `data-src` from being read as the address.
        match = region.match(/\G<script\b[^>]*?\ssrc\s*=\s*["']([^"']*)/, offset)
        !match.nil? && knowledge.pinned_script?(CGI.unescapeHTML(decode(match[1])))
      end

      # Every `{{ … }}` inside a <script> body whose filter chain does not end in a
      # safe filter. Only OUTPUT is checked: `{% if %}` inside a script is control
      # flow and emits nothing into the JS.
      def script_interpolation_findings(text, scripts)
        rule = SCRIPT_INTERPOLATION_RULE

        scripts.flat_map do |region_offset, region|
          each_match(region, /\{\{(.*?)\}\}/m).reject { |match| safe_interpolation?(match[1]) }
                                              .map do |match|
            message = join_interpolation?(match[1]) ? "#{rule.message}. #{SCRIPT_JOIN_HINT}" : rule.message
            finding(rule.id, rule.severity, text, region_offset + match.begin(0), message)
          end
        end
      end

      def join_interpolation?(expression)
        expression.to_s.split('|').map(&:strip).last.to_s.match?(/\Ajoin\b/)
      end

      # The LAST filter in the chain decides. `{{ x | json | upcase }}` is NOT safe —
      # upcase runs after json and can reintroduce a quote — so this deliberately does
      # not just ask whether `json` appears somewhere in the expression.
      def safe_interpolation?(expression)
        segments = expression.to_s.split('|').map(&:strip)
        return false if segments.length < 2

        SAFE_SCRIPT_FILTERS.include?(segments.last.to_s[/\A[a-z_]+/])
      end

      # ----------------------------------------------------------------
      # Escape by default (2026-12-12)
      # ----------------------------------------------------------------

      # Words that are values, not variables.
      LITERAL_WORDS = %w[true false nil null empty blank and or contains].freeze

      # `{{ x | raw }}`, `{% echo x | raw %}` and `{% assign y = x | raw %}` whose input names
      # a variable the template did not build from its own markup.
      #
      # TRUSTED is computed, not listed: a variable is author-written when EVERY place the
      # template binds it is a `{% capture %}` or an `assign` whose expression names only
      # literals and other trusted variables. Anything never bound in the template (`issue`,
      # `project`, `rows`, a tag's `assign_to:`) and every `for` variable is data. The greatest
      # fixpoint, so two literals assigned from each other stay trusted.
      def raw_on_data_findings(text, liquid)
        rule = RAW_ON_DATA_RULE
        trusted = trusted_variables(liquid)

        statements(liquid).filter_map do |offset, statement|
          next unless statement.start_with?('{{') || statement.match?(/\A(?:\{%-?\s*)?(?:assign|echo)\b/)

          masked = mask_strings(statement)
          raw = /\|\s*raw\b/.match(masked)
          next if raw.nil?

          input = masked[0...raw.begin(0)].sub(/\A\{\{-?|\A(?:\{%-?\s*)?echo\b/, '')
          input = input.sub(/\A(?:\{%-?\s*)?assign\s+[A-Za-z_][A-Za-z0-9_]*\s*=/, '')
          data = expression_roots(input).reject { |name| trusted.include?(name) }
          next if data.empty?

          finding(rule.id, rule.severity, text, offset + raw.begin(0),
                  "#{rule.message}. Data here: #{data.map { |name| "`#{decode(name)}`" }.join(', ')}")
        end
      end

      # Every Liquid region, with each line of a `{% liquid %}` tag as a statement of its own
      # (`echo x | raw`, `assign t = x | raw`), so a raw inside one is not missed (review E5).
      def statements(liquid)
        liquid.flat_map do |offset, region|
          next [[offset, region]] unless region.match?(/\A\{%-?\s*liquid\b/)

          body_start = region.index(/liquid\b/) + 6
          position = offset + body_start
          region[body_start..].sub(/-?%\}\z/, '').split("\n", -1).map do |line|
            entry = [position + (line.length - line.lstrip.length), line.strip]
            position += line.length + 1
            entry
          end
        end
      end

      # The root names an expression reads: `issue.subject | append: user.name` -> issue, user.
      # Strings are already blanked; filter names (after `|`) and keyword names (`x:`) are not
      # variables, and neither is anything after a `.` or inside `[...]`'s literal.
      def expression_roots(masked)
        cleaned = masked.gsub(/\|\s*[A-Za-z_][A-Za-z0-9_]*/, ' ')
                        .gsub(/[A-Za-z_][A-Za-z0-9_]*\s*:(?!:)/, ' ')
                        .sub(/-?\}\}\z|-?%\}\z/, '')
        cleaned.scan(/(?<![\w.])([A-Za-z_][A-Za-z0-9_]*\??)/).flatten
               .reject { |name| LITERAL_WORDS.include?(name) }.uniq
      end

      def trusted_variables(liquid)
        bindings = Hash.new { |hash, key| hash[key] = [] }
        statements(liquid).each do |_offset, statement|
          masked = mask_strings(statement)
          # A tag's `assign_to:` (sql_aggregate, version_rollup, …) binds DATA (review E5).
          # Quoted or not: the name is read from the statement itself, not from the masked copy.
          statement.scan(/\bassign_to\s*:\s*["']?([A-Za-z_][A-Za-z0-9_]*)/) { |name,| bindings[name] << [:data] }
          if (m = masked.match(/\A(?:\{%-?\s*)?capture\s+([A-Za-z_][A-Za-z0-9_]*)/))
            bindings[m[1]] << []
          elsif (m = masked.match(/\A(?:\{%-?\s*)?assign\s+([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)\z/m))
            bindings[m[1]] << expression_roots(m[2])
          elsif (m = masked.match(/\A(?:\{%-?\s*)?(?:for|tablerow)\s+([A-Za-z_][A-Za-z0-9_]*)\s+in\b/))
            bindings[m[1]] << [:data]
          end
        end

        trusted = bindings.keys
        loop do
          kept = trusted.select do |name|
            bindings[name].all? { |roots| roots.all? { |root| trusted.include?(root) } }
          end
          break if kept.length == trusted.length

          trusted = kept
        end
        trusted
      end

      # Where each `{{ … }}` / `{% echo %}` lands, read by the same tokenizer the renderer uses
      # (`Liquid::HtmlContext`), fed the literal text between Liquid regions and one placeholder
      # character per region. A regexp over the text before each expression missed
      # `onclick="if (n > 0) f('{{ x }}')"`, `<b/onclick=…>` and `class=status-{{ x }}`
      # (independent review, second pass); the tokenizer reads them as an HTML parser does.
      #
      #   in an `on…` attribute value, quoted or not   html.handler_interpolation, unless the
      #                                                 last filter is `js` or `json`
      #   in an unquoted attribute value                html.unquoted_attribute
      #
      # Linear over the template, with the comment and raw spans skipped as everywhere else.
      def attribute_context_findings(text, _scripts, liquid)
        html = Liquid::HtmlContext.new
        cursor = 0
        liquid.flat_map do |offset, region|
          html.feed(text[cursor...offset])
          cursor = offset + region.length
          found = attribute_findings(text, offset, region, html)
          html.feed(Liquid::HtmlContext::PLACEHOLDER)
          found
        end
      end

      # The two checks are INDEPENDENT (cross-review of 138969b, minor): `onclick={{ x | js }}`
      # is safe JavaScript and still an unquoted attribute, and `| js` keeps spaces and `=`.
      def attribute_findings(text, offset, region, html)
        output = region.start_with?('{{') || region.match?(/\A\{%-?\s*echo\b/)
        return [] unless output && html.in_value?

        rules = []
        rules << UNQUOTED_ATTRIBUTE_RULE if html.value_quote == :unquoted
        if html.attribute.start_with?('on')
          expression = region.sub(/\A\{\{-?|\A\{%-?\s*echo\b/, '').sub(/-?[}%]\}\z/, '')
          rules << HANDLER_INTERPOLATION_RULE unless safe_interpolation?(expression)
        end
        rules.map { |rule| finding(rule.id, rule.severity, text, offset, rule.message) }
      end

      def truncation_finding(text)
        # COLUMN 1 AND NOT THE END OF THE LINE. This finding is about the body rather
        # than about a place in it: the cut is at MAX_BODY_BYTES, which is a BYTE
        # offset, and pointing a character column at it would be a precise-looking
        # number that is wrong on any body containing one multi-byte character.
        Finding.new(rule: 'body.truncated', severity: :warning, line: text.count("\n") + 1,
                    column: 1, excerpt: '',
                    message: "body is larger than #{MAX_BODY_BYTES} bytes and was linted up to " \
                             'that point only: findings past it are not reported')
      end

      # ONE SLICE FOR BOTH NUMBERS. `line` counts the newlines before the match and
      # `column` counts the characters after the last of them, so they are two readings
      # of the same string and cannot contradict each other. Computing the column from a
      # second `rindex` over the whole text would also work and would be one more place
      # for an off-by-one to live.
      #
      # `text` is BINARY here (see `#scannable`), so the head is sliced in bytes and the
      # COLUMN IS DECODED — the character count is what a person reads off their editor's
      # status bar, and the byte count is off by one per accented letter on the line.
      def finding(id, severity, text, offset, message)
        head = text[0, offset].to_s
        last_break = head.rindex("\n")
        line_head = last_break.nil? ? head : head[(last_break + 1)..].to_s

        Finding.new(rule: id, severity: severity,
                    line: head.count("\n") + 1,
                    column: decode(line_head).length + 1,
                    excerpt: excerpt_at(text, offset), message: message)
      end

      # ----------------------------------------------------------------
      # Rules that ask the runtime (build C)
      # ----------------------------------------------------------------

      def runtime_knowledge
        Knowledge.new(filters: runtime_filters, accessors: runtime_accessors,
                      syntax_check: runtime_syntax_check, pinned_script: runtime_pinned_script)
      end

      # Every name the renderer will accept as a filter: Liquid's own and this plugin's owned
      # modules (added per render, `Filters.modules`), asked of the strainer class the render
      # uses. Not what another plugin registered globally: the renderer does not see that
      # either (`Liquid::IsolatedEnvironment`). nil — not an empty set — when Liquid is not
      # the real gem or one of the modules is not loaded, because an empty set would call
      # every filter in the template unknown.
      def runtime_filters
        return nil unless defined?(::Liquid::StandardFilters) &&
                          ::Liquid::StandardFilters.respond_to?(:public_instance_methods)
        return nil unless defined?(::Liquid::Context) && ::Liquid::Context.method_defined?(:strainer)

        require_relative 'liquid/isolated_environment'
        modules = RedmineReporterDashboards::Liquid::Filters.modules
        names = ([::Liquid::StandardFilters] + modules).flat_map { |mod| mod.public_instance_methods.map(&:to_s) }
        strainer = RedmineReporterDashboards::Liquid::IsolatedEnvironment.strainer_class(modules)
        FilterSet.new(names, strainer.respond_to?(:invokable?) ? strainer : nil)
      end

      # The installation's asset policy, which only a booted app has (`Setting`). nil
      # elsewhere, and the CDN rule then warns on every CDN script, as it did before pins.
      def runtime_pinned_script
        return nil unless defined?(::Setting) && RedmineReporterDashboards.respond_to?(:plugin_settings)

        require_relative 'assets/policy'
        policy = RedmineReporterDashboards::Assets::Policy.from_settings(RedmineReporterDashboards.plugin_settings,
                                                                         origin: RedmineReporterDashboards.asset_origin)
        ->(url) { policy.pins_active? && !policy.pin_for(url).nil? }
      end

      # `{ 'issue' => [names…], … }` from the drop reference — the same declaration the editor's
      # sidebar prints and `script/gates/drop_reference_parity.sh` holds equal to the runtime.
      def runtime_accessors
        return nil unless defined?(::Liquid::Drop) && ::Liquid::Drop.respond_to?(:invokable_methods)

        require_relative 'liquid/drop_reference'
        RedmineReporterDashboards::Liquid::DropReference.sections.each_with_object({}) do |section, out|
          next unless CHECKED_DROP_VARIABLES.include?(section.variable)

          out[section.variable] = section.accessors.map(&:name)
        end
      end

      # One parser, the renderer's: `TemplateRenderer#syntax_failure` goes through `parse`,
      # the single parse site (`script/gates/single_parse.sh`), under the policy a report is
      # rendered with. Needs the real gem and the plugin's tags registered, i.e. a booted app.
      def runtime_syntax_check
        return nil unless defined?(::Liquid::Template) && ::Liquid::Template.respond_to?(:parse)

        require_relative 'liquid/template_renderer'
        renderer = RedmineReporterDashboards::Liquid::TemplateRenderer.new(
          policy: RedmineReporterDashboards::Liquid::ExecutionPolicy.preview
        )
        lambda do |body|
          failure = renderer.syntax_failure(body)
          failure && [failure.line, failure.detail.to_s]
        rescue ::Liquid::Error => e
          # `parse` rescues only SyntaxError; Liquid raises StackLevelError ("Nesting too deep")
          # for a pathologically nested body, and that must be a finding, not a 500 on the
          # page the author needs in order to fix it.
          [nil, e.message.to_s]
        end
      end

      def runtime_findings(text, liquid, knowledge, truncated)
        found = []
        found += parse_findings(text, knowledge) unless truncated
        found += filter_findings(text, liquid, knowledge)
        found + accessor_findings(text, liquid, knowledge)
      end

      # A `bound`-truncated body would fail at the cut and report a syntax error the author
      # did not write, so the parse is skipped for it; the truncation finding says why.
      def parse_findings(text, knowledge)
        check = knowledge.syntax_check
        return [] if check.nil?

        line, detail = check.call(decode(text))
        return [] if detail.nil?

        rule   = PARSE_ERROR_RULE
        line   = line.to_i.positive? ? line.to_i : 1
        offset = line_offset(text, line)
        message = "#{rule.message}: #{detail.sub(/\ALiquid syntax error(?: \(line \d+\))?: /, '')}"
        [finding(rule.id, rule.severity, text, offset, message)]
      end

      # Byte offset of the first character of line `n` (1-based), clamped to the text.
      def line_offset(text, number)
        offset = 0
        (number - 1).times do
          newline = text.index("\n", offset)
          break if newline.nil?

          offset = newline + 1
        end
        offset
      end

      # Filters live in `{{ … }}` and in the tags that take an expression (`assign`, `echo`).
      # String literals are blanked first, so a `|` inside "a|b" is not a filter and a quoted
      # word is not a name. The filter name is the identifier after each remaining `|`.
      def filter_findings(text, liquid, knowledge)
        return [] if knowledge.filters.nil?

        rule = UNKNOWN_FILTER_RULE
        liquid.flat_map do |region_offset, region|
          next [] unless region.start_with?('{{') || region.match?(/\A\{%-?\s*(?:assign|echo)\b/)

          masked = mask_strings(region)
          each_match(masked, /\|\s*([A-Za-z_][A-Za-z0-9_]*)/).filter_map do |match|
            name = decode(match[1])
            next if knowledge.filter?(name) ||
                    RedmineReporterDashboards::Liquid::Filters::LINTABLE_REMOVED.include?(name)

            finding(rule.id, rule.severity, text, region_offset + match.begin(1),
                    "`| #{name}` is not a filter this plugin or Liquid provides. Filters are " \
                    "strict, so the render fails at this line.#{suggestion(name, FILTER_ALIASES, knowledge.filters)}")
          end
        end
      end

      # `issue.assigned_to`, `time_entry.hourz`: the first accessor after a known variable.
      def accessor_findings(text, liquid, knowledge)
        return [] if knowledge.accessors.nil?

        rule     = UNKNOWN_ACCESSOR_RULE
        rebound  = rebound_variables(liquid)
        variables = CHECKED_DROP_VARIABLES - rebound
        return [] if variables.empty?

        pattern = /(?<![\w.\-])(#{variables.join('|')})\s*\.\s*([A-Za-z_][A-Za-z0-9_]*\??)/
        liquid.flat_map do |region_offset, region|
          each_match(mask_strings(region), pattern).filter_map do |match|
            variable = decode(match[1])
            name     = decode(match[2])
            known    = knowledge.accessors_of(variable)
            next if known.nil? || known.include?(name)

            finding(rule.id, rule.severity, text, region_offset + match.begin(2),
                    "`#{variable}.#{name}` is not an accessor of the #{variable} drop: it renders " \
                    "as empty, with no error, and whatever is computed from it is wrong." \
                    "#{suggestion(name, ACCESSOR_ALIASES, known, prefix: "#{variable}.")}")
          end
        end
      end

      # Variables the template assigns or captures itself. After `{% assign issue = … %}`
      # nobody can say what `issue` is, so its accessors are not checked.
      def rebound_variables(liquid)
        names = liquid.flat_map do |_offset, region|
          source = decode(region)
          found  = source.scan(/\b(?:assign|capture|increment|decrement)\s+([A-Za-z_][A-Za-z0-9_]*)/).flatten
          # `{% for issue in buckets %}` rebinds `issue`; `{% for issue in issues %}` is the
          # ordinary loop the drop is for, so only a collection that is not its plural does.
          source.scan(/\b(?:for|tablerow)\s+([A-Za-z_][A-Za-z0-9_]*)\s+in\s+([^\s%}]+)/) do |var, collection|
            found << var unless collection.match?(/(?:\A|\.)#{Regexp.escape(var)}s\z/)
          end
          # `{% render 'x', issue: foo %}` passes a variable of that name into the snippet.
          found.concat(source.scan(/\brender\b[^%}]*?[,\s]([A-Za-z_][A-Za-z0-9_]*)\s*:/).flatten)
          found
        end
        names.reject(&:empty?).uniq
      end

      # The region with every quoted string blanked to spaces of the same length, so offsets
      # into it are offsets into the original. A string never closed is blanked to its end.
      def mask_strings(region)
        region.gsub(/"[^"]*"?|'[^']*'?/) { |quoted| ' ' * quoted.length }
      end

      # " Use `newline_to_br`." / " Did you mean `issue.assignee`?" / "".
      def suggestion(name, aliases, pool, prefix: '')
        pool = pool.respond_to?(:names) ? pool.names : pool.to_a
        if (target = aliases[name]) && pool.include?(target)
          " Use `#{prefix}#{target}`."
        elsif (guess = spelling_suggestion(name, pool))
          " Did you mean `#{prefix}#{guess}`?"
        else
          ''
        end
      end

      def spelling_suggestion(name, pool)
        return nil unless defined?(::DidYouMean::SpellChecker)

        ::DidYouMean::SpellChecker.new(dictionary: pool.map(&:to_s)).correct(name).first
      end

      # ----------------------------------------------------------------
      # Usage
      # ----------------------------------------------------------------

      # TAKES THE REGION LIST `analyse` ALREADY BUILT (T-37), rather than scanning the
      # body a second time for the same `{{ … }}` spans.
      def usage_for(liquid)
        bodies = liquid_bodies(liquid)

        USAGE_GROUPS.each_with_object({}) do |(group, markers), out|
          counts = markers.each_with_object({}) do |(label, pattern), inner|
            hits = bodies.sum { |region| region.scan(pattern).length }
            inner[label] = hits if hits.positive?
          end
          out[group] = counts unless counts.empty?
        end
      end

      # The inside of every `{{ … }}` and `{% … %}`.
      # Usage counting asks a different question from a finding — "what does this
      # template DEPEND on", not "what breaks" — but it gets the same answer about
      # comments, and for the same reason. A `{% sql_aggregate %}` inside a
      # `{% comment %}` is not a dependency; counting it would tell an operator planning
      # a migration that a template needs work it does not need. So the two share
      # `inert_spans`, and the asymmetry that would otherwise develop between the
      # finding list and the usage table cannot.
      def liquid_bodies(liquid)
        liquid.map do |_offset, region|
          region.sub(/\A\{[{%]-?/, '').sub(/-?[%}]\}\z/, '')
        end
      end

      # ----------------------------------------------------------------
      # Charts
      # ----------------------------------------------------------------

      def charts_for(text)
        each_match(text, /new\s+Chart\s*\(/).map do |match|
          offset = match.begin(0)
          Chart.new(line: line_at(text, offset), type: chart_type_at(text, offset))
        end
      end

      # `decode` because `text` is BINARY (see `#scannable`) and this string is printed:
      # the pattern only admits ASCII, so nothing changes but the encoding label, and a
      # BINARY string reaching a view is the kind of thing that surfaces three layers away.
      def chart_type_at(text, offset)
        found = text[offset, CHART_TYPE_WINDOW].to_s[/\btype\s*:\s*["']([a-zA-Z]+)["']/, 1]
        found && decode(found)
      end

      # ----------------------------------------------------------------
      # Scanning
      # ----------------------------------------------------------------

      # [offset, body] per <script> element. Deliberately NOT Regexp.last_match after
      # `to_enum(:scan, …)`: `$~` is frame-local, so reading it from inside an
      # enumerator block is an idiom that works by accident. `Regexp#match(str, pos)`
      # returns the MatchData directly and cannot be confused by a nested scan.
      # PARSED, NOT MATCHED — T-19's acceptance list requires it, and the reason is that
      # the rule this feeds is the one the security review ranked highest. Getting "where
      # is the script" wrong means answering the right question about the wrong text.
      #
      # `Liquid::HtmlScanner` walks the document's states once. What that buys over the
      # regexp this replaced, each with a spec: a commented-out `<script>` is not code, a
      # `>` inside an attribute value does not end the tag, a `>` inside a Liquid
      # expression is not markup, and `<style>` is raw text but is not script. The first
      # two produced WRONG findings rather than missing ones, and a linter that cries wolf
      # is a linter somebody switches off.
      def script_regions(text)
        Liquid::HtmlScanner.new(text).script_regions.map do |region|
          [region.content_offset, region.content]
        end
      end

      # `{{ … }}` and `{% … %}` WITH their offsets, so a :liquid rule reports a real line.
      # `liquid_regions` below drops the offsets because `usage_for` only counts; a
      # finding needs somewhere to point.
      #
      # MINUS the bodies of `{% comment %}` and `{% raw %}`, which is the same decision
      # `HtmlScanner` already makes about `<script>` and for the same measured reason
      # (§Findings E-14: prose that MENTIONS a construct is not that construct, and a
      # linter confidently wrong about a correct template gets switched off). It is also
      # what Liquid does: a comment body is never rendered and a raw body is rendered
      # literally, so neither can be the construct a rule is about. The rule that made
      # this bite was T-20's deprecation warning — the example template's own header
      # comment explains the migration, and naming the retired tag there produced a
      # finding against a template that had already been migrated.
      def liquid_regions_with_offsets(text)
        inert = inert_spans(text)

        each_match(text, /\{\{.*?\}\}|\{%.*?%\}/m)
          .reject { |match| inert.any? { |span| span.cover?(match.begin(0)) } }
          .map { |match| [match.begin(0), match[0]] }
      end

      def inert_spans(text)
        each_match(text, INERT_BLOCK_RE).map { |match| (match.begin(0)...match.end(0)) }
      end

      def each_match(text, pattern)
        return [] if pattern.nil?

        found = []
        position = 0
        while (match = pattern.match(text, position))
          found << match
          # A zero-width match would otherwise loop for ever. None of the patterns
          # here can match empty, but the guard costs one comparison and the failure
          # it prevents is a hang rather than a wrong answer.
          position = match.end(0) > match.begin(0) ? match.end(0) : match.begin(0) + 1
        end
        found
      end

      def match_offsets(text, pattern)
        each_match(text, pattern).map { |match| match.begin(0) }
      end

      def line_at(text, offset)
        text[0, offset].to_s.count("\n") + 1
      end

      # THE LINE IS CUT AT ITS OWN NEWLINE, not out of a copy of the rest of the document.
      # `text[start..]` allocated everything after the match to read one line from it,
      # which is O(n) per finding — cheap on a template with three findings and not on one
      # with three hundred.
      #
      # DECODED FIRST, TRUNCATED AFTER: EXCERPT_LIMIT is a limit on what a reader sees, so
      # it counts characters. Cutting the bytes first would also cut a character in half.
      def excerpt_at(text, offset)
        start = text.rindex("\n", offset)
        start = start.nil? ? 0 : start + 1
        stop  = text.index("\n", start) || text.length
        line  = decode(text[start...stop]).strip
        line.length > EXCERPT_LIMIT ? "#{line[0, EXCERPT_LIMIT]}…" : line
      end
    end
  end
end
