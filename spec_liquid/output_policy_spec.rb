# frozen_string_literal: true

# OUTPUT POLICY (curator decision 2026-12-12, "ook automatisch dichtzetten"): what a value may
# become where it is printed. See `liquid/output_policy.rb`. Real gem, both majors, through
# `TemplateRenderer`. RED ON 138969b: every hostile case below printed its payload there.

require 'liquid'
require 'json'
require 'cgi'
require 'open3'
require 'tempfile'

require_relative '../lib/redmine_reporter_dashboards/liquid/template_renderer'

module RedmineReporterDashboards
  module Liquid
    RSpec.describe 'the output policy' do
      before do
        skip 'run with the real gem: rspec -r liquid spec_liquid' unless defined?(::Liquid::VERSION)
      end

      let(:renderer) { TemplateRenderer.new(policy: ExecutionPolicy.report) }
      let(:context) { RenderContext.new(actor: Object.new) }

      def render(source, assigns = {})
        result = renderer.render(source, render_context: context, assigns: assigns)
        raise "render failed: #{result.to_h}" if result.failure?

        result.body
      end

      def degraded?(code)
        context.diagnostics.include?(code)
      end

      # ----------------------------------------------------------------
      # S1 — URLs from data
      # ----------------------------------------------------------------

      describe 'a value in a URL attribute' do
        {
          'javascript:' => 'javascript:alert(1)',
          'mixed case' => 'JaVaScRiPt:alert(1)',
          'leading spaces and controls' => " \u0001\u0007 javascript:alert(1)",
          'a tab inside the scheme' => "java\tscript:alert(1)",
          'a line break inside the scheme' => "java\nscript:alert(1)",
          'data:' => 'data:text/html,<script>alert(1)</script>',
          'vbscript:' => 'vbscript:msgbox(1)'
        }.each do |label, address|
          it "replaces #{label} with # and records it" do
            expect(render('<a href="{{ u }}">x</a>', 'u' => address)).to eq('<a href="#">x</a>')
            expect(degraded?(:url_refused)).to be(true)
          end
        end

        it 'decides on the DECODED attribute: an entity in the author\'s prefix counts' do
          body = render('<a href="java&#x09;{{ u }}">x</a>', 'u' => 'script:alert(1)')

          expect(body).to eq('<a href="java&#x09;#">x</a>')
        end

        it 'refuses the second of two outputs that only together make a scheme' do
          expect(render('<a href="{{ a }}{{ b }}">x</a>', 'a' => 'java', 'b' => 'script:alert(1)'))
            .to eq('<a href="java#">x</a>')
        end

        it 'refuses data inside an author-written javascript: URL, and lets a number through' do
          expect(render(%(<a href="javascript:show('{{ s }}')">x</a>), 's' => 'a'))
            .to eq(%(<a href="javascript:show('#')">x</a>))
          expect(render('<a href="javascript:show({{ n }})">x</a>', 'n' => 5))
            .to eq('<a href="javascript:show(5)">x</a>')
        end

        %w[src action formaction xlink:href poster].each do |attribute|
          it "covers #{attribute}" do
            expect(render(%(<x #{attribute}="{{ u }}">), 'u' => 'javascript:x')).to eq(%(<x #{attribute}="#">))
          end
        end

        it 'checks every srcset candidate' do
          expect(render('<img srcset="{{ s }}">', 's' => '/a.png 1x, javascript:x 2x')).to eq('<img srcset="#">')
          expect(render('<img srcset="{{ s }}">', 's' => '/a.png 1x, /b.png 2x'))
            .to eq('<img srcset="/a.png 1x, /b.png 2x">')
        end

        it 'refuses a captured address too' do
          expect(render('{% capture u %}javascript:x{% endcapture %}<a href="{{ u }}">x</a>'))
            .to eq('<a href="#">x</a>')
        end

        {
          'https' => 'https://redmine.example/issues?set_filter=1&status_id=o',
          'http' => 'http://redmine.example/projects/x',
          'mailto' => 'mailto:someone@example.com?subject=a b',
          'a path' => '/issues/1',
          'a query' => '?page=2',
          'a fragment' => '#end',
          'a relative path with a colon later' => 'issues/1?x=a:b',
          'a colon after a slash' => '/x:y'
        }.each do |label, address|
          it "keeps #{label} working" do
            expect(render('<a href="{{ u }}">x</a>', 'u' => address))
              .to eq(%(<a href="#{CGI.escapeHTML(address)}">x</a>))
            expect(degraded?(:url_refused)).to be(false)
          end
        end

        it 'leaves a data value after an author path alone (the scheme is already fixed)' do
          expect(render('<a href="/issues/{{ u }}">x</a>', 'u' => 'javascript:x'))
            .to eq('<a href="/issues/javascript:x">x</a>')
        end

        it 'leaves `| raw` to the author' do
          expect(render('{% assign u = "javascript:void(0)" %}<a href="{{ u | raw }}">x</a>'))
            .to eq('<a href="javascript:void(0)">x</a>')
        end

        it 'leaves author-written literal URLs untouched' do
          expect(render('<a href="javascript:void(0)">x</a><img src="data:,">'))
            .to eq('<a href="javascript:void(0)">x</a><img src="data:,">')
        end
      end

      # ----------------------------------------------------------------
      # S2 — event handlers, and the same rules in <script>
      # ----------------------------------------------------------------

      describe 'a value in an event handler' do
        let(:quote_break) { "');alert(1)//" }

        it 'JS-escapes a plain value inside a quoted JS string' do
          body = render(%(<b onclick="f('{{ x }}')">), 'x' => quote_break)

          expect(body).to eq('<b onclick="f(\'\\u0027);alert(1)//\')">')
        end

        it 'keeps | js inside a JS string; it is unchanged by attribute decoding' do
          expect(render(%(<b onclick="f('{{ x | js }}')">), 'x' => quote_break))
            .to eq('<b onclick="f(\'\\u0027);alert(1)//\')">')
        end

        it 'keeps | json in code position (HTML-escaped, decoded back by the browser)' do
          body = render('<b onclick="f({{ x | json }})">', 'x' => %(a"b))

          expect(CGI.unescapeHTML(body[/onclick="([^"]*)"/, 1])).to eq('f("a\\"b")')
        end

        {
          'a plain value in code position' => ['<b onclick="f({{ x }})">', '<b onclick="f()">'],
          '| js in code position' => ['<b onclick="f({{ x | js }})">', '<b onclick="f()">'],
          '| json inside a "…" string' => [%(<b onclick='f("{{ x | json }}")'>), %(<b onclick='f("")'>)],
          'a template literal' => ['<b onclick="f(`{{ x }}`)">', '<b onclick="f(``)">'],
          'a JS comment' => ['<b onclick="f() /* {{ x }} */">', '<b onclick="f() /*  */">']
        }.each do |label, (source, expected)|
          # CHANGED 2026-12-12: a refusal in CODE position is now recorded as
          # `output_refused_script`, whose notice says to use `| json` (curator decision: strict,
          # made friendly). Every other refusal keeps `output_refused`.
          it "refuses #{label}, empty and recorded" do
            expect(render(source, 'x' => '-alert(1)-')).to eq(expected)
            expect(degraded?(:output_refused) || degraded?(:output_refused_script)).to be(true)
          end
        end

        it 'prints a number anywhere' do
          expect(render('<b onclick="f({{ n }})">', 'n' => 42)).to eq('<b onclick="f(42)">')
        end
      end

      describe 'a value in <script>' do
        def parses_to(script, expected)
          file = Tempfile.new(['rrd_policy', '.js'])
          file.write("#{script}\nprocess.stdout.write(JSON.stringify(a));")
          file.close
          out, err, status = Open3.capture3('node', file.path)
          raise "node refused: #{err}" unless status.success?

          expect(JSON.parse(out)).to eq(expected)
        ensure
          file&.unlink
        end

        it 'JS-escapes a plain value in a string, so a backslash or quote cannot end it' do
          body = render(%(<script>var a = ['{{ x }}','{{ y }}'];</script>), 'x' => 'p\\', 'y' => ',alert(1),')
          script = body[%r{<script>(.*)</script>}m, 1]

          parses_to(script, ['p\\', ',alert(1),'])
        end

        it 'refuses a plain string in code position and | json inside a "…" string' do
          expect(render('<script>var a = {{ x }};</script>', 'x' => 'alert(1)')).to eq('<script>var a = ;</script>')
          expect(render('<script>var a = "{{ x | json }}";</script>', 'x' => '-alert(1)-'))
            .to eq('<script>var a = "";</script>')
        end

        it 'keeps | json in code position and numbers anywhere' do
          expect(render('<script>var a = {{ x | json }}, n = {{ n }};</script>', 'x' => ['q'], 'n' => 3))
            .to eq('<script>var a = ["q"], n = 3;</script>')
        end
      end

      it 'refuses any value in srcdoc' do
        expect(render('<iframe srcdoc="{{ x }}"></iframe>', 'x' => '<img src=x onerror=alert(1)>'))
          .to eq('<iframe srcdoc=""></iframe>')
        expect(degraded?(:output_refused)).to be(true)
      end

      # ----------------------------------------------------------------
      # S3 — unquoted attributes
      # ----------------------------------------------------------------

      describe 'a value in an unquoted attribute' do
        it 'cannot add an attribute' do
          expect(render('<td class={{ x }}>', 'x' => %(a onmouseover=alert(1) "'`<>)))
            .to eq('<td class=a&#32;onmouseover&#61;alert(1)&#32;&quot;&#39;&#96;&lt;&gt;>')
        end

        it 'after a prefix too' do
          expect(render('<td class=status-{{ x }}>', 'x' => 'a b')).to eq('<td class=status-a&#32;b>')
        end
      end

      # ----------------------------------------------------------------
      # S4 — the cross-review of 138969b
      # ----------------------------------------------------------------

      it 'a {% cycle %} literal that opens an attribute taints, so json after it stays escaped' do
        body = render(%({% cycle '<div title="', '' %}<script>{{ s | json }}</script>">content</div>),
                      's' => ' onmouseover=alert(1) x=')

        # Since the output-policy review (F1) a tainted site prints nothing but numbers, so the
        # value is left out rather than escaped: stricter than the escaped form this first had.
        # Read as the browser reads it (resolver): the `<script>` is inside the title value, so
        # the value is escaped there and `onmouseover` stays text inside the attribute.
        expect(body).to eq(%(<div title="<script>&quot; onmouseover=alert(1) x=&quot;</script>">content</div>))
      end

      # ----------------------------------------------------------------
      # The independent review of the output policy (fresh subagent, 2026-12-12). Every
      # example here printed ticket data as code, an attribute or a scheme on ade2b30.
      # ----------------------------------------------------------------

      describe 'review F1: a tainted or foreign place refuses rather than escapes' do
        {
          'after an svg' => '<svg></svg><script>var n = {{ v }};</script>',
          'after a capture that opens an svg' =>
            '{% capture c %}<svg>{% endcapture %}{{ c }}</svg><script>var n = {{ v }};</script>',
          'inside an svg script' => "<svg><script>var s = '{{ v }}';</script></svg>"
        }.each do |label, source|
          it label do
            body = render(source, 'v' => "';alert(1)//")

            expect(body).not_to include('alert(1)')
          end
        end

        it 'reads an iframe and a noscript as raw text instead of tainting, so a later script still works' do
          body = render("<iframe></iframe><noscript></noscript><script>var s = '{{ v }}';</script>", 'v' => 'a')

          expect(body).to end_with("<script>var s = 'a';</script>")
        end
      end

      describe 'review F2: a tag or attribute name position' do
        {
          'an attribute name suffix' => '<a data-{{ k }}="1">',
          'a whole attribute' => '<a {{ k }}>',
          'a tag name' => '<{{ k }} class="c">'
        }.each do |label, source|
          it "refuses anything but a name in #{label}" do
            body = render(source, 'k' => 'x onclick=alert(1) y')

            expect(body).not_to include('onclick')
          end
        end

        it 'keeps a plain name' do
          expect(render('<a data-{{ k }}="1">', 'k' => 'status-id')).to eq('<a data-status-id="1">')
        end
      end

      describe 'review F3: the address is judged composed' do
        it 'two values that together make a scheme' do
          expect(render('<a href="{{ a }}{{ b }}">', 'a' => 'javascript', 'b' => ':alert(1)'))
            .not_to include('javascript:alert')
        end

        it 'a value whose literal suffix makes the scheme' do
          body = render('<a href="{{ s }}://{{ h }}/">', 's' => 'javascript', 'h' => '%0aalert(1)')

          expect(body).not_to include('javascript:')
        end

        it 'an array whose elements make a scheme' do
          expect(render('<a href="{{ a }}">', 'a' => ['javascript', ':alert(1)'])).to eq('<a href="#">')
        end

        it 'still composes a legitimate address from parts' do
          expect(render('<a href="{{ base }}/issues/{{ id }}?x={{ q }}">', 'base' => 'https://r.example',
                                                                           'id' => '7', 'q' => 'a:b'))
            .to eq('<a href="https://r.example/issues/7?x=a:b">')
        end
      end

      describe 'review F4: branches, raw bodies and cycles that change the text' do
        it 'a branch that ends inside a JS string' do
          body = render(%(<script>var s = '{% if a %}'{% endif %}{{ v }}';</script>), 'a' => true, 'v' => '+alert(1)//')

          expect(body).not_to include('+alert(1)')
        end

        it 'the same in a handler' do
          body = render(%(<b onclick="f('{% if a %}'{% endif %}{{ v }}')">), 'a' => true, 'v' => '+alert(1)//')

          expect(body).not_to include('+alert(1)')
        end

        it 'a raw body holding a quote, read as the text it is' do
          body = render(%(<script>var s = {% raw %}'{% endraw %}{{ v }}';</script>), 'v' => "';alert(1)//")

          expect(body).not_to include("';alert(1)")
        end

        it 'a cycle literal inside a handler string' do
          body = render(%(<b onclick="f('{% cycle "'", "'" %}{{ v }}')">), 'v' => '+alert(1)+')

          expect(body).not_to include('+alert(1)+')
        end

        it 'a branch that could make a scheme' do
          expect(render('<a href="{% if a %}javascript:{% endif %}{{ u }}">', 'a' => true, 'u' => 'alert(1)'))
            .not_to include('alert(1)')
        end

        it 'a branch that only changes a class leaves a later link alone' do
          body = render('<a class="{% if a %}on{% endif %}" href="{{ u }}">', 'a' => true, 'u' => '/issues/1')

          expect(body).to eq('<a class="on" href="/issues/1">')
        end

        it 'a json loop inside a script keeps the next json' do
          body = render('<script>var a = [{% for r in rows %}{{ r | json }},{% endfor %}]; var b = {{ b | json }};</script>',
                        'rows' => [1, 2], 'b' => 'x')

          expect(body).to eq('<script>var a = [1,2,]; var b = "x";</script>')
        end
      end

      describe 'review F5: regex or division' do
        it 'after a keyword' do
          body = render("<script>function q(c){return /'/.test(c)} var n = {{ v }};</script>", 'v' => 'alert(1)')

          expect(body).not_to include('alert(1)')
        end

        it 'a slash inside a character class' do
          body = render(%(<script>s.replace(/[/'"]/g, ''); var n = {{ v }};</script>), 'v' => 'alert(1)')

          expect(body).not_to include('alert(1)')
        end

        it 'still reads plain division as division' do
          expect(render('<script>var h = w / 2; var s = {{ x | json }};</script>', 'x' => 'a'))
            .to eq('<script>var h = w / 2; var s = "a";</script>')
        end
      end

      describe 'review F6: HTML5 tokenizer corners' do
        it '</ followed by a space is a bogus comment' do
          body = render('</ <script>{{ v | json }}</script>', 'v' => '"x')

          expect(body).not_to include('["x')
          expect(body).not_to include('"\\"x"')
        end

        it 'a closing script tag cut by an output' do
          body = render('<script>x = 1 </script{{ v }}', 'v' => 'x/;alert(1)//')

          expect(body).not_to include('alert(1)')
        end
      end

      describe 'review F7: entities the decoder does not read' do
        it 'a semicolon-less quote in a handler' do
          body = render('<img onerror="console.log(&quot{{ v | json }}&quot;)">', 'v' => ',alert(1))//')

          expect(body).not_to include('alert')
        end

        it 'a named tab in an address' do
          expect(render('<a href="java&Tab;{{ u }}">', 'u' => 'script:alert(1)')).not_to include('alert')
        end
      end

      describe 'review F8: more places that take an address' do
        it 'svg animation values' do
          body = render('<svg><a><animate attributeName="href" to="{{ u }}"/></a></svg>', 'u' => 'javascript:alert(1)')

          expect(body).not_to include('javascript:')
        end

        it 'a meta refresh' do
          body = render('<meta http-equiv="refresh" content="0;url={{ u }}">', 'u' => 'javascript:alert(1)')

          expect(body).not_to include('javascript:')
        end
      end

      # ----------------------------------------------------------------
      # Round 2 of the review (on ce3a472). Since the resolver reads the finished document, a
      # loop, a branch, a capture or a data-chosen name is no longer guessed at.
      # ----------------------------------------------------------------

      describe 'round 2' do
        it 'R1: a data-chosen attribute name cannot be an event handler' do
          body = render('<img src=x {{ k }}="{{ v }}">', 'k' => 'onerror', 'v' => 'alert(1)')

          expect(body).not_to include('onerror')
        end

        it 'R1: a data-chosen tag name cannot be script, textarea or svg' do
          %w[script textarea svg style xmp plaintext].each do |name|
            body = render('<{{ t }}>{{ v }}</{{ t }}>', 't' => name, 'v' => 'alert(1)')

            expect(body).not_to include("<#{name}>"), name
          end
        end

        it 'R2: a loop that prints a URL twice judges each row on its own text' do
          rows = [{ 'a' => '/', 'b' => 'x' }, { 'a' => 'javascript', 'b' => ':alert(1)' }]
          body = render('{% for i in rows %}<a href="{{ i.a }}{{ i.b }}">{% endfor %}', 'rows' => rows)

          expect(body).not_to include('javascript:alert')
        end

        it 'R3: a capture does not share anything with the document' do
          body = render('{% capture c %}<a href="{{ z }}">{% endcapture %}<a href="{{ a }}{{ b }}">x</a>{{ c }}',
                        'z' => '/', 'a' => 'javascript', 'b' => ':alert(1)')

          expect(body).not_to include('javascript:alert')
        end

        it 'R4: a loop inside an attribute' do
          expect(render('<a href="{% for x in xs %}{{ x }}{% endfor %}">', 'xs' => ['javascript', ':alert(1)']))
            .not_to include('javascript:alert')
        end

        it 'R5: two values in an unquoted address' do
          expect(render('<a href={{ a }}{{ b }}>', 'a' => 'javascript', 'b' => ':alert(1)'))
            .not_to include('javascript:alert')
        end

        it 'R6: nested blocks in a script string' do
          body = render(%(<script>var s = '{% if a %}{% if b %}'{% endif %}{% endif %}{{ v }}';</script>),
                        'a' => true, 'b' => true, 'v' => '+alert(1)//')

          expect(body).not_to include('+alert(1)')
        end

        it 'R7: an svg foreignObject and a CDATA section' do
          body = render(%(<svg><foreignObject><textarea><a title="</textarea><img src=x onerror={{ v }}>"></svg>),
                        'v' => 'alert(1)')
          expect(body).not_to include('alert(1)')

          body = render(%(<svg><![CDATA[><a title="]]><a onclick='{{ v }}'>x</a>"></svg>), 'v' => 'alert(1)')
          expect(body).not_to include('alert(1)')
        end

        it 'R8: an author colon in a branch' do
          expect(render('<a href="{{ a }}{% if t %}/{% else %}:{% endif %}x">', 'a' => 'javascript', 't' => false))
            .not_to include('javascript:x')
        end

        # What round 2 found broken, and must work.
        it 'a block inside a script leaves the rest of the script alone' do
          body = render(%(<script>var mode = {% if x %}1{% else %}0{% endif %}; var data = {{ rows | json }}; ) +
                        %(var s = '{{ s }}';</script>), 'x' => true, 'rows' => [1], 's' => 'a')

          expect(body).to eq(%(<script>var mode = 1; var data = [1]; var s = 'a';</script>))
        end

        it 'a legacy <!-- wrapper in a script does not taint the document' do
          body = render("<script><!--\nvar d = {{ rows | json }};\n//--></script><p>{{ s }}</p>",
                        'rows' => [1], 's' => 'x')

          expect(body).to eq("<script><!--\nvar d = [1];\n//--></script><p>x</p>")
        end

        it 'a self-closing svg and an svg left by HTML do not leave the document in svg' do
          body = render('<svg/><p>x</p><script>var d = {{ rows | json }};</script>', 'rows' => [1])
          expect(body).to end_with('<script>var d = [1];</script>')

          body = render('<svg><p>x</p><script>var d = {{ rows | json }};</script>', 'rows' => [1])
          expect(body).to end_with('<script>var d = [1];</script>')
        end

        it 'a branch that fixes the scheme before a value' do
          body = render('<a href="{% if p %}https://a{% else %}/x{% endif %}/issues/{{ slug }}">', 'p' => true,
                                                                                                'slug' => 'abc')

          expect(body).to eq('<a href="https://a/issues/abc">')
        end
      end

      # ----------------------------------------------------------------
      # Round 3 of the review (on 6b712e5): the token channel itself.
      # ----------------------------------------------------------------

      describe 'round 3' do
        def forged(id)
          "\uE000#{id}\uE001"
        end

        it 'K1: a field holding a token for its own output neither recurses nor raises' do
          expect(render('<p>{{ s }}</p>|{{ s | json }}|<a href="{{ s }}">', 's' => forged(0)))
            .to eq('<p>0</p>|&quot;0&quot;|<a href="0">') # the token characters dropped, the digit is text
        end

        it 'K1: fields that name each other do not expand' do
          big = forged(1) * 300
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          body = render('{{ a }}{{ b }}{{ c }}{{ d }}', 'a' => big, 'b' => forged(2) * 300,
                                                         'c' => forged(3) * 300, 'd' => 'x' * 100)

          expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
          expect(body).to eq(('1' * 300) + ('2' * 300) + ('3' * 300) + ('x' * 100))
        end

        it 'K1: a field cannot copy another output (the author\'s raw markup)' do
          body = render('{% assign m = "<b>x</b>" %}{{ m | raw }}{{ s }}', 's' => forged(0))

          expect(body).to eq('<b>x</b>0')
        end

        it 'K2: a value cannot complete an end tag in RCDATA or raw text' do
          body = render('<textarea>a</{{ k }}><img src=x onerror={{ v }}>', 'k' => 'textarea', 'v' => 'alert(1)')
          expect(body).not_to include('</textarea')

          body = render('<style>a</{{ k }}><img src=x onerror={{ v }}>', 'k' => 'style', 'v' => 'alert(1)')
          expect(body).not_to include('</style')
        end

        it 'L1: a string completes a tag name' do
          expect(render('<h{{ level }}>t</h{{ level }}>', 'level' => '2')).to eq('<h2>t</h2>')
        end

        it 'a capture keeps its values through strip, newline_to_br and append' do
          body = render('{% capture c %} <b>{{ x }}</b> {% endcapture %}{{ c | strip }}|' \
                        '{{ c | newline_to_br | append: y }}', 'x' => '<i>', 'y' => '<u>')

          expect(body).to eq('<b>&lt;i&gt;</b>| <b>&lt;i&gt;</b> &lt;u&gt;')
        end

        it 'the length limit holds while resolving' do
          widget = TemplateRenderer.new(policy: ExecutionPolicy.widget)
          result = widget.render('{% capture c %}{{ x }}{% endcapture %}{% for i in (1..30) %}{{ c }}{% endfor %}',
                                 render_context: context, assigns: { 'x' => 'y' * 100_000 })

          expect(result).to be_failure
          expect(result.code).to eq(:resource_limit)
        end
      end

      describe 'round 4' do
        it 'a token from data stays dead through escape and append onto a capture' do
          body = render('{% capture c %}<i>{{ a }}</i>{% endcapture %}{% assign e = s | escape %}{{ c | append: e }}',
                        'a' => 'A', 's' => "\uE0000\uE001")

          expect(body).to eq('<i>A</i>0')
        end

        it 'an accumulated capture keeps every row' do
          body = render('{% for r in rows %}{% capture acc %}{{ acc }}<li>{{ r }}</li>{% endcapture %}{% endfor %}{{ acc }}',
                        'rows' => (1..40).map { |n| "r#{n}" })

          expect(body.scan('<li>').length).to eq(40)
          expect(body).to start_with('<li>r1</li>')
        end

        it 'a very long accumulated capture is neither recursion nor a stack error, printed or as json' do
          source = '{% for r in rows %}{% capture acc %}{{ acc }}<li>{{ r }}</li>{% endcapture %}{% endfor %}' \
                   '{{ acc }}<script>var a = {{ acc | json }};</script>'
          body = render(source, 'rows' => (1..5000).map(&:to_s))

          expect(body.scan('<li>').length).to eq(5000)
          expect(body.scan('\\u003cli\\u003e').length).to eq(5000) # inside the JSON text
        end

        it 'a capture that doubles itself per row is a typed resource failure, quickly' do
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          result = TemplateRenderer.new(policy: ExecutionPolicy.widget).render(
            '{% capture acc %}x{% endcapture %}{% for r in (1..40) %}{% capture acc %}{{ acc }}{{ acc }}{% endcapture %}{% endfor %}{{ acc }}',
            render_context: context
          )

          expect(result).to be_failure
          expect(result.code).to eq(:resource_limit)
          expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 3
        end
      end

      # Independent review, round 5 (on 7f9fe55). Each example is red there.
      describe 'round 5' do
        def seconds
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          yield
          Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
        end

        def widget(source, assigns = {})
          TemplateRenderer.new(policy: ExecutionPolicy.widget).render(source, render_context: context, assigns: assigns)
        end

        describe 'A: many outputs in one attribute value are linear' do
          it 'in an href' do
            result = nil
            took = seconds do
              result = widget('<a href="/{% for i in (1..16000) %}{{ x }}{% endfor %}">go</a>', 'x' => 'abcdefghij')
            end

            expect(result).to be_success
            expect(result.body.length).to eq(16_000 * 10 + 18)
            expect(took).to be < 3
          end

          it 'in an event handler' do
            result = nil
            took = seconds do
              result = widget(%(<a onclick="f('{% for i in (1..16000) %}{{ x }}{% endfor %}')">go</a>), 'x' => 'a&b')
            end

            expect(result).to be_success
            opening = '<a onclick="f(' + "'" + 'a\\u0026ba\\u0026b'
            expect(result.body).to start_with(opening)
            expect(took).to be < 3
          end
        end

        it 'B: printing one large refused capture many times costs its text once' do
          source = '{% capture a %}javascript:{% endcapture %}{% for i in (1..20) %}{% capture a %}{{ a }}{{ a }}' \
                   '{% endcapture %}{% endfor %}{% for i in (1..40) %}<a href="{{ a }}">x</a>{% endfor %}'
          result = nil
          took = seconds { result = widget(source) }

          expect(result).to be_success
          expect(result.body).to eq('<a href="#">x</a>' * 40)
          expect(took).to be < 3
        end

        describe 'C: a capture through a plain filter is its text, never token numbers' do
          {
            '{{ c | replace: "b", "i" }}' => '&lt;i&gt;SECRET&lt;/i&gt;',
            '{{ c | remove: "<b>" }}' => 'SECRET&lt;/b&gt;',
            '{{ c | slice: 3, 6 }}' => 'SECRET',
            '{{ c | split: ">" | last }}' => 'SECRET&lt;/b',
            '{{ c | size }}' => '13',
            '{{ c.size }}' => '13'
          }.each do |use, expected|
            it use do
              expect(render("{% capture c %}<b>{{ s }}</b>{% endcapture %}#{use}", 's' => 'SECRET')).to eq(expected)
            end
          end

          it 'in an unquoted attribute, its outputs are decided where they land' do
            body = render('{% capture c %}x{{ s }}{% endcapture %}<a title={{ c }}>', 's' => %(a b"))

            expect(body).to eq('<a title=xa&#32;b&quot;>')
          end
        end

        it 'D: ifchanged compares what is printed' do
          body = render('{% for i in items %}{% ifchanged %}[{{ i }}]{% endifchanged %}{% endfor %}',
                        'items' => %w[a a b b a])

          expect(body).to eq('[a][b][a]')
        end

        describe 'E: a capture compares as its text' do
          {
            '{% if e == "SECRET" %}y{% endif %}' => 'y',
            '{% if "SECRET" == e %}y{% endif %}' => 'y',
            '{% if e contains "SEC" %}y{% endif %}' => 'y',
            '{% unless e != "SECRET" %}y{% endunless %}' => 'y',
            '{% if x == 1 or e == "SECRET" %}y{% endif %}' => 'y',
            '{% case e %}{% when "SECRET" %}y{% endcase %}' => 'y',
            '{% if e.size == 6 %}y{% endif %}' => 'y'
          }.each do |use, expected|
            it use do
              expect(render("{% capture e %}{{ s }}{% endcapture %}#{use}", 's' => 'SECRET')).to eq(expected)
            end
          end
        end

        describe 'F: `| json` of a capture carries its data text (decision B3), the printed copy is policed' do
          it 'prints the refused address as # and carries the text in the JSON' do
            body = render('{% capture c %}<a href="{{ u }}">x</a>{% endcapture %}{{ c }}<script>var h = {{ c | json }};</script>',
                          'u' => 'javascript:alert(1)')

            expect(body).to start_with('<a href="#">x</a><script>')
            expect(JSON.parse(body[/var h = (.*);/, 1])).to eq('<a href="javascript:alert(1)">x</a>')
          end
        end

        # Found while fixing F: `| json` un-escaped a value the author had escaped, so a page script
        # inserting it as HTML received markup. Back to Liquid's own string, as before
        # escape-by-default.
        it '`| escape | json` keeps the escaping' do
          body = render('<script>var h = {{ s | escape | json }};</script>', 's' => '<img src=x onerror=f()>')

          expect(JSON.parse(body[/var h = (.*);/, 1])).to eq('&lt;img src=x onerror=f()&gt;')
        end

        describe 'bounded reading of an address' do
          it 'accepts a long relative address' do
            expect(render('<a href="/{{ p }}">x</a>', 'p' => 'a' * 5000)).to eq(%(<a href="/#{'a' * 5000}">x</a>))
          end

          it 'refuses a scheme hidden behind more than the head of padding' do
            body = render('<a href="{{ p }}javascript:alert(1)">x</a>', 'p' => ' ' * 3000)

            expect(body).to eq('<a href="#javascript:alert(1)">x</a>')
            expect(degraded?(:url_refused)).to be(true)
          end

          it 'refuses a name longer than a name can be' do
            expect(render('<div {{ n }}=1>', 'n' => 'a' * 300)).to eq('<div =1>')
          end

          it 'checks `content` on <meta> only' do
            expect(render('<div content="{{ t }}">', 't' => 'url=javascript:x')).to eq('<div content="url=javascript:x">')
            expect(render('<meta http-equiv="refresh" content="0;url={{ t }}">', 't' => 'javascript:x'))
              .to eq('<meta http-equiv="refresh" content="0;url=">')
          end
        end

        it 'resolving stops at the render deadline' do
          clock = 0.0
          budget = Budget.new(deadline_ms: 15, clock: -> { clock += 10.0 })
          liquid = ::Liquid::Context.new({}, {}, { Budget::REGISTER_KEY => budget,
                                                   OutputEscaping::REGISTER_OUTPUTS => ['x'] * 1000 })
          document = (0...1000).map { |id| "#{id}" }.join

          expect { OutputResolver.new(liquid).resolve(document) }.to raise_error(Budget::DeadlineExceeded)
        end
      end

      # Independent review, round 6 (on 4c6246d). Red there.
      describe 'round 6' do
        let(:hostile) { 'x onmouseover=alert(1) a' }

        describe 'F1: data joined to a capture is decided where it lands, never baked into it' do
          {
            'append' => '{% capture c %}{% endcapture %}<a title={{ c | append: s }}>z</a>',
            'prepend' => '{% capture c %}{% endcapture %}<a title={{ c | prepend: s }}>z</a>',
            'array' => '{% capture c %}{% endcapture %}{% assign arr = c | sort | concat: l %}<a title={{ arr }}>z</a>'
          }.each do |label, source|
            it "in an unquoted attribute: #{label}" do
              body = render(source, 's' => hostile, 'l' => [hostile])

              expect(body).to eq('<a title=x&#32;onmouseover&#61;alert(1)&#32;a>z</a>')
            end
          end

          it 'in text, an address and a handler' do
            handler = '<a onclick="f(' + "'" + '{{ c | append: s }}' + "'" + ')">'
            source = '{% capture c %}<b>{% endcapture %}{% capture e %}{% endcapture %}{{ c | append: s }}|' \
                     '<a href="{{ e | append: u }}">' + handler
            body = render(source, 's' => '<i>', 'u' => 'javascript:x')

            expect(body).to start_with('<b>&lt;i&gt;|<a href="#">')
            expect(body).not_to include('<i>')
          end

          it 'keeps the data text of the joined capture' do
            expect(render('{% capture c %}a{% endcapture %}{% assign d = c | append: s %}{% if d == "a<i>" %}y{% endif %}',
                          's' => '<i>')).to eq('y')
          end
        end

        it 'F2: names from a large derived capture are decided from its head, in time' do
          source = '{% capture c %}{% for i in (1..1000) %}{{ s }}{% endfor %}{% endcapture %}' \
                   "{% for i in (1..300) %}<a {{ c | append: '' }}=1>{% endfor %}"
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          result = TemplateRenderer.new(policy: ExecutionPolicy.widget)
                                   .render(source, render_context: context, assigns: { 's' => 'a' * 15_000 })

          expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 4
          expect(result).to be_success
          expect(result.body).to eq('<a =1>' * 300)
        end
      end

      # Independent review, round 7 (on 1473fe7). Red there.
      describe 'round 7' do
        let(:zeros) { '0' * 21_000 }

        it 'a long numeric entity cut at the head does not hide a scheme, in a capture' do
          body = render("{% capture c %}&#" + zeros + "106;avascript:alert('{{ s }}'){% endcapture %}<a href=\"{{ c }}\">x</a>",
                        's' => 'data')

          expect(body).to eq('<a href="#">x</a>')
        end

        it 'nor in an escaped value' do
          body = render('{% assign x = p | escape_once | append: s %}<a href="{{ x }}">x</a>',
                        'p' => "&#" + zeros + "106;avascript:alert(1)", 's' => 'data')

          expect(body).to eq('<a href="#">x</a>')
        end

        it 'names from a capture of many empty outputs are decided in time' do
          source = '{% capture c %}{% for i in (1..30000) %}{{ e }}{% endfor %}{% endcapture %}' \
                   '{% for i in (1..300) %}<a {{ c }}=1>{% endfor %}'
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          result = TemplateRenderer.new(policy: ExecutionPolicy.widget)
                                   .render(source, render_context: context, assigns: { 'e' => '' })

          expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 4
          expect(result).to be_success
          expect(result.body).to eq('<a =1>' * 300)
        end
      end

      # Independent review, round 8 (on 5e33888). Red there.
      describe 'round 8' do
        let(:pad) { "" * 3000 }

        {
          'href' => ['<a href="{{ u }}">x</a>', '<a href="#">x</a>'],
          'an array in href' => ['<a href="{{ l }}">x</a>', '<a href="#">x</a>'],
          'srcset' => ['<img srcset="{{ u }}">', '<img srcset="#">'],
          'meta refresh' => ['<meta http-equiv="refresh" content="0;url={{ u }}">', '<meta http-equiv="refresh" content="0;url=">']
        }.each do |label, (source, expected)|
          it "F1: private-character padding from data does not hide a scheme: #{label}" do
            u = pad + 'javascript:alert(1)'

            expect(render(source, 'u' => u, 'l' => [u])).to eq(expected)
          end
        end

        it 'F1: nor in an author capture' do
          expect(render("{% capture c %}#{pad}javascript:{{ s }}{% endcapture %}<a href=\"{{ c }}\">x</a>", 's' => 'x'))
            .to eq('<a href="#">x</a>')
        end

        it 'F2: a cut value is not joined to the text after it' do
          expect(render('<a href="{{ u }}/p">x</a>', 'u' => "#{'a' * 3000}:alert(1)")).to eq('<a href="#/p">x</a>')
        end
      end

      # Independent review, round 9 (on b178d15). Red there.
      it 'round 9: the deadline is read by the size of what is decided, not only by count' do
        clock = 0.0
        budget = Budget.new(deadline_ms: 15, clock: -> { clock += 10.0 })
        big = "" * 1_500_000
        liquid = ::Liquid::Context.new({}, {}, { Budget::REGISTER_KEY => budget,
                                                 OutputEscaping::REGISTER_OUTPUTS => [big, big] })

        expect { OutputResolver.new(liquid).resolve("01") }
          .to raise_error(Budget::DeadlineExceeded)
      end

      # OpenAI cross-review of 138969b..dacbc6f, docs/reviews/openai-2026-12-12-dacbc6f.md. Red on
      # dacbc6f. The principle: a decision that depends on characters across a piece boundary
      # either carries the state across or fails closed.
      describe 'OpenAI cross-review on dacbc6f' do
        def href(body)
          CGI.unescapeHTML(body[/href="([^"]*)"/, 1].to_s)
        end

        describe 'finding 1: the literal text after a value is decoded before the scheme is judged' do
          it 'refuses java + &#x73;cript:' do
            body = render('<a href="{{ prefix }}&#x73;cript:alert(1)">Open</a>', 'prefix' => 'java')

            expect(href(body)).not_to match(/\Ajavascript:/i)
            expect(body).to eq('<a href="#&#x73;cript:alert(1)">Open</a>')
            expect(degraded?(:url_refused)).to be(true)
          end

          it 'refuses an entity the decoder cannot read the way a browser does' do
            body = render('<a href="{{ prefix }}&#x73cript:alert(1)">Open</a>', 'prefix' => 'java')

            expect(href(body)).to start_with('#')
          end

          it 'still accepts a relative address with an escaped query' do
            expect(render('<a href="{{ p }}?a=1&amp;b=2">x</a>', 'p' => '/x')).to eq('<a href="/x?a=1&amp;b=2">x</a>')
          end
        end

        describe 'finding 2: a comment or end tag split by an output is read across it' do
          it 'reads --{{ empty }}> as the end of the comment' do
            body = render('<!-- --{{ empty }}><script>{{ payload }}</script>', 'empty' => '', 'payload' => 'alert(1)')

            expect(body).to eq('<!-- --><script></script>')
          end

          it 'and when the split comes from a capture' do
            body = render('{% capture d %}{{ e }}{% endcapture %}<!-- --{{ d }}><script>{{ payload }}</script>',
                          'e' => '', 'payload' => 'alert(1)')

            expect(body).to eq('<!-- --><script></script>')
          end

          it 'reads </scr{{ empty }}ipt> as the end of the script' do
            body = render('<script>var a = 1;</scr{{ empty }}ipt><p>{{ v }}</p>', 'empty' => '', 'v' => '<b>')

            expect(body).to eq('<script>var a = 1;</script><p>&lt;b&gt;</p>')
          end

          it 'reads <!{{ empty }}-- as a comment start' do
            body = render('<!{{ e }}-- <script>{{ payload }}</script> --><p>{{ v }}</p>',
                          'e' => '', 'payload' => 'alert(1)', 'v' => 'x')

            expect(body).to eq('<!-- <script>alert(1)</script> --><p>x</p>')
          end
        end

        describe 'finding 3: an escape at the end of a piece is kept for the next' do
          it 'in a string' do
            body = render('<script>var s="\\{{ empty }}"; var t={{ payload | json }};</script>',
                          'empty' => '', 'payload' => ';alert(1)//')

            expect(body).to eq('<script>var s="\\"; var t=;</script>')
          end

          it 'in a regular expression' do
            body = render('<script>var r=/\\{{ empty }}/; var t={{ payload | json }};</script>',
                          'empty' => '', 'payload' => ';alert(1)//')

            expect(body).not_to include('alert(1)')
          end

          it 'and a block comment closed across a piece still reads the code after it' do
            body = render("<script>/* *{{ e }}/ var t='{{ v }}';</script>", 'e' => '', 'v' => "a'b")

            expect(body).to eq("<script>/* */ var t='a\\u0027b';</script>")
          end
        end
      end

      # Curator decision 2026-12-12: a string from data in script code position stays refused,
      # made friendly. The notice names the line and the expression, and has its own text
      # (`output_refused_script`) that says to use `| json`.
      describe 'a value written as script code' do
        def places(code)
          context.diagnostics.degradations.select { |d| d.code == code }.map { |d| d.data['place'] }
        end

        it 'is refused with a notice that names the line and the expression' do
          body = render(%(<p>x</p>\n<script>var created = [{{ x | join: "," }}];</script>), 'x' => %w[a b])

          expect(body).to eq(%(<p>x</p>\n<script>var created = [];</script>))
          expect(places(:output_refused_script)).to eq([%(<script> line 2: {{ x | join: "," }})])
          expect(context.diagnostics.include?(:output_refused)).to be(false)
        end

        it 'and as a plain value in a handler' do
          render('<a onclick="go({{ id }})">x</a>', 'id' => '7')

          expect(places(:output_refused_script)).to eq(['onclick= line 1: {{ id }}'])
        end

        it 'keeps the general notice for a place that is not script code' do
          render("<!-- --{{ e }}", 'e' => 'x')

          expect(places(:output_refused).first).to include('line 1: {{ e }}')
          expect(context.diagnostics.include?(:output_refused_script)).to be(false)
        end
      end

      # Independent review of 2f45331..cadbc29, F1, red there: `</svg>` inside `<math>` closed
      # foreign content in the reading but not in the browser, so `<![CDATA[` read as a bogus
      # comment where the browser reads CDATA text, and a value landed in a live handler
      # (measured in Chromium).
      describe 'an end tag for a foreign element that is not open' do
        it 'is ignored, so CDATA inside MathML still taints' do
          body = render('<math></svg><![CDATA[><a href="]]><img src=x onerror={{ v }} ">', 'v' => 'alert(1)')

          expect(body).not_to include('alert(1)')
          expect(degraded?(:output_refused)).to be(true)
        end

        it 'closes the innermost element of that name and what is inside it' do
          body = render('<svg><math></svg><p title="{{ v }}">x</p>', 'v' => '"a')

          expect(body).to eq('<svg><math></svg><p title="&quot;a">x</p>')
        end
      end
    end
  end
end
