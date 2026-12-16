#!/usr/bin/env bash
# The administrator's command-line workflows, walked in the order an administrator would
# run them, each with its full output and exit code in $WALK_OUT/rake/. See README.md.
#
#   WALK_REDMINE_DIR=/opt/redmine70 WALK_OUT=tmp/walkthrough test/walkthrough/rake_walk.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REDMINE="${WALK_REDMINE_DIR:-/opt/redmine70}"
OUT="$(mkdir -p "${WALK_OUT:-tmp/walkthrough}/rake" && cd "${WALK_OUT:-tmp/walkthrough}" && pwd)"
export RAILS_ENV=development

step() {
  local name="$1"; shift
  local file="$OUT/rake/$name.txt"
  {
    echo "\$ $*"
    (cd "$REDMINE" && env "$@" 2>&1)
    echo "[exit $?]"
  } > "$file"
  echo "== $name: $(tail -n 1 "$file")"
}

(cd "$REDMINE" && WALK_RESET=1 bundle exec rails runner "$HERE/seed.rb" && bundle exec rails runner "$HERE/legacy_seed.rb")

# 1. Migration from the old reporter plugin.
step 01-migrate-plan        bundle exec rake reporter_dashboards:migrate_from_reporter:plan
step 02-migrate-run-dry     RRD_DRY_RUN=1 bundle exec rake reporter_dashboards:migrate_from_reporter:run
step 03-migrate-run         bundle exec rake reporter_dashboards:migrate_from_reporter:run
step 04-migrate-run-again   bundle exec rake reporter_dashboards:migrate_from_reporter:run
step 05-migrate-status      bundle exec rake reporter_dashboards:migrate_from_reporter:status
(cd "$REDMINE" && bundle exec rails runner '
  puts RedmineReporterDashboards::Template.where.not(source_template_id: nil).order(:id)
         .map { |t| [t.id, t.name, t.project&.identifier || "(global)", "visibility=#{t.visibility}", t.author.login].join(" | ") }
' > "$OUT/rake/06-migrated-templates.txt" 2>&1)

# 2. Export, then import as an administrator moving templates between installations.
step 07-export-project      RRD_PROJECT=harbour RRD_OUT="$OUT/bundle-harbour.json" bundle exec rake reporter_dashboards:export:bundle
step 08-export-all          RRD_OUT="$OUT/bundle-all.json" bundle exec rake reporter_dashboards:export:bundle
step 09-import-plan-no-project RRD_FILE="$OUT/bundle-harbour.json" bundle exec rake reporter_dashboards:import:plan
step 10-import-run-no-project  RRD_FILE="$OUT/bundle-harbour.json" bundle exec rake reporter_dashboards:import:run
step 11-import-plan-fleet   RRD_FILE="$OUT/bundle-harbour.json" RRD_PROJECT=fleet bundle exec rake reporter_dashboards:import:plan
step 12-import-run-fleet    RRD_FILE="$OUT/bundle-harbour.json" RRD_PROJECT=fleet RRD_ACTOR=admin bundle exec rake reporter_dashboards:import:run
step 13-import-run-again    RRD_FILE="$OUT/bundle-harbour.json" RRD_PROJECT=fleet RRD_ACTOR=admin bundle exec rake reporter_dashboards:import:run
step 14-import-no-file      bundle exec rake reporter_dashboards:import:plan
step 15-import-bad-project  RRD_FILE="$OUT/bundle-harbour.json" RRD_PROJECT=nosuch bundle exec rake reporter_dashboards:import:plan
(cd "$REDMINE" && bundle exec rails runner '
  puts RedmineReporterDashboards::Template.order(:id)
         .map { |t| [t.id, t.name, t.project&.identifier || "(global)", "visibility=#{t.visibility}", t.author.login].join(" | ") }
' > "$OUT/rake/16-templates-after-import.txt" 2>&1)

# 3. Schedules and housekeeping.
step 17-schedules-status    bundle exec rake reporter_dashboards:schedules:status
step 18-lint-templates      bundle exec rake reporter_dashboards:lint_templates
echo "outputs in $OUT/rake"
