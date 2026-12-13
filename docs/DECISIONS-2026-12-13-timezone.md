# Decided by Jan, 2026-12-13: timestamps are counted in the render actor's time zone

Relayed by the coordinating session; confirmed in the build F session by the user ("go ahead")
after the ledger edit was first refused by the session classifier.

## The question and the answer

Counts bucket a timestamp (created_on, closed_on, updated_on) on the UTC day, while Redmine reads a
date filter and groups a timestamp column in the viewer's zone (`Query` timestamp columns,
`Redmine::Database.timestamp_to_date`). So a bar and its drill link could disagree for a viewer
away from UTC. Jan's answer, in his words: "Tijdzone gebruiker" (the user's time zone).

## What it licenses

Three entries in `spec/golden/kernel_exception.rb`, byte-exact hunks, `RATCHET` 9 to 12 and no
higher: `zone-aggregate` (the time series buckets `created_on` / `closed_on` through
`zoned_timestamp_sql`), `zone-period-axis` (the period dimension does the same for a timestamp
column and never for the due DATE), `zone-helpers` (`zone_identifier`,
`zone_conversion_supported?`, `zoned_timestamp_sql`). With a UTC zone the SQL is byte-identical to
before. The grant check accepts this one reference for them.

## How the zone arrives

The tags run the aggregation inside `Time.use_zone(actor.time_zone || 'UTC')` with the actor of the
`RenderContext`, never `User.current`. The kernel already derives `current_date`, `period_from` and
`beginning_of_day` from `Time.zone`. `Time.use_zone` is Rails' own block-scoped setting and restores
the previous zone in an `ensure`; it is not the per-thread state `no_thread_local.sh` forbids (a
value parked on the thread that outlives a render). Without a zone the actor reads as UTC, as
core's `column::date` does. If the database cannot convert (MySQL/MariaDB without the named-zone
tables, or `ActiveRecord.default_timezone` not UTC) the report counts in UTC and says so.
