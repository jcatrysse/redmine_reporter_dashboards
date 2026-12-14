# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Build H1, independent review F2: the 50-key cap under concurrent writes.
#
# `scope_has_room` counts and the insert follows. Without a lock, parallel writes of NEW keys
# into a scope holding 49 all count 49 and all insert. The write takes the user's row as a
# lock, so they serialise. Non-transactional for the reason
# `reporter_dashboards_share_link_concurrency_test.rb` gives: a transactional test pins one
# connection and could never race.
class ReporterDashboardsUserStateConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  fixtures :projects, :users

  State = RedmineReporterDashboards::UserState
  # Three: with the main thread that is four connections, inside the default pool of five. A
  # thread that cannot get a connection would never arrive, and the barrier would wait for
  # ever (HANDOVER §1), so arriving is in an `ensure` and the pool size is asserted.
  THREADS = 3

  def setup
    @jsmith = User.find_by!(login: 'jsmith')
    @template = RedmineReporterDashboards::Template.create!(
      project: Project.find(1), author: @jsmith, name: 'Raced state',
      content: '<p>x</p>', source: 'issues', output: 'combined'
    )
    @scope = RedmineReporterDashboards::UserStateScope::Scope.new(
      scope_key: 'tab:990001:report_by_issues', template_id: @template.id
    )
  end

  def teardown
    State.where(template_id: @template.id).delete_all if @template
    RedmineReporterDashboards::Template.where(id: @template.id).delete_all if @template
  end

  def test_parallel_new_keys_never_exceed_the_cap
    assert_operator ActiveRecord::Base.connection_pool.size, :>, THREADS,
                    'precondition: every thread needs its own connection'
    (State::MAX_KEYS_PER_SCOPE - 1).times { |i| State.write(@jsmith, @scope, "seed#{i}", '1') }

    arrived = Queue.new
    go = Queue.new
    results = Queue.new
    threads = THREADS.times.map do |n|
      Thread.new do
        begin
          ActiveRecord::Base.connection_pool.with_connection do
            arrived << :ready
            go.pop
            results << State.write(@jsmith, @scope, "new#{n}", '1').last
          end
        ensure
          arrived << :gave_up
        end
      end
    end
    THREADS.times { arrived.pop }
    THREADS.times { go << :go }
    threads.each(&:join)

    outcomes = Array.new(THREADS) { results.pop }
    assert_equal State::MAX_KEYS_PER_SCOPE, State.where(user_id: @jsmith.id, scope_key: @scope.scope_key).count
    assert_equal 1, outcomes.count(nil)
    assert_equal THREADS - 1, outcomes.count('too_many_keys')
  end
end
