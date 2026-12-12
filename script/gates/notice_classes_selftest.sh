#!/usr/bin/env bash
set -uo pipefail

# The negative test for `notice_classes.sh`. A gate nobody has watched fail is not yet a gate:
# every arm below plants the violation the gate exists to catch, or the construct it must NOT
# flag, and asserts the outcome. It works on a COPY of the tree under a temporary root, so it
# never touches the working tree (HANDOVER section 1: a harness that mutates the real tree
# eventually leaves a mutation in it).

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/script/gates"
cp -r "$ROOT/app" "$ROOT/lib" "$TMP/"
cp "$ROOT/script/gates/notice_classes.sh" "$ROOT/script/gates/notice_classes.rb" \
   "$ROOT/script/gates/notice_classes.allowlist" "$TMP/script/gates/"

PROBE="$TMP/app/views/rrd_selftest_probe.html.erb"
PROBE_RB="$TMP/app/helpers/rrd_selftest_probe_helper.rb"
ALLOW="$TMP/script/gates/notice_classes.allowlist"
ALLOW_ORIG="$(cat "$ALLOW")"
failures=0

# Runs the gate on the temporary tree and compares the exit status. The status is captured on
# its OWN line, so it is the gate's and not a pipeline's.
expect() {
  local label="$1" want="$2" out rc
  out="$(cd "$TMP" && "${@:3}" bash script/gates/notice_classes.sh 2>&1)"
  rc=$?
  if [ "$rc" -eq "$want" ]; then
    echo "  ok   $label (rc=$rc)"
  else
    echo "  FAIL $label: expected rc=$want, got rc=$rc" >&2
    echo "$out" | sed 's/^/       /' >&2
    failures=$((failures + 1))
  fi
  rm -f "$PROBE" "$PROBE_RB"
  printf '%s\n' "$ALLOW_ORIG" > "$ALLOW"
}

echo "notice_classes_selftest:"

# 0. THE CLEAN TREE PASSES. Without this arm every other arm could be passing because the gate
#    always fails.
expect "a clean tree passes" 0 env

# 1. The violation: an explanation in a yellow "no data" box.
printf '<p class="nodata">Some explanation.</p>\n' > "$PROBE"
expect "p.nodata with prose fails" 1 env

# 2. The one allowed use of nodata.
printf '<p class="nodata"><%%= l(:label_no_data) %%></p>\n' > "$PROBE"
expect "p.nodata for label_no_data passes" 0 env

# 3. The same, split over lines the way the views write it.
printf '<p class="nodata">\n  <%%= l(:label_no_data) %%>\n</p>\n' > "$PROBE"
expect "a multi-line p.nodata for label_no_data passes" 0 env

# 4. A warning nobody decided on.
printf '<p class="warning">Heads up.</p>\n' > "$PROBE"
expect "an unlisted p.warning fails" 1 env

# 5. The Ruby spelling: a helper building the same thing.
printf "module P\n  def probe\n    content_tag('p', 'x', class: 'nodata')\n  end\nend\n" > "$PROBE_RB"
expect "class: 'nodata' in a helper fails" 1 env

# 5b. The other Ruby spellings, and an interpolation-led line that is not a comment.
printf "module P\n  def probe\n    content_tag(:p, 'x', :class => 'nodata')\n  end\nend\n" > "$PROBE_RB"
expect "a hash-rocket :class => 'nodata' fails" 1 env
printf "module P\n  def probe\n    content_tag(:p, 'x', 'class' => 'warning')\n  end\nend\n" > "$PROBE_RB"
expect "a string-key 'class' => 'warning' fails" 1 env
printf "module P\n  def probe\n    content_tag(:p, 'x', class: %%w[icon warning])\n  end\nend\n" > "$PROBE_RB"
expect "class: %%w[... warning] fails" 1 env
printf 'x = <<~H\n  #{content_tag(:p, "x", class: "warning")}\nH\n' > "$PROBE_RB"
expect "an interpolation-led line is not a comment" 1 env
printf '<p class="nodata">Prose about something else</p>\n<%%= l(:label_no_data) %%>\n' > "$PROBE"
expect "a label_no_data after the element does not excuse its prose" 1 env

# 6. Prose is not code, and this repository's comment density makes that the common case.
printf '<%%# the old markup was <p class="nodata">x</p> and\n    <div class="warning">y</div>, both gone %%>\n<em class="info">fine</em>\n' > "$PROBE"
expect "an ERB comment naming the classes passes" 0 env

# 7. A different token is not the notice class.
printf '<span class="icon icon-warning">x</span><p class="nodata-x warning-y">z</p>\n' > "$PROBE"
expect "icon-warning and look-alike tokens pass" 0 env

# 8. The count is exact: a second warning in an allowlisted file is a second decision.
printf '\n<p class="warning">another</p>\n' >> "$TMP/app/views/reporter_dashboards/schedules/_list.html.erb"
expect "a second warning in an allowlisted file fails" 1 env
cp "$ROOT/app/views/reporter_dashboards/schedules/_list.html.erb" "$TMP/app/views/reporter_dashboards/schedules/_list.html.erb"

# 9. A stale entry permits nothing today and would permit something tomorrow.
printf '<em class="info">clean</em>\n' > "$PROBE"
printf 'warning app/views/rrd_selftest_probe.html.erb 1 reason\n' >> "$ALLOW"
expect "an allowlist entry for a clean file fails" 1 env

# 10. A line without a reason is not a decision.
printf 'warning app/views/reporter_dashboards/mail/new.html.erb 1\n' >> "$ALLOW"
expect "an allowlist line with no reason is refused" 2 env

# 11. The transitional kind passes while allowed and fails when forbidden.
printf '<p class="nodata">x</p>\n' > "$PROBE"
printf 'pending app/views/rrd_selftest_probe.html.erb 1 reason\n' >> "$ALLOW"
expect "a pending entry tolerates the old pattern" 0 env
printf '<p class="nodata">x</p>\n<p class="warning">y</p>\n' > "$PROBE"
printf 'pending app/views/rrd_selftest_probe.html.erb 1 reason\n' >> "$ALLOW"
expect "a pending file may not get worse than its count" 1 env
printf '<p class="nodata">x</p>\n' > "$PROBE"
printf 'pending app/views/rrd_selftest_probe.html.erb 1 reason\n' >> "$ALLOW"
expect "the same pending entry fails once pending is forbidden" 1 env NOTICE_CLASSES_PENDING=forbid

# 12. A crashing reader is a failure, never a pass.
cp "$TMP/script/gates/notice_classes.rb" "$TMP/script/gates/notice_classes.rb.orig"
# Inject the crash AFTER the reader's own safety net: it is the real reader that has to turn an
# uncaught exception into 2, not a file that happens to raise.
sed -i '/^at_exit/a raise "boom"' "$TMP/script/gates/notice_classes.rb"
expect "a crashing reader exits non-zero" 2 env
mv "$TMP/script/gates/notice_classes.rb.orig" "$TMP/script/gates/notice_classes.rb"

# 13. A missing search path must not report PASS.
mv "$TMP/app" "$TMP/app-moved"
expect "a missing search path exits 2" 2 env
mv "$TMP/app-moved" "$TMP/app"

if [ "$failures" -ne 0 ]; then
  echo "notice_classes_selftest: FAIL, $failures arm(s) did not behave as specified" >&2
  exit 1
fi
echo "notice_classes_selftest: PASS, every arm behaves as specified"
