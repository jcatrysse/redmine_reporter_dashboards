# Build H2: several saved queries per dashboard block (GUI checkpoint)

Synthetic data only (`seed.rb`), Redmine 7.0-stable, production mode, 1440 wide at
deviceScaleFactor 2 (`capture.mjs`).

| File | What it shows |
|---|---|
| `01-template-form-collapsed.png` | Template form; "Extra lists (advanced) (2)" is a closed core collapsible fieldset. |
| `02-template-form-expanded.png` | Same form opened: five fixed name/label rows, two filled (`lessons`, `risks`). The preview pickers sit next to the Preview button. |
| `03-my-page-settings-without-lists.png` | My page block settings with a template that declares no lists: identical to today. |
| `04-my-page-settings-with-lists.png` | Same form after choosing the template with two lists: an "Extra lists" fieldset with one picker per list, labelled with the author's labels. |
| `05-project-block-settings.png` | Project dashboard report block, Options opened on a configured block: the stored choices preselected, extra pickers under the normal ones. |
| `06-block-two-lists.png` | Rendered My page block: two lists from two saved queries, plus `sql_aggregate query_slot: risks`. |
| `07-block-list-not-configured.png` | Same template, second list not chosen: warning "Choose a query for 'Open risks' in this block's settings.", the list renders empty (0). |
| `08-editor-preview-pickers.png` | Editor preview with per-list pickers; the unset list is named in the degradation panel. |

Reproduce:

```bash
./.codex/start_server.sh
(cd redmine && RAILS_ENV=production bundle exec rails runner \
   ../docs/template-support-2026-12/h2-block-queries/seed.rb)
node docs/template-support-2026-12/h2-block-queries/capture.mjs
```
