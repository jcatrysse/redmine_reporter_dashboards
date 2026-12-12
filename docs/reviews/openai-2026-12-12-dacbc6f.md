# OpenAI review dacbc6f

Model `gpt-6.1-sol`, range `138969b..dacbc6f`, run by the coordinator session. Three findings
relayed to the escape-by-default session on 2026-12-12. The principle for all three: when a
decision depends on characters that span a piece boundary, carry the state across or fail
closed.

- **Major: `lib/redmine_reporter_dashboards/liquid/output_policy.rb:193-201`.** URL validation
  did not decode the template text after the value. `existing` is entity-decoded, but
  `value_rest(html, suffix)` was appended undecoded before the scheme check. Example:
  `<a href="{{ prefix }}&#x73;cript:alert(1)">Open</a>` with prefix `java` was accepted as
  relative, and the browser decodes it to `javascript:alert(1)`.

  Resolution: fixed. Confirmed on dacbc6f, which rendered
  `<a href="java&#x73;cript:alert(1)">Open</a>`.
  - The text after the value is decoded as the browser decodes it before the address is judged
    (`OutputPolicy.decoded_rest`).
  - An `&` the decoder cannot read the way a browser does means refusal, not a guess: `&#x73`
    without `;`, `&Tab;`, or an entity cut by the next output.
  - The value itself is always printed fully escaped, so it cannot end in an open entity.
  - An entity left open by the text before the value already refuses (`value_uncertain?`).
  - The same decoding is used for `<meta>` refresh `content`.
  - Examples in `spec_liquid/output_policy_spec.rb` ("OpenAI cross-review on dacbc6f",
    finding 1). One asserts that the decoded DOM attribute cannot start with `javascript:`.
    All are red on dacbc6f, except the guard that an escaped query string stays accepted.

- **Major: `lib/redmine_reporter_dashboards/liquid/html_context.rb:282-286`.** Comment
  terminators split across resolver pieces were missed. With empty `""` and payload
  `alert(1)`, the template is `<!-- --{{ empty }}><script>{{ payload }}</script>`. The browser
  closes the comment, but the tokenizer stayed in comment state and treated the payload as
  text. HTML escaping left `alert(1)` intact, so it ran.

  Resolution: fixed. Confirmed on dacbc6f, which rendered `<!-- --><script>alert(1)</script>`.
  - `HtmlContext#feed` now carries the end of a piece that may begin a construct the reading
    recognises by looking ahead. It is read with the next piece. The constructs are:
    - `-`, `--` and `--!` in a comment;
    - a prefix of `<![CDATA[` or `<!--` after `<!`;
    - a prefix of `]]>` in CDATA;
    - a prefix of the element's end tag, or all of `</script` without its deciding character,
      in raw text.
  - A value decided while something is carried is refused (`pending?`).
  - That replaces the earlier taint on `</script` at the end of a piece: the end tag is now read
    across the piece instead of stopping every later value.
  - Examples cover a split by an empty output, by a capture, `</scr{{ e }}ipt>` and
    `<!{{ e }}--`. All are red on dacbc6f, except the `<!` split, which held there and is kept
    as a guard.

- **Major: `lib/redmine_reporter_dashboards/liquid/html_context.rb:505-508`.** The JS lexer lost
  a trailing escape across feeds. In string state, a backslash at the end of a piece advanced
  two characters, so the next feed read an escaped quote as closing. With payload
  `;alert(1)//`, the template is
  `<script>var s="\{{ empty }}"; var t={{ payload | json }};</script>`. It resolved to
  `var s="\"; var t=";alert(1)//";`, which executes.

  Resolution: fixed. Confirmed on dacbc6f, which rendered exactly that script.
  - `JsLexer#needs_next?` holds a character whose meaning the next piece decides:
    - a `\` at the end of a piece in a string, regex or regex character class;
    - a `*` at the end of a piece in a block comment;
    - as before, a lone `/` or a beginning of `<!--` in code.
  - While something is held, the state is `:unknown` and a value there is refused.
  - The example now renders `var s="\"; var t=;`: the payload is refused, because it lands inside
    the string.
  - Examples for a string, a regex and a block comment closed across a piece. All are red on
    dacbc6f.
