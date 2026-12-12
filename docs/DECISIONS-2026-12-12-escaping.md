# Decided by Jan, 2026-12-12: escape-by-default, open points from round 2

Relayed by the coordinating session after the escape-by-default build reported round 2
(HEAD `dacbc6f`). Recorded here so that a later session finds the reason before it changes the
behaviour.

## 1. `tel:`, `sms:`, `ftp:` stay refused

A value printed into an address attribute must be `http`, `https`, `mailto` or relative;
anything else becomes `#` (`OutputPolicy::SAFE_SCHEMES`). `href="tel:{{ phone }}"` gives
`tel:#`. Revisit only if a real template needs one of these schemes. The authoring guide says
to print a phone number as text.

## 2. `| json` of a capture keeps the captured text

`| json` and `| js` of a `{% capture %}` carry the text as Liquid held it before
escape-by-default (review decision B3), not the resolved HTML. A `javascript:` address inside
a capture prints as `#` but stays as typed in the JSON. Only a page script that inserts that
JSON as HTML (`innerHTML`) is exposed, and that is the author's own HTML insertion. Documented
in `docs/template-authoring.md` (Escaping).

## 3. A string from data in script code position stays refused

Including the classic `[{{ x | join: "," }}]`, which a production template set uses in about
ten templates; they are rewritten to `{{ x | json }}`. No exception, no switch. Made friendly
instead:

- the lint rule `script.unfiltered_interpolation` says what happens and what to write, with a
  specific hint for `| join`;
- the render notice `output_refused_script` names the line and the expression and says to use
  `| json`;
- the migration survey and plan report list those templates for rewriting, with the same
  hint;
- the authoring guide has a before/after.

## 4. The link table row for `href="javascript:…"` is corrected

It said "runs your script in the report". Measured in Chromium 158
(`docs/security-2026-12/escape-by-default/README.md`): inside the report's
`sandbox="allow-scripts"` frame, a clicked `javascript:` address does not run, with or without
the frame's CSP. The row now says that, names the browser and version, and says other browsers
were not measured.

## 5. An image that cannot be resolved no longer fails the whole report

Coordinator decision (class A) on the S5 measurement: a remote or relative image in a
description printed through `| wiki` failed the whole PDF render with `asset_unresolved`.
An unresolvable IMAGE is now dropped and named as a degradation on every engine path;
scripts and stylesheets keep failing hard.
