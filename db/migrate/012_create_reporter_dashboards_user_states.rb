# frozen_string_literal: true

# Build H1 (Jan, 2026-12-14) — per-user state for report blocks.
#
# A report frame is an opaque-origin sandbox, so it has no cookies and no localStorage, and
# that stays. What an interactive template needs to remember for one reader (a column
# layout, starred rows, favourites) lives here instead, one row per key.
#
# `scope_key` is DERIVED BY THE SERVER from the block the frame belongs to (`my:<block>` or
# `tab:<tab id>:<block>`, `UserStateScope`), never taken from the frame. `template_id` is
# the template the block showed when the row was written: a block that switches template
# does not hand the old state to the new one, because reads filter on it.
#
# Reversible by construction: one `create_table` and one `add_index` inside `change`, both
# of which `CommandRecorder` inverts (G11, T-36).
class CreateReporterDashboardsUserStates < ActiveRecord::Migration[6.1]
  def change
    create_table :reporter_dashboards_user_states do |t|
      t.integer :user_id, null: false
      t.string  :scope_key, null: false, limit: 128
      t.integer :template_id, null: false
      t.string  :key, null: false, limit: 64
      t.text    :value, null: false

      t.timestamps null: false
    end

    add_index :reporter_dashboards_user_states, [:user_id, :scope_key, :key],
              unique: true, name: 'index_rd_user_states_on_user_scope_key'
    add_index :reporter_dashboards_user_states, :template_id,
              name: 'index_rd_user_states_on_template'
  end
end
