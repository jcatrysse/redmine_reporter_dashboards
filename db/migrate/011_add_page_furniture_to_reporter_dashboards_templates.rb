# frozen_string_literal: true

# Page header and footer text per template (FR-59's neighbour: a formal document needs a
# footer that is the engine's, not spacing that drifts).
#
# TWO PLAIN-TEXT COLUMNS, nullable, no default. NULL and '' both mean "no furniture", so a
# template saved before this migration renders exactly as it did. `string`, not `text`: the
# model caps them at `Template::MAX_STRING`, the cross-engine limit every other string
# column here is held to, and a footer line has no use for more.
#
# Rule 5 (§7) applies, as for migration 008: the model reads them through
# `Compat.column_present?`, so an install one minor behind prints no furniture instead of
# raising. `change` with two `add_column`s is its own reverse; G11 checks that it reverses.
class AddPageFurnitureToReporterDashboardsTemplates < ActiveRecord::Migration[6.1]
  def change
    add_column :reporter_dashboards_templates, :page_header, :string
    add_column :reporter_dashboards_templates, :page_footer, :string
  end
end
