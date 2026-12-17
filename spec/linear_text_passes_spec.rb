# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'

require_relative 'spec_helper'
require_relative '../lib/redmine_reporter_dashboards/assets'
require_relative '../lib/redmine_reporter_dashboards/liquid/html_context'

# Round 4, point 1: the passes over a finished report stay LINEAR when the report holds one
# non-ASCII character.
#
# On a String that is not ASCII-only, `text[i]`, `text.index(x, i)` and `text[i, n] = y` cost
# O(i). The asset scanner, the splice and the escaping context all stepped through the
# document that way, so one `é` made a 300-row My page block take 33 s instead of 0.6 s.
#
# No clock here. Each example counts the work of those calls: every call of a
# character-indexed String method, or of `downcase` and `each_char`, which walk the whole
# String, on a String that is not ASCII-only adds that String's size.
# A pass that indexes the whole document per step does about N steps of size N, so doubling
# the document quadruples the count; a linear pass doubles it. The examples double the
# document and allow a factor of 2.5.
RSpec.describe 'Linear passes over a non-ASCII document' do
  let(:char_indexed) { [:[], :[]=, :slice, :slice!, :index, :rindex, :downcase, :each_char] }

  def character_indexing_work(&block)
    work = 0
    trace = TracePoint.new(:c_call) do |tp|
      next unless tp.defined_class == String && char_indexed.include?(tp.method_id)

      text = tp.self
      work += text.bytesize unless text.encoding == Encoding::BINARY || text.ascii_only?
    end
    trace.enable(&block)
    work
  end

  def expect_linear(build)
    documents = [build.call(1), build.call(2)]
    small = character_indexing_work { yield documents.first }
    large = character_indexing_work { yield documents.last }
    expect(large).to be <= (2.5 * [small, 1].max), "work #{small} -> #{large} when the document doubles"
  end

  let(:origin) { RedmineReporterDashboards::Assets::Origin.from_settings('https', 'redmine.example') }

  describe RedmineReporterDashboards::Assets::DocumentScanner do
    def document(scale)
      row = "<tr title=\"caf\u00e9 > b\"><td><img alt=\"x\" src=\"/plugin_assets/rrd/logo.png\"></td>" \
            "<td style=\"color:red\">\u20ac 12</td></tr>"
      "<table>#{row * (200 * scale)}</table>"
    end

    it 'does work linear in the document' do
      expect(document(1)).not_to be_ascii_only
      expect_linear(->(scale) { document(scale) }) { |html| described_class.scan(html, origin: origin) }
    end

    it 'still answers character spans: each span cuts its value out of the document' do
      html = "<p>\u00e9\u20ac\u{1F642}</p><img src=\"/a\u00e9.png\"><link rel=stylesheet href='/s.css'>" \
             "<style>.a{background:url(/b\u00e9.png)}</style><script src=\"/j.js\"></script>"
      references = described_class.scan(html, origin: origin)

      expect(references.map(&:raw)).to eq(["/a\u00e9.png", '/s.css', "/b\u00e9.png", '/j.js'])
      references.each { |reference| expect(html[*reference.span]).to eq(reference.raw) }
      expect(references.map { |reference| reference.raw.encoding }.uniq).to eq([Encoding::UTF_8])
      link, script = references.values_at(1, 3)
      expect(html[*link.element_span]).to eq("<link rel=stylesheet href='/s.css'>")
      expect(html[*script.element_span]).to eq('<script src="/j.js"></script>')
    end

    # Review of round 4: the binary scan compares names as a browser does, and reads broken
    # UTF-8 instead of raising on it.
    it 'folds tag and rel names in ASCII only, as a browser does' do
      html = "<script>x</\u017Fcript><img src=\"/a.png\"></script><link rel=\"mas\u212A-icon\" href=\"/m.svg\">" \
             '<IMG SRC="/b.png">'
      expect(described_class.scan(html, origin: origin).map(&:raw)).to eq(['/b.png'])
    end

    it 'scans a document with broken UTF-8' do
      html = (+"<p>caf\xE9 \u00e9</p><img src=\"/a.png\">").force_encoding(Encoding::UTF_8)
      expect(html).not_to be_valid_encoding
      references = described_class.scan(html, origin: origin)

      expect(references.map(&:raw)).to eq(['/a.png'])
      expect(html[*references.first.span]).to eq('/a.png')
    end
  end

  describe RedmineReporterDashboards::Assets::Resolver do
    around do |example|
      Dir.mktmpdir('rrd-linear') do |dir|
        @tmp = dir
        File.binwrite(File.join(dir, 'logo.png'), "\x89PNG#{'x' * 40}")
        example.run
      end
    end

    def resolver
      store = RedmineReporterDashboards::Assets::LocalStore.new(roots: { '/plugin_assets/rrd' => @tmp })
      described_class.new(policy: RedmineReporterDashboards::Assets::Policy.bundled, local_store: store,
                          engine_capabilities: [:asset_inline], origin: origin)
    end

    def document(scale)
      row = "<p>caf\u00e9 \u20ac</p><img src=\"/plugin_assets/rrd/logo.png\">#{'x' * 400}"
      row * (100 * scale)
    end

    it 'scans and splices with work linear in the document' do
      expect_linear(->(scale) { document(scale) }) { |html| resolver.call(html) }
    end

    it 'splices every replacement at its character span' do
      html = "\u00e9<img src=\"/plugin_assets/rrd/logo.png\">\u20ac<img src=\"/plugin_assets/rrd/logo.png\">\u{1F642}"
      result = resolver.call(html)

      expect(result).to be_ok
      expect(result.body).to match(%r{\A\u00e9<img src="data:image/png;base64,[^"]+">\u20ac<img src="data:image/png;base64,[^"]+">\u{1F642}\z})
      expect(result.body.encoding).to eq(Encoding::UTF_8)
    end
  end

  describe RedmineReporterDashboards::Liquid::HtmlContext do
    it 'reads markup with work linear in the piece' do
      row = "<tr class=\"r\"><td><a href=\"/issues/1\">caf\u00e9</a></td><td style=\"color:red\">x</td></tr>\n"
      expect_linear(->(scale) { row * (150 * scale) }) { |piece| described_class.new.feed(piece) }
    end

    it 'reads a script with work linear in the piece' do
      line = "var a = [1, 2].map(function (x) { return x * 2; }); if (a < 3) { c = \"s\" + d / 2; }\n"
      expect_linear(->(scale) { "<script>// \u00a9\n#{line * (150 * scale)}</script>" }) do |piece|
        described_class.new.feed(piece)
      end
    end

    # Review of round 4: each `<script>`, `<style>` or `<textarea>` lowercased the whole piece
    # again to find its end tag.
    it 'reads many raw-text elements with work linear in the piece' do
      element = "<script>var a = 1;</script><style>.b{color:red}</style><textarea>c</textarea>\n"
      expect_linear(->(scale) { "<p>caf\u00e9</p>#{element * (100 * scale)}" }) do |piece|
        described_class.new.feed(piece)
      end
    end

    it 'finds an end tag with ASCII case folding only, as a browser does' do
      expect(described_class.new.feed("<p>\u0130</p><script>x</SCRIPT>").state).to eq(:data)
      expect(described_class.new.feed("<script>x</\u017Fcript>").raw_text?).to be(true)
    end

    # A broken byte never swallows the `<` after it, in Ruby as in a browser's decoder. Inside
    # a script, or a tag, broken UTF-8 still raises, so the report fails rather than guesses.
    it 'reads broken UTF-8 inside a style or a textarea as text, and still finds its end tag' do
      piece = (+"<style>.a{content:\"\xE3\x81\"}</style><textarea>\xF0\x9F</textarea><p>")
              .force_encoding(Encoding::UTF_8)
      expect(piece).not_to be_valid_encoding

      context = described_class.new.feed(piece)
      expect([context.state, context.element, context.tainted?]).to eq([:data, nil, false])
      expect { described_class.new.feed(piece.sub('<style>', '<script>').sub('</style>', '</script>')) }
        .to raise_error(ArgumentError)
    end

    it 'ends a non-ASCII piece in the same state as an ASCII one' do
      ascii = described_class.new.feed('<p title="cafe">x</p><script>var s = "e"; if (a /')
      other = described_class.new.feed("<p title=\"caf\u00e9\">x</p><script>var s = \"\u00e9\"; if (a /")

      expect([other.state, other.element, other.script_state, other.pending?])
        .to eq([ascii.state, ascii.element, ascii.script_state, ascii.pending?])
      expect(other.raw_tail).to eq("s = \"\u00e9\"; if (a /")
    end
  end
end
