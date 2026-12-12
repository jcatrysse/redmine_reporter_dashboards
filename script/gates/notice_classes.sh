#!/usr/bin/env bash
set -euo pipefail

# Gate — the notice rule (curator decision 2026-12-12, docs/ux-review-2026-11/DECISIONS.md §3).
#
#   p.nodata    only for l(:label_no_data)
#   p.warning   what the reader must know or act on (each one on the allowlist, with a reason)
#   em.info     everything else
#
# The rule, the allowlist format and the reasons are in `notice_classes.rb`. It is Ruby because
# the check strips multi-line ERB comments first, which grep cannot do. This wrapper exists for
# one reason, the same as `erb_comment_integrity.sh`'s: a reader that fails to LOAD prints
# nothing and exits non-zero, and a wrapper that read that as "no findings" would report OK
# about a check that never ran. The status is three-valued and 2 is a hard failure.
#
#   NOTICE_CLASSES_PENDING=forbid   the final check: no transitional `pending` entries left.
#
# Its negative test: ./script/gates/notice_classes_selftest.sh

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
READER="$ROOT/script/gates/notice_classes.rb"

cd "$ROOT"

if ! command -v ruby >/dev/null 2>&1; then
  echo "ERROR: no ruby on PATH; this gate must not report a result it did not compute." >&2
  exit 2
fi
if [ ! -f "$READER" ]; then
  echo "ERROR: $READER is missing; nothing was checked." >&2
  exit 2
fi

set +e
ruby "$READER" "$ROOT" app lib
STATUS=$?
set -e

case "$STATUS" in
  0) exit 0 ;;
  1) echo "notice_classes: FAIL" >&2; exit 1 ;;
  *) echo "notice_classes: the reader could not run (status $STATUS); this is a failure, not a pass." >&2; exit 2 ;;
esac
