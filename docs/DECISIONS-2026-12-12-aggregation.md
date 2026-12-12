# Decided by Jan, 2026-12-12: seven additions to the aggregation kernel

Relayed by the coordinating session of the template-capability builds, and confirmed in this
session by the user allowing the ledger edit.

## The question and the answer

After a review of 36 real report templates, build C needs quarter periods, a due-date period,
an open/closed dimension and an "on time" split. The coordinator asked Jan (translated from
Dutch): "Quarter, due-date period, open/closed and 'on time' need 7 small additions in the
aggregation kernel. That kernel is protected: it must stay identical to the 5.1 version except
for recorded exceptions with your consent (now 2). The additions are only new options; existing
counts do not change, and the test corpus proves it. Is it allowed?"

Jan's answer: "Toestaan, 7 uitzonderingen" (Allow, 7 exceptions). Option text: "I record your
decision of today. Each addition goes with its reason into the exception list (counter 2 to 9).
The protection keeps working: any other change still shows up."

## What it licenses

Exactly seven entries in `spec/golden/kernel_exception.rb`, each a byte-exact hunk against the
v0.5.0 blob with its own reason, and `RATCHET` 2 to 9 and no higher: `quarter-config`,
`due-columns`, `dimension-hook`, `quarter-labels`, `quarter-sql`, `quarter-range`, `due-window`.
The grant check accepts this one reference (`docs/DECISIONS-2026-12-12-aggregation.md`) and no
other new one. The dimensions themselves live outside the kernel
(`lib/redmine_reporter_dashboards/aggregation/template_dimensions.rb`).
