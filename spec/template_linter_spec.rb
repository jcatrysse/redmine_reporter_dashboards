# frozen_string_literal: true

require_relative 'spec_helper'
require_relative '../lib/redmine_reporter_dashboards/template_linter'

# The linter is pure string work, so it is tested here, DB-less, on every supported
# Redmine. Two things this file is built to prove, beyond "the regex matches":
#
#   1. every rule has a NEGATIVE case. A rule that only ever fires is indistinguishable
#      from a rule that always fires, and the second one gets switched off within a week.
#   2. SCOPE holds. `color:` in a stylesheet is not `issue.color`, and `legend:` in CSS
#      is not a Chart.js option. Scope is what makes the counts worth reading, so it is
#      asserted per scope rather than assumed from the constant.
RSpec.describe RedmineReporterDashboards::TemplateLinter do
  def script(body)
    "<script>\n#{body}\n</script>"
  end

  describe 'the rule table itself' do
    it 'gives every rule an id, a severity this file knows, and a scope' do
      described_class.rules.each do |rule|
        expect(rule.id).to match(/\A[a-z_0-9]+\.[a-z_0-9]+\z/), "#{rule.inspect} has an odd id"
        expect(described_class::SEVERITIES).to include(rule.severity), rule.id
        expect(described_class::SCOPES).to include(rule.scope), rule.id
        expect(rule.message.to_s.length).to be > 30, "#{rule.id}'s message says too little"
      end
    end

    it 'has unique rule ids' do
      ids = described_class.rules.map(&:id)

      expect(ids.tally.select { |_id, n| n > 1 }).to eq({})
    end

    # T-37 — THE PROPERTY THE BYTE SCAN RESTS ON.
    #
    # `analyse` binds the body to BINARY so that indexing is O(1) instead of O(index) on a
    # multi-byte template (see `#scannable` — the measurement is 35.6 s → 0.002 s). That is
    # only equivalent while every pattern is ASCII-only: a regexp whose SOURCE contains a
    # non-ASCII character raises `Encoding::CompatibilityError` against a BINARY subject,
    # so the failure would be an exception in front of an author rather than a wrong
    # finding — but it would be an exception nobody met until a template happened to reach
    # that rule. This example is what stops a rule being added with `é` in its pattern.
    it 'has an ASCII-only pattern for every rule, which is what makes the byte scan safe' do
      # One rule carries no pattern of its own — the FR-19 interpolation rule is matched
      # by a method rather than by a regexp — so a nil is a legitimate answer here and
      # not a hole in the check.
      offenders = described_class.rules.select(&:pattern)
                                .reject { |rule| rule.pattern.source.ascii_only? }
      suppressors = described_class.rules.select(&:suppressed_by)
                                  .reject { |rule| rule.suppressed_by.source.ascii_only? }

      expect(offenders.map(&:id)).to eq([])
      expect(suppressors.map(&:id)).to eq([])
    end

    it 'has an ASCII-only pattern for every usage marker too' do
      offenders = described_class::USAGE_GROUPS.flat_map do |group, markers|
        markers.reject { |_label, pattern| pattern.source.ascii_only? }
               .map { |label, _pattern| "#{group} / #{label}" }
      end

      expect(offenders).to eq([])
    end

    it 'says what to do, not only what is wrong' do
      # Every message names the replacement or the reason. A finding an author cannot
      # act on is a finding they learn to ignore.
      described_class.rules.each do |rule|
        # ONE LINE, no `/x`. The extended flag strips insignificant whitespace, which
        # turns `write the` into `writethe` and silently stops matching — found the
        # hard way while adding the last four alternatives.
        expect(rule.message).to match(
          /v3|v4|owned|engine|document request|json|js|chart layer|readiness|replaced|vendors|write the|ask the|use the|leave `legend:`|not provided by/i
        ), "#{rule.id}'s message offers no way forward"
      end
    end
  end

  describe 'Chart.js 2 idioms' do
    {
      'chartjs2.scales_axes' => 'scales: { xAxes: [{}] }',
      'chartjs2.horizontal_bar' => "type: 'horizontalBar'",
      'chartjs2.element_at_event' => 'chart.getElementAtEvent(evt)',
      'chartjs2.font_size' => 'ticks: { fontSize: 11 }',
      'chartjs2.scale_label' => 'scaleLabel: { display: true }'
    }.each do |rule, snippet|
      it "reports #{rule} as an error" do
        findings = described_class.lint(script(snippet))

        expect(findings.map(&:rule)).to include(rule)
        expect(findings.find { |f| f.rule == rule }).to be_error
      end
    end

    it 'reports the two keys that only MOVED as warnings, not errors' do
      findings = described_class.lint(script('legend: {}, beginAtZero: true'))
      moved    = findings.select { |f| f.rule.start_with?('chartjs2.') }

      expect(moved.map(&:rule)).to contain_exactly('chartjs2.legend_moved',
                                                   'chartjs2.begin_at_zero_moved')
      expect(moved).to all(satisfy { |f| !f.error? })
    end

    it 'reports the PLURAL tooltips as an error, because that spelling is v2-only' do
      # v3+ is options.plugins.tooltip, singular. Unlike legend, no nesting makes the
      # plural key valid, so it is unambiguous — and `plugins:` must not suppress it.
      findings = described_class.lint(script('plugins: { tooltips: {} }'))

      expect(findings.map(&:rule)).to eq(['chartjs2.tooltips_plural'])
      expect(findings.first).to be_error
    end

    it 'does not report the singular v3+ tooltip' do
      expect(described_class.lint(script('plugins: { tooltip: { enabled: false } }')).map(&:rule))
        .to eq([])
    end

    it 'suppresses the legend warning in a script that already knows about plugins' do
      # A config carrying a plugins: block has been migrated, so its legend: is nested.
      # Nobody half-migrates one chart's options, which is why the question is asked of
      # the whole script rather than of a look-behind window.
      expect(described_class.lint(script('plugins: { legend: { display: false } }')).map(&:rule))
        .to eq([])
    end

    it 'still reports legend in a script with no plugins block at all' do
      expect(described_class.lint(script('options: { legend: { display: false } }')).map(&:rule))
        .to eq(['chartjs2.legend_moved'])
    end

    it 'admits in the message that beginAtZero may be a false positive' do
      finding = described_class.lint(script('beginAtZero: true')).first

      expect(finding.message).to match(/false positive/)
    end

    it 'does not fire on a clean Chart.js 4 configuration' do
      clean = script(<<~JS)
        new Chart(ctx, {
          type: 'bar',
          data: payload,
          options: { indexAxis: 'y', plugins: { legend: { display: false } },
                     scales: { x: { ticks: { font: { size: 11 } } } } }
        });
      JS

      expect(described_class.lint(clean).map(&:rule)).to eq([])
    end

    # Scope. `legend:` and `color:` are ordinary CSS.
    it 'ignores Chart.js keywords outside a <script> element' do
      css = "<style>.legend: { color: red } .x { fontSize: 3 }</style>\n<p>xAxes</p>"

      expect(described_class.lint(css).map(&:rule)).to eq([])
    end
  end

  describe 'the readiness handshake' do
    it 'reports window.status assignment, the chart counter and the src global' do
      body = "#{script("window.status = 'ready'; geoChartBegin();")}\n" \
             '<script src="{{ GEO_CHARTJS_SRC }}"></script>'

      expect(described_class.lint(body).map(&:rule)).to include(
        'handshake.window_status', 'handshake.geo_chart_counter', 'handshake.chartjs_src_global'
      )
    end

    it 'does not fire on a READ of window.status, only on an assignment' do
      # Reading it is harmless; the finding is about a template driving readiness.
      expect(described_class.lint(script('if (window.status) { }')).map(&:rule)).to eq([])
    end
  end

  describe 'engine-specific markup' do
    it 'reports setLineDash inside a script' do
      expect(described_class.lint(script('ctx.setLineDash([4, 2]);')).map(&:rule))
        .to eq(['canvas.set_line_dash'])
    end

    it 'reports wkhtmltopdf footer tokens anywhere in the body' do
      findings = described_class.lint('<footer>[page] / [topage]</footer>')

      expect(findings.map(&:rule)).to eq(['footer.engine_page_token'])
    end

    it 'collapses two matches of one rule on one line into a single counted finding' do
      # A line is the unit an author fixes. Printing the same message and the same
      # excerpt twice is noise that teaches the reader to skim — seen in the first real
      # run of the rake task, which is what put this here.
      findings = described_class.lint('<footer>[page] / [topage]</footer>')

      expect(findings.length).to eq(1)
      expect(findings.first.count).to eq(2)
    end

    it 'keeps two matches on DIFFERENT lines as two findings' do
      findings = described_class.lint("<footer>[page]</footer>\n<footer>[topage]</footer>")

      expect(findings.map(&:line)).to eq([1, 2])
      expect(findings.map(&:count)).to eq([1, 1])
    end

    it 'defaults the count to 1 for a single match' do
      expect(described_class.lint('[page]').first.count).to eq(1)
    end

    it 'does not mistake an ordinary bracketed word for a footer token' do
      expect(described_class.lint('<p>see [appendix] and [1]</p>').map(&:rule)).to eq([])
    end

    it 'reports a CDN script tag as a warning' do
      body = '<script src="https://cdnjs.cloudflare.com/ajax/libs/Chart.js/2.8.0/Chart.min.js"></script>'
      finding = described_class.lint(body).find { |f| f.rule == 'assets.cdn_script' }

      expect(finding).not_to be_nil
      expect(finding).not_to be_error
    end

    # Round 3: silent for a URL the asset policy allows and pins, which is checked at render.
    it 'says nothing about a CDN script whose URL is allowed and pinned' do
      pinned = 'https://cdnjs.cloudflare.com/ajax/libs/Chart.js/2.8.0/Chart.min.js'
      knowledge = described_class::Knowledge.new(pinned_script: ->(url) { url == pinned })
      body = %(<script src="#{pinned}"></script>\n<script src="https://unpkg.com/x.js"></script>)

      findings = described_class.analyse(body, knowledge: knowledge).findings
                                .select { |f| f.rule == 'assets.cdn_script' }

      expect(findings.map(&:line)).to eq([2])
      expect(findings.first.message).to include('External scripts, External hosts')
    end

    it 'reads the src attribute, not a data-src that names a pinned URL' do
      pinned = 'https://cdnjs.cloudflare.com/ajax/libs/Chart.js/2.8.0/Chart.min.js'
      knowledge = described_class::Knowledge.new(pinned_script: ->(url) { url == pinned })
      body = %(<script src="https://unpkg.com/x.js" data-src="#{pinned}"></script>)

      expect(described_class.analyse(body, knowledge: knowledge).findings.map(&:rule))
        .to eq(['assets.cdn_script'])
    end

    it 'does not report a script served from the Redmine host' do
      expect(described_class.lint('<script src="/plugin_assets/x/chart.js"></script>').map(&:rule))
        .to eq([])
    end
  end

  describe 'interpolation inside <script> (FR-19)' do
    it 'reports an unfiltered interpolation' do
      findings = described_class.lint(script('var labels = ["{{ version.name }}"];'))

      expect(findings.map(&:rule)).to eq(['script.unfiltered_interpolation'])
      expect(findings.first).to be_error
    end

    it 'accepts json and js' do
      expect(described_class.lint(script('var a = {{ x | json }}; var b = {{ y | js }};')).map(&:rule))
        .to eq([])
    end

    it 'reports an interpolation whose chain merely CONTAINS json but does not end with it' do
      # `| json | upcase` re-opens the hole json closed: the last filter decides.
      findings = described_class.lint(script('var a = {{ x | json | upcase }};'))

      expect(findings.map(&:rule)).to eq(['script.unfiltered_interpolation'])
    end

    it 'reports `| escape`, which the escaping experiment measured as insufficient' do
      expect(described_class.lint(script('var a = "{{ x | escape }}";')).map(&:rule))
        .to eq(['script.unfiltered_interpolation'])
    end

    it 'does not report interpolation outside a script element' do
      expect(described_class.lint('<p>{{ issue.subject }}</p>').map(&:rule)).to eq([])
    end

    it 'does not report a Liquid TAG inside a script — a tag emits nothing' do
      expect(described_class.lint(script('{% if x %}var a = 1;{% endif %}')).map(&:rule)).to eq([])
    end

    # CHANGED 2026-12-12 (curator decision: strict, made friendly). This used to expect the word
    # SyntaxError: before escape-by-default the measured effect was a broken script block. The
    # engine now leaves such a value out and names the line, so the message says that, and the
    # fix, in plain words. It still does not say "XSS".
    it 'says what happens now and what to write instead, without calling it XSS' do
      finding = described_class.lint(script('var a = "{{ x }}";')).first

      expect(finding.message).to include('left out', 'notice names the line', '{{ x.created | json }}')
      expect(finding.message).not_to match(/XSS|SyntaxError/i)
    end

    it 'gives the join idiom its own hint' do
      finding = described_class.lint(script('var created = [{{ x.created | join: "," }}];')).first

      expect(finding.rule).to eq('script.unfiltered_interpolation')
      expect(finding.message).to include('replace `| join: …` by `| json`', 'drop the brackets')
    end

    it 'does not give the join hint to other expressions' do
      expect(described_class.lint(script('var a = {{ x | upcase }};')).first.message).not_to include('drop the brackets')
    end

    it 'handles a script element with attributes and mixed case' do
      body = %(<SCRIPT type="text/javascript">var a = "{{ x }}";</SCRIPT>)

      expect(described_class.lint(body).map(&:rule)).to eq(['script.unfiltered_interpolation'])
    end

    it 'scopes each finding to its own script element' do
      body = "#{script('var a = {{ x | json }};')}\n<p>text</p>\n#{script('var b = "{{ y }}";')}"
      findings = described_class.lint(body)

      expect(findings.length).to eq(1)
      expect(findings.first.line).to eq(6)
    end
  end

  # T-20. The tag still works; it stops working next minor. That is a WARNING, and the
  # examples below are as much about the severity as about the match — `Analysis#rework?`
  # is `errors.any?`, and `import:plan` uses it to answer "which templates need rework".
  # Calling a working template broken would make that answer useless in exactly the
  # release where an operator is deciding what to migrate first.
  describe 'the deprecated geo_version_map tag' do
    it 'reports the tag as a warning, not an error' do
      finding = described_class.lint('{% geo_version_map assign_to: v %}').first

      expect(finding.rule).to eq('deprecated.geo_version_map')
      expect(finding).not_to be_error
    end

    it 'does not put a template that merely uses it into rework' do
      analysis = described_class.analyse('{% geo_version_map %}')

      expect(analysis.warnings.map(&:rule)).to eq(['deprecated.geo_version_map'])
      expect(analysis).not_to be_rework
    end

    it 'names the accessors that replace it' do
      finding = described_class.lint('{% geo_version_map %}').first

      expect(finding.message).to include('issue.version.id')
      expect(finding.message).to include('.roadmap_url')
    end

    it 'counts it as usage as well, so a migration can be scoped' do
      usage = described_class.analyse('{% geo_version_map %}').usage
      group = usage.keys.find { |key| key.include?('own surface') }

      expect(usage[group]).to include('{% geo_version_map %}: deprecated' => 1)
    end

    # The two accessors the same task retired from the HOST plugin's drop are NOT
    # flagged, and that is a decision rather than an omission: `Drops::IssueDrop` keeps
    # `target_version` as an alias of `version` and `custom_field_value` as the bracket
    # drop, so a template using either is still correct against the owned layer. A rule
    # here would tell an author to rewrite working Liquid.
    it 'leaves issue.target_version and issue.custom_field_value alone — still valid surface' do
      body = '{{ issue.target_version.name }} {{ issue.custom_field_value[20] }}'

      expect(described_class.lint(body).map(&:rule)).to eq([])
    end
  end

  # §Findings E-14 generalised. The HTML scanner already skips `{% comment %}` and
  # `{% raw %}` bodies; the :liquid scope did not, so a comment EXPLAINING a migration
  # was linted as if it performed one. Every example here is a case the previous version
  # got wrong, which is the same standard `spec/html_scanner_spec.rb` is written to.
  describe 'inert Liquid blocks' do
    it 'does not lint inside a {% comment %} body' do
      body = '{% comment %} we used to call {% geo_version_map %} here {% endcomment %}'

      expect(described_class.lint(body).map(&:rule)).to eq([])
    end

    it 'does not lint inside a {% raw %} body' do
      body = '{% raw %}{% geo_version_map %}{% endraw %}'

      expect(described_class.lint(body).map(&:rule)).to eq([])
    end

    it 'honours the whitespace-control spellings' do
      body = '{%- comment -%}{% geo_version_map %}{%- endcomment -%}'

      expect(described_class.lint(body).map(&:rule)).to eq([])
    end

    it 'still lints the same construct outside the comment' do
      body = "{% comment %}{% geo_version_map %}{% endcomment %}\n{% geo_version_map %}"
      findings = described_class.lint(body)

      expect(findings.map(&:rule)).to eq(['deprecated.geo_version_map'])
      expect(findings.first.line).to eq(2)
    end

    it 'suppresses every :liquid rule inside a comment, not only the new one' do
      body = '{% comment %} do not write {{ x | md5 }} or {% if "a" == b %} {% endcomment %}'

      expect(described_class.lint(body).map(&:rule)).to eq([])
    end

    # FAILS OPEN. An unterminated comment must not silence the rest of the document —
    # a missed exclusion costs one false finding, an over-eager one hides everything
    # after it, and only one of those is recoverable by reading the output.
    it 'lints normally when a comment is never closed' do
      body = "{% comment %} oops\n{% geo_version_map %}"

      expect(described_class.lint(body).map(&:rule)).to eq(['deprecated.geo_version_map'])
    end

    # USAGE COUNTING TOO, and it has to be the same answer. A commented-out
    # `{% sql_aggregate %}` is not a dependency, and counting it would tell an operator
    # planning a migration that a template needs work it does not need. Asserted
    # separately from the findings because these are two different code paths that would
    # otherwise drift.
    it 'does not count usage inside a comment either' do
      body = '{% comment %} we could use {% sql_aggregate %} and {{ issue.story_points }} {% endcomment %}'

      expect(described_class.analyse(body).usage).to eq({})
    end

    it 'counts the same constructs when they are outside the comment' do
      body = '{% comment %}{% sql_aggregate %}{% endcomment %}{% sql_aggregate %}'
      usage = described_class.analyse(body).usage
      group = usage.keys.find { |key| key.include?('own surface') }

      expect(usage[group]['{% sql_aggregate %}']).to eq(1)
    end

    # SCOPE-SPECIFIC, deliberately. A `<script>` inside a Liquid comment is already
    # handled by `HtmlScanner`; this change is only about the :liquid regions, and a
    # :body rule (which searches the whole document) is unaffected. Pinned so the two
    # mechanisms cannot silently merge.
    it 'leaves a :body rule matching inside a comment, which is HtmlScanner\'s question' do
      body = '{% comment %} the footer token [page] is engine-specific {% endcomment %}'

      expect(described_class.lint(body).map(&:rule)).to eq(['footer.engine_page_token'])
    end
  end

  describe 'line numbers and excerpts' do
    it 'reports the line the match is on, 1-indexed' do
      body = "line one\nline two\n<script>\nctx.setLineDash([1]);\n</script>\n"

      expect(described_class.lint(body).map(&:line)).to eq([4])
    end

    it 'excerpts the whole line, stripped' do
      body = script('    ctx.setLineDash([1, 2]);    ')

      expect(described_class.lint(body).first.excerpt).to eq('ctx.setLineDash([1, 2]);')
    end

    it 'truncates an excerpt AT the limit and marks it' do
      long = "ctx.setLineDash([1]); // #{'x' * described_class::EXCERPT_LIMIT}"
      excerpt = described_class.lint(script(long)).first.excerpt

      expect(excerpt.length).to eq(described_class::EXCERPT_LIMIT + 1) # the ellipsis
      expect(excerpt).to end_with('…')
    end

    it 'leaves an excerpt exactly at the limit untouched' do
      exact = "ctx.setLineDash([1]);#{' ' * 2}//#{'x' * (described_class::EXCERPT_LIMIT - 25)}"
      excerpt = described_class.lint(script(exact)).first.excerpt

      expect(excerpt.length).to be <= described_class::EXCERPT_LIMIT
      expect(excerpt).not_to end_with('…')
    end

    it 'reports a match on the first line' do
      expect(described_class.lint('[page]').map(&:line)).to eq([1])
    end
  end

  # T-37 — THE COLUMN, WHICH IS WHAT MAKES THE PANEL POINT AT SOMETHING.
  #
  # `[OQ-M]` closed off the gutter (there is no CodeMirror to vendor and a `<textarea>`
  # cannot draw one), so the editor's panel says "line 4, column 12" in words. Every
  # number below is asserted EXACTLY, because a column that is out by one, 0-based or
  # measured in bytes is worse than no column at all: it reads as precision and sends
  # the author to the wrong place.
  describe 'the column' do
    it 'is 1-based, so a match at the very start of the body is column 1' do
      expect(described_class.lint('[page]').map(&:column)).to eq([1])
    end

    # `[page]` is used rather than a JavaScript idiom because its rule matches the whole
    # token: the `setLineDash` rule matches the METHOD NAME, so `ctx.setLineDash` reports
    # the column of `setLineDash` and not of `ctx`, which is right and makes for an
    # assertion nobody can read.
    it 'counts from the start of ITS OWN line, not from the start of the body' do
      body = "line one\nline two\n<p>[page]</p>\n"

      finding = described_class.lint(body).first
      expect([finding.line, finding.column]).to eq([3, 4])
    end

    # THE ONE PROPERTY A BYTE COLUMN WOULD FAIL. `é` is two bytes and one character, so
    # ten of them shift a character column by 10 and a byte column by 20. This is not
    # hypothetical for this plugin: the linter's own bound is a BYTE bound
    # (MAX_BODY_BYTES) while every offset it works with is a character offset.
    it 'counts characters and not bytes' do
      body = "<p>#{'é' * 10}[page]</p>"

      expect(described_class.lint(body).first.column).to eq(14)
    end

    # `collapse` keeps ONE finding per (rule, line) with a count, so the column can only
    # be one of them. It is the first, which is where an author starts reading.
    it 'points at the FIRST match when a line carries several of one rule' do
      finding = described_class.lint('[page] and [topage]').first

      expect(finding.count).to eq(2)
      expect(finding.column).to eq(1)
    end

    it 'is set on every finding a real template produces' do
      body = "<script>xAxes: []\nwindow.status = 'x';\n{{ issue.subject }}</script>\n[page]"
      findings = described_class.lint(body)

      expect(findings.length).to be >= 3
      expect(findings.map(&:column)).to all(be_a(Integer))
      expect(findings.map(&:column)).to all(be >= 1)
    end

    # The truncation finding is about the BODY rather than a place in it, and the cut is
    # at a byte offset — see its comment in the linter.
    it 'is 1 on the truncation finding, which has no meaningful character column' do
      body = 'x' * (described_class::MAX_BODY_BYTES + 1)
      truncation = described_class.lint(body).find { |f| f.rule == 'body.truncated' }

      expect(truncation.column).to eq(1)
    end

    describe '#position — the one spelling both surfaces print' do
      it 'joins the line and the column' do
        expect(described_class.lint('[page]').first.position).to eq('1:1')
      end

      # A Finding assembled outside this module must not turn into "42:" in a panel.
      it 'degrades to the line alone when a caller built a finding without a column' do
        finding = described_class::Finding.new(rule: 'x', severity: :error, line: 42,
                                               excerpt: '', message: 'm')

        expect(finding.position).to eq('42')
      end
    end
  end

  # T-37 — WHAT COMES BACK OUT OF THE BYTE SCAN.
  #
  # `analyse` works on a BINARY copy of the body so that indexing is O(1) rather than
  # O(index) — the fix for a measured 35.6 s analysis. Everything a reader sees has to
  # come back as valid UTF-8 counted in characters, and these are the examples that say so.
  describe 'a body that is not plain ASCII' do
    it 'gives the excerpt back as valid UTF-8, not as bytes' do
      excerpt = described_class.lint("<p>naïve ünïcödé [page]</p>").first.excerpt

      expect(excerpt).to eq('<p>naïve ünïcödé [page]</p>')
      expect(excerpt.encoding).to eq(Encoding::UTF_8)
      expect(excerpt).to be_valid_encoding
    end

    it 'counts the excerpt limit in characters, so a cut cannot split a character' do
      long = "<p>#{'é' * (described_class::EXCERPT_LIMIT + 20)}[page]</p>"
      excerpt = described_class.lint(long).first.excerpt

      expect(excerpt).to be_valid_encoding
      expect(excerpt.length).to eq(described_class::EXCERPT_LIMIT + 1) # the ellipsis
    end

    # THE OLD BEHAVIOUR WAS AN EXCEPTION, and it was reachable: a body pasted from a file
    # in another encoding reaches `Regexp#match` and raises
    # `ArgumentError: invalid byte sequence in UTF-8`, three frames inside the scanner.
    # A linter must report on a template it cannot fully read, not 500 on it.
    it 'lints a body that is not valid UTF-8 instead of raising on it' do
      body = "<p>[page] \xC3</p>".dup.force_encoding(Encoding::UTF_8)

      findings = described_class.lint(body)

      expect(findings.map(&:rule)).to include('footer.engine_page_token')
      expect(findings.first.excerpt).to be_valid_encoding
    end

    it 'reports a line number that is unaffected by multi-byte characters' do
      body = "é\né\n<p>[page]</p>"

      expect(described_class.lint(body).first.line).to eq(3)
    end

    # The measurement this replaced: 35.6 s for exactly this body, which is
    # MAX_BODY_BYTES of one multi-byte character — so the linter's own bound did not
    # protect the request it now runs in. 0.002 s after the fix; the bound below is three
    # orders of magnitude of headroom, because a wall-clock assertion on somebody else's
    # runner must fail on an algorithm and not on a busy machine.
    it 'analyses a body AT the byte bound without holding the request' do
      body = 'é' * (described_class::MAX_BODY_BYTES / 2)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      described_class.analyse(body)

      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5.0
    end
  end

  describe 'usage counting' do
    it 'counts drop accessors inside Liquid expressions only' do
      body = <<~LIQUID
        <style>.badge { color: #333; background-color: #eee }</style>
        <p>{{ issue.color }} {{ issue.tags }} {% if issue.color %}x{% endif %}</p>
      LIQUID
      usage = described_class.analyse(body).usage
      group = usage.keys.find { |key| key.include?('need another plugin') }

      expect(usage[group]['color']).to eq(2)
      expect(usage[group]['tags']).to eq(1)
    end

    it 'omits a marker that does not appear rather than reporting a zero' do
      usage = described_class.analyse('{{ issue.subject }}').usage

      expect(usage).to eq({})
    end

    it 'counts this plugin\'s own tags and accessors separately from the gem\'s' do
      body = '{% sql_aggregate from: issues, group_by: status %}{{ issue.target_version.name }}'
      usage = described_class.analyse(body).usage
      group = usage.keys.find { |key| key.include?('own surface') }

      expect(group).not_to be_nil
      expect(group).to satisfy { |g| usage[g].key?('{% sql_aggregate %}') }
      expect(usage[group]['issue.target_version']).to eq(1)
    end

    it 'counts jsonify as gem usage AND now flags it as a removed filter' do
      analysis = described_class.analyse(script('var a = {{ x | jsonify }};'))
      group = analysis.usage.keys.find { |key| key.include?('gem filters') }

      # T-19 added the second finding, and this example used to assert its absence.
      # The behaviour moved for a stated reason rather than by accident: `jsonify`
      # escapes correctly — it was never an ESCAPING defect, and it still is not — but
      # `Filters::REMOVED` drops it as gem-coupled, so a template using it will stop
      # working when the vendor gem goes. Telling the author now is the whole job.
      expect(analysis.findings.map(&:rule))
        .to eq(%w[filter.removed_jsonify script.unfiltered_interpolation])
      # Still counted as usage as well, which is a different question: findings are
      # what breaks, usage is what the migration has to reproduce.
      expect(analysis.usage[group]['jsonify']).to eq(1)
    end
  end

  # Restored on 2026-11-25 (Jan, option A). GEOxyz's templates carry these, and a linter
  # that flagged them would tell an operator to fix templates that work.
  describe 'the base plugin surface restored on 2026-11-25' do
    it 'does not flag `all` on the bounded journal and relation lists' do
      body = "{% assign last_comment = issue.journals.all|sort:'created_on'|reverse|first %}" \
             '{{ issue.journals.all | size }}{% for r in issue.relations_from.all %}{% endfor %}' \
             '{% for r in issue.relations_to.all %}{% endfor %}'

      expect(described_class.analyse(body).findings.map(&:rule)).to eq([])
    end

    it 'does not flag `all` on a collection: it is the collection itself' do
      body = '{{ issues.all | size }}{% for issue in issues.all %}{% endfor %}' \
             '{% assign entries = time_entries.all | sort: "hours" %}{{ issues.all.first.id }}'

      expect(described_class.analyse(body).findings.map(&:rule)).to eq([])
    end

    # The base plugin's `all` was an array. Here `[n]` looks up an id, so a position prints
    # nothing or another issue.
    it 'flags a position after `all`, which is an id here, and `last`, which a collection lacks' do
      ['{{ issues.all[0].subject }}', '{{ issues.all [i].subject }}', '{{ time_entries.all.last.hours }}',
       '{{ my_relations_from.all[0] }}'].each do |body|
        findings = described_class.analyse(body).findings
        expect(findings.map { |f| [f.rule, f.severity] }).to eq([['liquid.collection_all', :warning]]), body
      end
    end

    it 'does not flag a position on the lists that are arrays' do
      body = '{{ issue.journals.all[0].notes }}{{ issue.relations_from.all.last.label }}' \
             '{{ issue.relations_to.all[0].label }}{{ issue.all_day }}'

      expect(described_class.analyse(body).findings.map(&:rule)).to eq([])
    end

    it 'does not flag `| textilize`, `| textile` or `| tagged_with`' do
      body = '{{ journal.notes | textilize }}{{ issue.description | textile }}' \
             '{% assign t = issues | tagged_with: "urgent" %}'

      expect(described_class.analyse(body).findings.map(&:rule)).to eq([])
    end

    it 'counts the journal, note and plugin accessors as usage, not as findings' do
      analysis = described_class.analyse('{{ issue.journals.size }}{{ issue.notes | size }}' \
                                         '{{ issue.story_points }}{{ x | tagged_with: "a" }}')
      core = analysis.usage.keys.find { |key| key.include?(': core') }
      plugins = analysis.usage.keys.find { |key| key.include?('need another plugin') }
      filters = analysis.usage.keys.find { |key| key.include?('gem filters') }

      expect(analysis.findings).to eq([])
      expect(analysis.usage[core]).to eq('journals' => 1, 'notes' => 1)
      expect(analysis.usage[plugins]).to eq('story_points' => 1)
      expect(analysis.usage[filters]).to eq('tagged_with (redmine_tags)' => 1)
    end
  end

  describe 'chart inventory' do
    it 'records every new Chart( and the type it declares' do
      body = script(<<~JS)
        new Chart(a, { type: 'bar', data: {} });
        new Chart(b, { type: 'doughnut', data: {} });
        new Chart(c, { data: {} });
      JS
      analysis = described_class.analyse(body)

      expect(analysis.charts.length).to eq(3)
      expect(analysis.chart_types).to eq(%w[bar doughnut (type\ not\ found)])
    end

    it 'says "type not found" rather than guessing when the type is out of window' do
      far = "new Chart(a, {#{' ' * (described_class::CHART_TYPE_WINDOW + 10)}type: 'bar' });"

      expect(described_class.analyse(script(far)).chart_types).to eq(['(type not found)'])
    end

    it 'finds no charts in a chart-less template' do
      expect(described_class.analyse('<p>{{ issue.subject }}</p>').charts).to eq([])
    end
  end

  describe 'rework and bounding' do
    it 'needs rework when there is an error and not when there is only a warning' do
      expect(described_class.analyse(script('legend: {}')).rework?).to be(false)
      expect(described_class.analyse(script('xAxes: []')).rework?).to be(true)
    end

    it 'lints a body exactly AT the size limit without truncating' do
      body = 'x' * described_class::MAX_BODY_BYTES
      analysis = described_class.analyse(body)

      expect(analysis.truncated).to be(false)
      expect(analysis.findings.map(&:rule)).not_to include('body.truncated')
    end

    it 'reports truncation one byte PAST the limit rather than silently sampling' do
      body = "[page]#{'x' * described_class::MAX_BODY_BYTES}"
      analysis = described_class.analyse(body)

      expect(analysis.truncated).to be(true)
      expect(analysis.findings.map(&:rule)).to include('body.truncated', 'footer.engine_page_token')
    end

    it 'survives a body cut mid-character at the limit' do
      # A multi-byte character straddling the boundary must not raise; it is scrubbed.
      body = ('é' * (described_class::MAX_BODY_BYTES / 2)) + 'é'

      expect { described_class.analyse(body) }.not_to raise_error
    end

    it 'says nothing about an empty body' do
      analysis = described_class.analyse('')

      expect(analysis.findings).to eq([])
      expect(analysis.usage).to eq({})
      expect(analysis.rework?).to be(false)
    end

    it 'treats nil as an empty body rather than raising' do
      expect(described_class.analyse(nil).findings).to eq([])
    end

    # T-19 CHANGED THE ANSWER HERE, and the change is the point rather than a
    # casualty. The regexp this rule used to run on needed a closing tag to match at
    # all, so an unterminated `<script>` was linted as if it contained nothing. A
    # browser does not agree: raw text runs to end-of-file, so that interpolation is
    # live script content and the unescaped value in it is a real finding.
    #
    # The example's original purpose — the scanner TERMINATES rather than looping —
    # still holds and is still what the timeout would have hidden. So it now asserts
    # both: the call returns, and it returns the finding that is actually there.
    it 'does not hang on an unterminated script element, and still lints its content' do
      found = described_class.lint('<script>var a = "{{ x }}";')

      expect(found.map(&:rule)).to eq(['script.unfiltered_interpolation'])
      expect(found.first.line).to eq(1)
    end
  end

  # --- T-38 / FR-76: a chart whose meaning rests on colour alone ------------------------
  #
  # "Meaning never carried by colour alone" is mostly held by construction — Okabe-Ito, a
  # darker stroke on every fill, a `<title>` per element and a `<desc>` per chart, and the
  # series name printed beside its swatch. The one thing an AUTHOR can take away is the
  # legend, so `legend:` is what this pair of rules is about.
  #
  # BOTH SEVERITIES ARE ASSERTED, and the split is the design: a pie has no category axis,
  # so its legend is the only place a slice is named and switching it off is decidable from
  # the tag alone (:error). Every other family labels its categories on the axis, so a
  # legend is redundant for one series and load-bearing for several — and the series count
  # comes from `from:` at render time, which no pattern can see (:warning, with the
  # ambiguity in the message). An error there would fire on every single-series bar chart
  # whose author wrote down the default, which is how a linter gets switched off.
  describe 'a chart whose meaning would rest on colour alone (FR-76)' do
    def rules_for(body)
      described_class.lint(body).map { |finding| [finding.severity, finding.rule] }
    end

    %w[pie doughnut].each do |type|
      it "reports a #{type} with its legend switched off as an ERROR" do
        found = described_class.lint("{% chart id: a, from: x, type: #{type}, legend: false %}")

        expect(found.map(&:rule)).to eq(['chart.pie_legend_disabled'])
        expect(found.first.severity).to eq(:error)
        expect(found.first.line).to eq(1)
      end
    end

    it 'puts such a template into rework, which is what "fails a lint" means' do
      analysis = described_class.analyse('{% chart id: a, type: pie, legend: false %}')

      expect(analysis).to be_rework
    end

    # EVERY SPELLING `bool_param` READS AS FALSE. It answers true for exactly `true`,
    # `yes` and `1`, so a rule that matched only the word `false` would miss three ways of
    # writing the same defect — and `10` is one of them, which is why the value test is a
    # negative lookahead rather than a list of falsy words.
    ['false', '"false"', '0', 'off', 'no', 'nope', '10'].each do |value|
      it "reports `legend: #{value}` on a pie, because bool_param reads it as false" do
        expect(rules_for("{% chart id: a, type: pie, legend: #{value} %}"))
          .to eq([[:error, 'chart.pie_legend_disabled']])
      end
    end

    # THE NEGATIVE CASES, and every one of them was a FALSE `:error` at some point in this
    # rule's short life — which is the crying-wolf outcome its own header says it exists to
    # avoid, and the reason the list is this long.
    #
    #   `true` / `"true"`   an optional `\s*` or `["']?` in front of a negative lookahead lets
    #                       the engine backtrack until the lookahead is evaluated against the
    #                       space or the quote instead of the value. `(?> … )` is the fix.
    #   `TRUE` / `Yes`      `ChartTag#bool_param` DOWNCASES, and the rules did not. Found by an
    #                       independent review; `/i` is the fix.
    #   `""`                `bool_param` returns its FALLBACK for an empty value, so the legend
    #                       stays ON. `(?![\s,%"'])` is the fix.
    ['true', '"true"', "'true'", 'yes', '1',
     'TRUE', 'True', 'YES', 'Yes', '"TRUE"',
     '""', "''"].each do |value|
      it "does not report `legend: #{value}`, which leaves the legend ON" do
        expect(rules_for("{% chart id: a, type: pie, legend: #{value} %}")).to eq([])
      end
    end

    # THE TYPE IS CASE-INSENSITIVE TOO, because `ChartSpec#resolve_type` downcases. Before the
    # fix `type: PIE` took the WARNING rather than the error — a miss of the one defect this
    # clause exists for — and `type: Progress` was not exempt at all.
    %w[PIE Pie DOUGHNUT Doughnut].each do |type|
      it "reports `type: #{type}` as the pie ERROR, not as the generic warning" do
        expect(rules_for("{% chart id: a, type: #{type}, legend: false %}"))
          .to eq([[:error, 'chart.pie_legend_disabled']])
      end
    end

    it 'does not report a pie that leaves `legend:` off the tag altogether' do
      expect(rules_for('{% chart id: a, from: x, type: pie %}')).to eq([])
    end

    it 'reads a `type:` written after `legend:`, because a tag is not ordered' do
      expect(rules_for('{% chart id: a, legend: false, type: pie %}'))
        .to eq([[:error, 'chart.pie_legend_disabled']])
    end

    it 'reads a tag spread over several lines, and a value containing a per cent sign' do
      body = "{% chart id: a, from: x,\n   type: pie, title: \"50% done\",\n   legend: false %}"

      expect(rules_for(body)).to eq([[:error, 'chart.pie_legend_disabled']])
    end

    describe 'every other family' do
      it 'is a WARNING, because one series needs no legend and two do' do
        found = described_class.lint('{% chart id: a, from: x, type: bar, legend: false %}')

        expect(found.map(&:rule)).to eq(['chart.legend_disabled'])
        expect(found.first.severity).to eq(:warning)
      end

      it 'therefore does not put the template into rework' do
        expect(described_class.analyse('{% chart id: a, type: bar, legend: false %}'))
          .not_to be_rework
      end

      it 'admits in the message that it may be a false positive' do
        found = described_class.lint('{% chart id: a, type: line, legend: false %}')

        expect(found.first.message).to match(/false positive/)
      end

      it 'defaults to bar when no type is given, and still warns' do
        expect(rules_for('{% chart id: a, from: x, legend: false %}'))
          .to eq([[:warning, 'chart.legend_disabled']])
      end

      # A progress bar has ONE number and prints it as text beside the bar, so a legend
      # would label a single blue bar "blue" — `ChartSpec#default_legend` says so and
      # switches it off itself. Flagging the author for writing that down would be the
      # crying-wolf case in its purest form.
      it 'exempts a progress bar, which has nothing to label' do
        expect(rules_for('{% chart id: a, from: x, type: progress, legend: false %}')).to eq([])
      end

      it 'exempts it whatever the case, because ChartSpec downcases the type' do
        expect(rules_for('{% chart id: a, type: Progress, legend: false %}')).to eq([])
        expect(rules_for('{% chart id: a, type: PROGRESS, legend: false %}')).to eq([])
      end

      # ONE finding, not two. A pie takes the error and the warning is suppressed for the
      # same tag, so an author is told once.
      it 'does not also warn about a pie the error already covers' do
        expect(rules_for('{% chart id: a, type: pie, legend: false %}').length).to eq(1)
      end
    end

    describe 'scope' do
      # The construct in prose, in a comment, and in CSS. Each of these is text that
      # MENTIONS the defect rather than being it — §Findings E-14's lesson, and the reason
      # every rule in this file declares where it may match.
      it 'does not fire on prose that talks about a legend' do
        expect(rules_for('<p>Set legend: false on a pie and the slices lose their names.</p>'))
          .to eq([])
      end

      it 'does not fire inside a {% comment %} explaining the rule' do
        body = '{% comment %}{% chart id: a, type: pie, legend: false %}{% endcomment %}'

        expect(rules_for(body)).to eq([])
      end

      it 'does not fire on a stylesheet declaration that happens to say legend' do
        expect(rules_for('<style>.legend { display: none }</style>')).to eq([])
      end

      it 'does not fire on another tag that carries a legend parameter' do
        expect(rules_for('{% sql_aggregate group_by: status, legend: false %}')).to eq([])
      end
    end
  end

  # BUILD C (2026-12-12). A survey of production templates found four faults that break a
  # render and that no rule here could see. Each rule below has its negative case beside the
  # positive one, and the three that ask the runtime are driven through an INJECTED
  # `Knowledge` — this file is DB-less and loads a stub Liquid, where the real answers do not
  # exist. `spec_liquid/template_linter_runtime_spec.rb` asks the real ones.
  describe 'liquid.contains_reference' do
    def contains(expression)
      described_class.lint("{% if #{expression} %}x{% endif %}").select { |f| f.rule == 'liquid.contains_reference' }
    end

    it 'flags a list compared with a reference drop, which is false for every issue' do
      found = contains('closed_statuses contains issue.status')

      expect(found.length).to eq(1)
      expect(found.first.severity).to eq(:error)
      expect(found.first.message).to include('issue.status.name')
    end

    %w[tracker priority category version target_version project author assignee parent].each do |name|
      it "flags `contains issue.#{name}`" do
        expect(contains("names contains issue.#{name}").length).to eq(1)
      end
    end

    it 'does not flag the correct spellings: a name, an id, or a nested accessor' do
      expect(contains('closed_names contains issue.status.name')).to eq([])
      expect(contains('closed_ids contains issue.status_id')).to eq([])
      expect(contains('names contains issue.assignee.name')).to eq([])
      expect(contains("names contains issue.status['name']")).to eq([])
    end

    it 'does not flag a hash row whose status is a string (review F4)' do
      expect(contains('allowed contains row.status')).to eq([])
      expect(contains('names contains row.project')).to eq([])
    end

    it 'does not flag a plain string contains' do
      expect(contains("issue.subject contains 'urgent'")).to eq([])
    end

    it 'does not flag the same text in prose or inside a comment' do
      body = "<p>closed_statuses contains issue.status</p>\n" \
             '{% comment %}{% if a contains issue.status %}{% endif %}{% endcomment %}'

      expect(described_class.lint(body).map(&:rule)).not_to include('liquid.contains_reference')
    end
  end

  describe 'the rules that ask the runtime' do
    let(:filters)   { %w[upcase newline_to_br json size strip_html] }
    let(:accessors) { { 'issue' => %w[subject assignee status version due_date id], 'project' => %w[name] } }
    let(:syntax) { nil }

    def lint(body, filters: self.filters, accessors: self.accessors, syntax_check: syntax)
      knowledge = described_class::Knowledge.new(filters: filters, accessors: accessors,
                                                 syntax_check: syntax_check)
      described_class.analyse(body, knowledge: knowledge).findings
    end

    def only(findings, rule)
      findings.select { |f| f.rule == rule }
    end

    describe 'liquid.unknown_filter' do
      it 'flags nl2br with the line, the column and the filter that exists' do
        found = only(lint("<p>\n{{ issue.subject | nl2br }}\n</p>"), 'liquid.unknown_filter')

        expect(found.length).to eq(1)
        expect(found.first.line).to eq(2)
        expect(found.first.severity).to eq(:error)
        expect(found.first.message).to include('`| nl2br`').and include('Use `newline_to_br`')
      end

      it 'says nothing for a filter that exists, with or without arguments' do
        body = "{{ issue.subject | upcase }} {{ issue.subject | json }}\n{{ x | size }}"

        expect(only(lint(body), 'liquid.unknown_filter')).to eq([])
      end

      it 'reads every filter of a chain, and in assign and echo as well' do
        found = only(lint("{% assign y = x | upcase | wibble %}\n{% echo z | wobble %}"), 'liquid.unknown_filter')

        expect(found.map { |f| f.message[/`\| (\w+)`/, 1] }).to eq(%w[wibble wobble])
        expect(found.map(&:line)).to eq([1, 2])
      end

      it 'ignores a pipe inside a string literal' do
        expect(only(lint(%({{ "a|b" | upcase }} {{ 'x | nope' }})), 'liquid.unknown_filter')).to eq([])
      end

      it 'ignores a removed filter, which has its own finding with the reason' do
        findings = lint('{{ x | md5 }}')

        expect(only(findings, 'liquid.unknown_filter')).to eq([])
        expect(findings.map(&:rule)).to include('filter.removed_md5')
      end

      it 'suggests the nearest name when it is not a known alias' do
        found = only(lint('{{ x | newline_to_bar }}'), 'liquid.unknown_filter')

        expect(found.first.message).to include('Did you mean `newline_to_br`?')
      end

      it 'does not look inside <script> JavaScript or a comment' do
        body = "<script>var a = b | c; var d = e || f;</script>\n{% comment %}{{ x | wibble }}{% endcomment %}"

        expect(only(lint(body), 'liquid.unknown_filter')).to eq([])
      end

      it 'is off when the runtime cannot say which filters exist' do
        expect(only(lint('{{ x | wibble }}', filters: nil), 'liquid.unknown_filter')).to eq([])
      end
    end

    describe 'liquid.unknown_accessor' do
      it 'flags issue.assigned_to and suggests issue.assignee' do
        found = only(lint("{{ issue.subject }}\n{{ issue.assigned_to.name }}"), 'liquid.unknown_accessor')

        expect(found.length).to eq(1)
        expect(found.first.line).to eq(2)
        expect(found.first.message).to include('issue.assigned_to').and include('Use `issue.assignee`')
      end

      it 'accepts every accessor the drop has, including ones with a question mark' do
        body = '{{ issue.subject }} {{ issue.assignee.name }} {% if issue.due_date %}x{% endif %}'
        known = accessors.merge('issue' => accessors['issue'] + ['closed?'])

        expect(only(lint("#{body} {{ issue.closed? }}", accessors: known), 'liquid.unknown_accessor')).to eq([])
      end

      it 'only checks the first accessor, never a deeper one' do
        expect(only(lint('{{ issue.status.whatever }} {{ issue.assignee.whatever }}'), 'liquid.unknown_accessor'))
          .to eq([])
      end

      it 'does not mistake a longer word, another variable or a quoted string for the drop' do
        body = %({{ my_issue.nope }} {{ other.issue.nope }} {{ "issue.nope" }} {{ issues_total }})

        expect(only(lint(body), 'liquid.unknown_accessor')).to eq([])
      end

      it 'checks nothing for a variable the template assigns itself' do
        body = '{% assign issue = things | first %}{{ issue.assigned_to }}'

        expect(only(lint(body), 'liquid.unknown_accessor')).to eq([])
      end

      it 'still checks a drop variable when only another one is assigned' do
        body = '{% assign project = things | first %}{{ issue.assigned_to }}'

        expect(only(lint(body), 'liquid.unknown_accessor').length).to eq(1)
      end

      it 'treats a loop over something else as rebinding the variable (review F1)' do
        expect(only(lint('{% for issue in buckets %}{{ issue.label }}{% endfor %}'), 'liquid.unknown_accessor'))
          .to eq([])
        expect(only(lint('{% for issue in project.issues %}{{ issue.assigned_to }}{% endfor %}'),
                    'liquid.unknown_accessor').length).to eq(1)
      end

      it 'treats increment, tablerow and render arguments as rebinding too' do
        ['{% increment issue %}{{ issue.x }}', '{% tablerow issue in rows %}{{ issue.x }}{% endtablerow %}',
         "{% render 'row', issue: foo %}{{ issue.x }}"].each do |body|
          expect(only(lint(body), 'liquid.unknown_accessor')).to eq([]), body
        end
      end

      it 'does not mistake a hyphenated name for the drop (review F3)' do
        expect(only(lint('{{ my-issue.title }}'), 'liquid.unknown_accessor')).to eq([])
      end

      it 'does not check a variable it has no declaration for' do
        expect(only(lint('{{ version.nope }} {{ user.nope }}'), 'liquid.unknown_accessor')).to eq([])
      end

      it 'is off when the runtime cannot say which accessors exist' do
        expect(only(lint('{{ issue.assigned_to }}', accessors: nil), 'liquid.unknown_accessor')).to eq([])
      end
    end

    describe 'liquid.parse_error' do
      let(:syntax) { ->(_body) { [3, 'Liquid syntax error (line 3): \'if\' tag was never closed'] } }

      it 'reports the strict-parse failure at the line the parser gave, without its own prefix' do
        found = only(lint("a\nb\n{% if x %}\nc"), 'liquid.parse_error')

        expect(found.length).to eq(1)
        expect(found.first.line).to eq(3)
        expect(found.first.severity).to eq(:error)
        expect(found.first.message).to include("'if' tag was never closed")
        expect(found.first.message).not_to include('Liquid syntax error')
      end

      it 'says nothing when the template parses' do
        clean = ->(_body) { nil }

        expect(only(lint("a\n{{ x }}", syntax_check: clean), 'liquid.parse_error')).to eq([])
      end

      it 'falls back to line 1 when the parser gave no line, rather than to no finding' do
        nolines = ->(_body) { [nil, 'Liquid syntax error: Unknown tag \'frob\''] }

        expect(only(lint('{% frob %}', syntax_check: nolines), 'liquid.parse_error').map(&:line)).to eq([1])
      end

      it 'turns a parser that raises (nesting too deep) into a finding, not a crash (review B1)' do
        deep = ->(_body) { [nil, 'Liquid error: Nesting too deep'] }

        expect(only(lint('{% if a %}' * 3, syntax_check: deep), 'liquid.parse_error').length).to eq(1)
      end

      it 'is off without a parser' do
        expect(only(lint('{% if %}', syntax_check: nil), 'liquid.parse_error')).to eq([])
      end

      it 'is not run on a body that was cut at the size limit' do
        huge = "{{ x }}\n#{'a' * described_class::MAX_BODY_BYTES}"

        expect(only(lint(huge), 'liquid.parse_error')).to eq([])
        expect(lint(huge).map(&:rule)).to include('body.truncated')
      end
    end

    it 'adds nothing for a clean template, so a correct report stays clean' do
      body = "{% for issue in issues %}{{ issue.subject | upcase }} {{ issue.assignee.name }}{% endfor %}"
      clean = ->(_body) { nil }

      expect(lint(body, syntax_check: clean)).to eq([])
    end
  end

  # ESCAPE BY DEFAULT (curator decision 2026-12-12). Output is escaped unless marked safe, and
  # these are the two places a template can still undo it.
  describe 'html.raw_on_data' do
    def raw_rules(body)
      described_class.lint(body).select { |f| f.rule == 'html.raw_on_data' }
    end

    it 'warns when raw is applied to an issue field' do
      found = raw_rules('<p>{{ issue.subject | raw }}</p>')

      expect(found.map(&:severity)).to eq([:warning])
      expect(found.first.message).to include('`issue`')
    end

    it 'warns for project, user and custom-field values, and for a for-loop variable' do
      body = "{{ project.name | raw }}\n{{ user.name | raw }}\n" \
             "{{ issue.custom_field_value[\"Dept\"] | raw }}\n" \
             "{% for row in rows %}{{ row.label | raw }}{% endfor %}"

      expect(raw_rules(body).map(&:line)).to eq([1, 2, 3, 4])
    end

    it 'warns when data is appended to literal markup before raw' do
      expect(raw_rules('{{ "<b>" | append: issue.subject | raw }}').length).to eq(1)
    end

    it 'warns for a variable assigned from data, and for echo and assign carrying raw' do
      body = "{% assign s = issue.subject %}{{ s | raw }}\n" \
             "{% echo issue.subject | raw %}\n{% assign t = issue.subject | raw %}"

      expect(raw_rules(body).map(&:line)).to eq([1, 2, 3])
    end

    it 'is quiet for a literal, a captured variable and a variable assigned from literals' do
      body = "{{ \"<hr>\" | raw }}\n" \
             "{% capture row %}<td>{{ issue.subject }}</td>{% endcapture %}{{ row | strip | raw }}\n" \
             "{% assign open = \"<b>\" %}{% assign both = open | append: \"</b>\" %}{{ both | raw }}"

      expect(raw_rules(body)).to eq([])
    end

    it 'treats a variable bound once from markup and once from data as data' do
      body = '{% capture x %}<i></i>{% endcapture %}{% assign x = issue.subject %}{{ x | raw }}'

      expect(raw_rules(body).length).to eq(1)
    end

    it 'does not confuse a filter or keyword name with a variable' do
      expect(raw_rules('{% assign b = "<b>" %}{{ b | replace: "b", "i" | raw }}')).to eq([])
    end
  end

  # `| json` in an attribute is no longer a finding: outside <script> it is HTML-escaped and
  # decodes back to the JSON (independent review E1 was fixed in the engine, not the linter).
  it 'says nothing about | json in a double-quoted attribute any more' do
    rules = described_class.lint('<div data-x="{{ rows | json }}"></div>').map(&:rule)

    expect(rules.grep(/\Ahtml\./)).to eq([])
  end

  describe 'html.handler_interpolation' do
    def handler_rules(body)
      described_class.lint(body).select { |f| f.rule == 'html.handler_interpolation' }
    end

    it 'is an error for a plain value in an event handler, either quote' do
      body = %(<b onclick="f('{{ issue.subject }}')">x</b>\n<b onmouseover='g("{{ v }}")'>y</b>)

      expect(handler_rules(body).map { |f| [f.line, f.severity] }).to eq([[1, :error], [2, :error]])
    end

    it 'is found past a > inside the handler, after a slash, and for echo (second pass)' do
      body = %(<b onclick="if (n > 0) f('{{ issue.subject }}')">x</b>\n) +
             %(<b/onclick="f('{{ v }}')">y</b>\n<b onclick="f('{% echo v %}')">z</b>)

      expect(handler_rules(body).map(&:line)).to eq([1, 2, 3])
    end

    it 'is quiet with js or json, and in an ordinary attribute' do
      body = %(<b onclick="f('{{ s | js }}', {{ s | json }})">x</b><b title="{{ s }}">y</b>)

      expect(handler_rules(body)).to eq([])
    end
  end

  describe 'html.unquoted_attribute' do
    def unquoted_rules(body)
      described_class.lint(body).select { |f| f.rule == 'html.unquoted_attribute' }
    end

    it 'warns for a value after = with no quote' do
      expect(unquoted_rules('<td class={{ row.css }}>x</td>').map(&:severity)).to eq([:warning])
    end

    it 'warns with a prefix before the value, after a quoted > and for echo (second pass)' do
      body = %(<td class=status-{{ s }}>x</td>\n<td data-x="a>b" class={{ s }}>y</td>\n<td class={% echo s %}>z</td>)

      expect(unquoted_rules(body).map(&:line)).to eq([1, 2, 3])
    end

    # Cross-review of 138969b (minor): a safe handler filter suppressed this warning.
    it 'warns for an unquoted event handler with js or json too' do
      body = "<button onclick={{ issue.subject | js }}>a</button>\n<button onclick={{ v | json }}>b</button>"

      expect(unquoted_rules(body).map(&:line)).to eq([1, 2])
    end

    it 'is quiet for quoted attributes, for text and for a tag comparison' do
      body = %(<td class="{{ a }}" title='{{ b }}'>{{ c }}</td><p>x = {{ d }}</p>{% if a == b %}{% endif %})

      expect(unquoted_rules(body)).to eq([])
    end
  end

  describe 'html.raw_on_data inside {% liquid %} and with assign_to:' do
    def raw_rules(body)
      described_class.lint(body).select { |f| f.rule == 'html.raw_on_data' }
    end

    it 'finds echo and assign lines carrying raw inside a liquid tag, on their own line' do
      body = "{% liquid\n  echo issue.subject | raw\n  assign t = issue.subject | raw\n%}"

      expect(raw_rules(body).map(&:line)).to eq([2, 3])
    end

    it 'counts a quoted assign_to: name as data too (second pass)' do
      body = '{% capture stats %}{% endcapture %}' \
             '{% sql_aggregate from: issues, group_by: status, assign_to: "stats" %}{{ stats | raw }}'

      expect(raw_rules(body).length).to eq(1)
    end

    it 'treats a variable a tag fills with assign_to: as data, even if also captured' do
      body = '{% capture stats %}{% endcapture %}' \
             '{% sql_aggregate from: issues, group_by: status, assign_to: stats %}{{ stats | raw }}'

      expect(raw_rules(body).length).to eq(1)
    end
  end

  describe 'ordering' do
    it 'returns findings in line order, then rule order, so output is stable' do
      body = "[page]\n#{script("xAxes: []\nwindow.status = 'x';")}\n[topage]"
      findings = described_class.lint(body)

      expect(findings.map(&:line)).to eq(findings.map(&:line).sort)
    end

    it 'orders two findings on the same line by rule id' do
      findings = described_class.lint(script("xAxes: []; window.status = 'x';"))

      expect(findings.map(&:rule)).to eq(findings.map(&:rule).sort)
    end
  end
end
