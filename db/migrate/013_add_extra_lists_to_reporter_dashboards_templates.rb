# frozen_string_literal: true

# Build H2 (Jan, 2026-12-14) — the EXTRA LISTS a template declares: named saved-query
# slots that a dashboard block fills, one picker per list.
#
# ONE NULLABLE TEXT COLUMN holding a small JSON array of `{"name", "label"}` objects. NULL
# and '' both mean "no extra lists", so every template saved before this migration renders
# and edits exactly as it did. JSON is written and read by the model itself
# (`Template#extra_lists`), not by `serialize`: CLAUDE.md §5 records that `coder:` is
# silently discarded on Rails 6.1, and a plain string with an explicit parse has no such
# trap. At most five lists of a 31-character slug and a 60-character label, so the column
# never holds more than about a kilobyte; `text` rather than `string` because 255 bytes is
# not enough for five.
#
# Rule 5 (§7) applies, as for migrations 008 and 011: the model reads it through
# `Compat.column_present?`, so an install one minor behind shows no "Extra lists" section
# instead of raising. `change` with one `add_column` is its own reverse; G11 checks it.
#
# Number 013 is reserved for this build; 012 belongs to build H1, which runs in parallel.
class AddExtraListsToReporterDashboardsTemplates < ActiveRecord::Migration[6.1]
  def change
    add_column :reporter_dashboards_templates, :extra_lists, :text
  end
end
