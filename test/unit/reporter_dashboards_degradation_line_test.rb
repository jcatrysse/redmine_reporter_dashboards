# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# UX decision 5 (Jan, 2026-12-12) — a widget's degradations as ONE line, and the reworded
# `aggregation_axis_truncated` sentence in all twelve locales.
class ReporterDashboardsDegradationLineTest < ActiveSupport::TestCase
  include Redmine::I18n

  Text = RedmineReporterDashboards::DegradationText
  LiquidDegradation = RedmineReporterDashboards::Liquid::Diagnostics::Degradation
  RenderDegradation = RedmineReporterDashboards::Render::Degradation
  LOCALES = %w[de en es fr hu it nl pl pt pt-BR ru zh].freeze

  def teardown
    set_language_if_valid('en')
  end

  def truncated(count: 1)
    LiquidDegradation.new(code: :aggregation_axis_truncated, detail: 'raw detail',
                          data: { group_by: 'issue', kept: 15, folded: 11 }, count: count)
  end

  def test_the_line_joins_every_sentence_in_order
    set_language_if_valid('en')
    engine = RenderDegradation.new(capability: :legacy_engine)

    line = Text.line([truncated, engine])

    assert_equal "#{Text.for(truncated)} #{Text.for(engine)}", line
    assert line.start_with?('By issue: 15 listed, 11 more under "(other)".'), line
  end

  # Two edges: nothing at all, and the occurrence count a repeated code carries.
  def test_an_empty_list_is_an_empty_line_and_a_repeat_keeps_its_count
    assert_equal '', Text.line([])
    assert_equal '', Text.line(nil)
    assert_match(/\(3x\)\z/, Text.line([truncated(count: 3)]))
  end

  # A code with no key still prints its raw text, so nothing disappears from the line.
  def test_an_unknown_code_still_prints
    unknown = LiquidDegradation.new(code: :rrd_no_such_code, detail: 'raw words')

    assert_includes Text.line([unknown]), 'raw words'
  end

  # Every locale: a real sentence, all three numbers in it, the bucket label as the report
  # prints it, and not the English string pasted in.
  def test_the_truncation_sentence_is_translated_and_interpolated_in_every_locale
    english = nil
    LOCALES.each do |locale|
      set_language_if_valid(locale)
      text = Text.for(truncated)

      assert_not_includes text, 'translation missing', locale
      assert_not_includes text, '%{', locale
      %w[issue 15 11 (other)].each { |part| assert_includes text, part, locale }
      english = text if locale == 'en'
      assert(locale == 'en' || text != english, "#{locale} is the English sentence")
    end
  end
end
