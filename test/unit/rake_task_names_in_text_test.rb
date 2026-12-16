# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)
require 'rake'

# UX-39 — every `reporter_dashboards:` rake task a locale or a guide tells somebody to run
# must exist. The import refusal sent administrators to `exchange:plan` and `:apply`, two
# tasks that were renamed long before, in all twelve locales and in the admin guide.
class RakeTaskNamesInTextTest < ActiveSupport::TestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__).freeze
  RAKE_FILE = File.join(PLUGIN_ROOT, 'lib/tasks/reporter_dashboards.rake').freeze
  TEXTS = (Dir[File.join(PLUGIN_ROOT, 'config/locales/*.yml')] +
           %w[README.md docs/admin-guide.md docs/user-guide.md docs/template-authoring.md]
             .map { |path| File.join(PLUGIN_ROOT, path) }
             .select { |path| File.exist?(path) }).freeze
  TASK_NAME = /\breporter_dashboards(?::[a-z_]+)+/

  def setup
    @previous = Rake.application
    Rake.application = Rake::Application.new
    Rake::Task.define_task(:environment)
    load RAKE_FILE
  end

  def teardown
    Rake.application = @previous
  end

  def test_the_texts_name_at_least_one_task
    assert TEXTS.sum { |path| File.read(path, encoding: 'UTF-8').scan(TASK_NAME).size }.positive?
  end

  def test_every_task_named_in_a_locale_or_a_guide_exists
    missing = TEXTS.flat_map do |path|
      File.read(path, encoding: 'UTF-8').scan(TASK_NAME).uniq
          .reject { |name| Rake::Task.task_defined?(name) }
          .map { |name| "#{File.basename(path)}: #{name}" }
    end

    assert_empty missing.uniq, 'these texts name rake tasks that do not exist'
  end
end
