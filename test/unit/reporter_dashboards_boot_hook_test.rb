# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The after_plugins_loaded listener lives under lib/, which Redmine 7 reloads with the rest of
# the plugin in development; a top-level class in init.rb kept the old `Listener` superclass
# after a reload and failed with "superclass mismatch" (UX audit round 1, "Found on the way").
class ReporterDashboardsBootHookTest < ActiveSupport::TestCase
  def test_the_listener_is_a_reloadable_constant_under_the_plugin_namespace
    assert_equal Redmine::Hook::Listener, RedmineReporterDashboards::BootHook.superclass
    assert_not Object.const_defined?(:RedmineReporterDashboardsLoader, false),
               'init.rb must not define a top-level listener class'
  end

  def test_the_listener_is_registered_for_after_plugins_loaded
    assert_includes Redmine::Hook.hook_listeners(:after_plugins_loaded).map(&:class),
                    RedmineReporterDashboards::BootHook
  end
end
