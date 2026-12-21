# frozen_string_literal: true

# Project dashboard
get 'projects/:project_id/reporter', to: 'reporter_project_pages#show', as: 'project_reporter_page'
# Verbs match what each action does to the dashboard: update_page and move_block
# change an existing tab, remove_block deletes from it, add_block creates a widget.
# They were all POST, which meant a delete and two updates were indistinguishable
# from a create to anything reading the access log or a proxy's method rules.
patch 'projects/:project_id/reporter', to: 'reporter_project_pages#update_page'
post 'projects/:project_id/reporter/add_block', to: 'reporter_project_pages#add_block', as: 'add_reporter_project_block'
delete 'projects/:project_id/reporter/remove_block', to: 'reporter_project_pages#remove_block', as: 'remove_reporter_project_block'
patch 'projects/:project_id/reporter/move_block', to: 'reporter_project_pages#move_block', as: 'move_reporter_project_block'
get 'projects/:project_id/reporter/report_pdf', to: 'reporter_project_pages#report_pdf', as: 'report_pdf_reporter_project_page'
# UX decision 4: an unconfigured report widget's settings form, fetched on click (XHR, JS).
get 'projects/:project_id/reporter/report_settings', to: 'reporter_project_pages#report_settings', as: 'report_settings_reporter_project_page'

post 'projects/:project_id/reporter/tabs', to: 'reporter_project_tabs#create', as: 'create_reporter_project_tab'
match 'projects/:project_id/reporter/tabs/:id', to: 'reporter_project_tabs#update', via: :patch, as: 'update_reporter_project_tab'
match 'projects/:project_id/reporter/tabs/:id', to: 'reporter_project_tabs#destroy', via: :delete, as: 'delete_reporter_project_tab'
post 'projects/:project_id/reporter/tabs/:id/order', to: 'reporter_project_tabs#order', as: 'order_reporter_project_tab'

# The content of the project settings tab, fetched when the tab is opened (a remote tab).
get 'projects/:project_id/reporter/settings_tab', to: 'reporter_dashboards/settings_tab#show', as: 'project_reporter_settings_tab'

# T-23 — report templates. One controller for CRUD, preview and exchange.
#
# EVERY LINE ROUTES WITH THE `to:` STRING FORM, and that is a requirement rather than a
# style:
# `spec/permissions/permission_map_spec.rb` reads this file to check that every ROUTED
# action is permission-mapped, and it FAILS on a line it cannot parse rather than
# skipping it. A `resources` block would hide six endpoints from that check.
#
# `new` is declared before `:id` so that `templates/new` is not resolved as a template
# whose id is "new". `preview` and `import` are POST for the same reason `#run` on the
# preflight is: both execute something.
#
# `#document` IS A GET AND THAT IS DELIBERATE, though it does start a render engine. The
# preflight's POST exists because an installation-wide diagnostic that spawns a browser
# must not be fireable by a crawler; a report download is the reader's own intent, is
# what `view_reporter_dashboards_reports` authorises, and has to be a link in a page.
# `Render::BatchGuard`'s cap and deadline are what bound it.
get 'projects/:project_id/reporter/templates', to: 'reporter_dashboards/templates#index', as: 'project_reporter_templates'
get 'projects/:project_id/reporter/templates/new', to: 'reporter_dashboards/templates#new', as: 'new_project_reporter_template'
post 'projects/:project_id/reporter/templates', to: 'reporter_dashboards/templates#create'
post 'projects/:project_id/reporter/templates/preview', to: 'reporter_dashboards/templates#preview', as: 'preview_project_reporter_templates'
post 'projects/:project_id/reporter/templates/import', to: 'reporter_dashboards/templates#import', as: 'import_project_reporter_templates'
post 'projects/:project_id/reporter/templates/import/apply', to: 'reporter_dashboards/templates#import_apply', as: 'import_apply_project_reporter_templates'
# UX-06 — the template list's right-click menu and bulk changes, before the `:id` routes.
match 'projects/:project_id/reporter/templates/context_menu', to: 'reporter_dashboards/templates#context_menu', via: [:get, :post], as: 'project_reporter_templates_context_menu'
get 'projects/:project_id/reporter/templates/bulk_edit', to: 'reporter_dashboards/templates#bulk_edit', as: 'bulk_edit_project_reporter_templates'
post 'projects/:project_id/reporter/templates/bulk_update', to: 'reporter_dashboards/templates#bulk_update', as: 'bulk_update_project_reporter_templates'
delete 'projects/:project_id/reporter/templates', to: 'reporter_dashboards/templates#bulk_destroy', as: 'bulk_destroy_project_reporter_templates'
get 'projects/:project_id/reporter/templates/:id', to: 'reporter_dashboards/templates#show', as: 'project_reporter_template'
get 'projects/:project_id/reporter/templates/:id/edit', to: 'reporter_dashboards/templates#edit', as: 'edit_project_reporter_template'
# UX-09 — the history of a template's body, a diff between two versions, and a restore.
get 'projects/:project_id/reporter/templates/:id/history', to: 'reporter_dashboards/templates#history', as: 'history_project_reporter_template'
get 'projects/:project_id/reporter/templates/:id/diff', to: 'reporter_dashboards/templates#diff', as: 'diff_project_reporter_template'
post 'projects/:project_id/reporter/templates/:id/restore', to: 'reporter_dashboards/templates#restore', as: 'restore_project_reporter_template'
post 'projects/:project_id/reporter/templates/:id/trust', to: 'reporter_dashboards/templates#trust', as: 'trust_project_reporter_template'
post 'projects/:project_id/reporter/templates/:id/revoke_trust', to: 'reporter_dashboards/templates#revoke_trust', as: 'revoke_trust_project_reporter_template'
patch 'projects/:project_id/reporter/templates/:id', to: 'reporter_dashboards/templates#update'
delete 'projects/:project_id/reporter/templates/:id', to: 'reporter_dashboards/templates#destroy'
get 'projects/:project_id/reporter/templates/:id/document', to: 'reporter_dashboards/templates#document', as: 'document_project_reporter_template'
get 'projects/:project_id/reporter/templates/:id/export', to: 'reporter_dashboards/templates#export', as: 'export_project_reporter_template'
# BOTH VERBS, AND THE SECOND ONE IS NOT DECORATION. The editor's Preview button lives on
# the SAME form as Save, so it can carry the author's unsaved content — and that form is a
# PATCH, which Rails implements as a POST with a hidden `_method=patch` field. A submit
# button's `formmethod="post"` changes the HTTP verb but not the form body, so
# `Rack::MethodOverride` (in Rails' default stack) reads the hidden field and rewrites the
# request to PATCH before routing. With only the POST route declared, every press of
# Preview on a saved template was a 404 — for every user, always. Found by the independent
# review of T-23; `test/integration/reporter_dashboards_preview_flow_test.rb` submits the
# form the way a browser does, because a controller test that calls `post :preview`
# directly cannot see this at all.
match 'projects/:project_id/reporter/templates/:id/preview', to: 'reporter_dashboards/templates#preview', via: [:post, :patch], as: 'preview_project_reporter_template'

# T-14 — the render preflight, admin only (the controller requires it per action).
# GET shows the page and runs NOTHING; POST is what starts a browser. A GET with an
# engine launch behind it is a GET a crawler or a prefetching proxy can fire.
get 'admin/reporter_dashboards/preflight', to: 'reporter_preflight#show', as: 'reporter_preflight'
post 'admin/reporter_dashboards/preflight', to: 'reporter_preflight#run', as: 'run_reporter_preflight'

# Build G — Administration -> Reports, the plugin across every project, admin only (the
# controller requires it per action). The overview is the one GET that lists; every route
# that changes something is POST, PATCH or DELETE. Global templates only: a project
# template is edited on its project's page, so there is no second edit form for it here.
# The two `preview` routes are declared before `templates/:id` so that a PATCH to
# `templates/preview` is not read as an update of a template whose id is "preview".
get 'admin/reporter_dashboards', to: 'reporter_dashboards/admin_overview#index', as: 'reporter_dashboards_admin'
# UX-06 — the same menu and bulk changes on Administration -> Reports.
match 'admin/reporter_dashboards/templates/context_menu', to: 'reporter_dashboards/admin_overview#templates_context_menu', via: [:get, :post], as: 'reporter_admin_templates_context_menu'
get 'admin/reporter_dashboards/templates/bulk_edit', to: 'reporter_dashboards/admin_overview#templates_bulk_edit', as: 'templates_bulk_edit_reporter_dashboards_admin'
post 'admin/reporter_dashboards/templates/bulk_update', to: 'reporter_dashboards/admin_overview#templates_bulk_update', as: 'templates_bulk_update_reporter_dashboards_admin'
delete 'admin/reporter_dashboards/templates', to: 'reporter_dashboards/admin_overview#templates_bulk_destroy', as: 'templates_bulk_destroy_reporter_dashboards_admin'
get 'admin/reporter_dashboards/templates/new', to: 'reporter_dashboards/admin_overview#new_template', as: 'new_reporter_dashboards_admin_template'
post 'admin/reporter_dashboards/templates', to: 'reporter_dashboards/admin_overview#create_template', as: 'reporter_dashboards_admin_templates'
post 'admin/reporter_dashboards/templates/preview', to: 'reporter_dashboards/admin_overview#preview_template', as: 'preview_reporter_dashboards_admin_templates'
match 'admin/reporter_dashboards/templates/:id/preview', to: 'reporter_dashboards/admin_overview#preview_template', via: [:post, :patch], as: 'preview_reporter_dashboards_admin_template'
get 'admin/reporter_dashboards/templates/:id/edit', to: 'reporter_dashboards/admin_overview#edit_template', as: 'edit_reporter_dashboards_admin_template'
get 'admin/reporter_dashboards/templates/:id/history', to: 'reporter_dashboards/admin_overview#template_history', as: 'template_history_reporter_dashboards_admin'
get 'admin/reporter_dashboards/templates/:id/diff', to: 'reporter_dashboards/admin_overview#template_diff', as: 'template_diff_reporter_dashboards_admin'
post 'admin/reporter_dashboards/templates/:id/restore', to: 'reporter_dashboards/admin_overview#template_restore', as: 'template_restore_reporter_dashboards_admin'
post 'admin/reporter_dashboards/templates/:id/trust', to: 'reporter_dashboards/admin_overview#trust_template', as: 'trust_template_reporter_dashboards_admin'
post 'admin/reporter_dashboards/templates/:id/revoke_trust', to: 'reporter_dashboards/admin_overview#revoke_template_trust', as: 'revoke_template_trust_reporter_dashboards_admin'
patch 'admin/reporter_dashboards/templates/:id', to: 'reporter_dashboards/admin_overview#update_template', as: 'reporter_dashboards_admin_template'
patch 'admin/reporter_dashboards/schedules/:id', to: 'reporter_dashboards/admin_overview#update_schedule', as: 'reporter_dashboards_admin_schedule'
delete 'admin/reporter_dashboards/schedules/:id', to: 'reporter_dashboards/admin_overview#destroy_schedule'
post 'admin/reporter_dashboards/share_links/:id/revoke', to: 'reporter_dashboards/admin_overview#revoke_share_link', as: 'revoke_reporter_dashboards_admin_share_link'

# SQL aggregation statistics JSON endpoint — no format default; the controller
# always renders JSON via render json: so no .json suffix needed, and omitting
# the default keeps params[:format] nil so Redmine's session auth is not bypassed.
get 'sql/stats/monthly_flow', to: 'sql_stats#monthly_flow', as: :sql_stats_monthly_flow

# T-25 — schedules. Same shape as the template routes above, and written the same way for
# the same reason: `spec/permissions/permission_map_spec.rb` READS these lines to check
# that every registered action is reachable, and it cannot parse a form it does not know.
#
# Do not spell the controller-and-action pair inside a comment on this file either — the
# reader matches the literal and reports a route to a controller that does not exist. T-23
# lost a few minutes to exactly that, twice.
#
# `test_send` is POST and nothing else. It puts mail on the wire, so it must not be
# reachable by following a link, by a prefetcher, or by an <img src>.
get 'projects/:project_id/reporter/schedules', to: 'reporter_dashboards/schedules#index', as: 'project_reporter_schedules'
get 'projects/:project_id/reporter/schedules/new', to: 'reporter_dashboards/schedules#new', as: 'new_project_reporter_schedule'
post 'projects/:project_id/reporter/schedules', to: 'reporter_dashboards/schedules#create'
get 'projects/:project_id/reporter/schedules/:id', to: 'reporter_dashboards/schedules#show', as: 'project_reporter_schedule'
get 'projects/:project_id/reporter/schedules/:id/edit', to: 'reporter_dashboards/schedules#edit', as: 'edit_project_reporter_schedule'
patch 'projects/:project_id/reporter/schedules/:id', to: 'reporter_dashboards/schedules#update'
delete 'projects/:project_id/reporter/schedules/:id', to: 'reporter_dashboards/schedules#destroy'
post 'projects/:project_id/reporter/schedules/:id/test_send', to: 'reporter_dashboards/schedules#test_send', as: 'test_send_project_reporter_schedule'

# T-32 — ad-hoc report mail. Written in the same `to:` string form as everything above,
# for the same reason: `spec/permissions/permission_map_spec.rb` READS these lines and
# fails on one it cannot parse rather than skipping it.
#
# `#create` is POST and nothing else. It puts mail on the wire, so it must not be
# reachable by following a link, by a prefetcher or by an `<img src>` — the same rule
# `#test_send` above and the preflight's `#run` follow. The compose form is the GET, and
# it sends nothing.
#
# It is called `create` because it does create something: the `MailSend` audit row. That
# the mail is the visible half and the row is the durable one is exactly §7b.5's point.
get 'projects/:project_id/reporter/mail', to: 'reporter_dashboards/mail#index', as: 'project_reporter_mail_sends'
get 'projects/:project_id/reporter/mail/new', to: 'reporter_dashboards/mail#new', as: 'new_project_reporter_mail'
post 'projects/:project_id/reporter/mail', to: 'reporter_dashboards/mail#create'

# T-28 — THE SHARE LINK, AND IT IS THE ONE ROUTE IN THIS FILE OUTSIDE A PROJECT.
#
# `/reporter/s/:token` carries no project id, and that is the requirement rather than a
# shortening: §7b.6's public link is opened by somebody who has no account, no membership
# and no reason to know which project a report came from — a project segment would be an
# identifier disclosed to a stranger for no gain, and `Project#identifier` is exactly the
# kind of thing an organisation does not necessarily want in a forwarded URL.
#
# GET, and only GET. Serving a snapshot reads bytes and writes an audit row; a crawler or a
# prefetching proxy following the link consumes a `max_uses` slot, which is a real cost, and
# it is the cost the link's own controls exist to bound. Making it a POST would break the
# one thing a share link has to be — a URL somebody can open.
#
# CONSTRAINED TO THE TOKEN'S OWN ALPHABET. `SecureRandom.urlsafe_base64` produces
# `[A-Za-z0-9_-]` and nothing else, so anything with a dot, a slash or a percent in it is
# not a token this plugin ever minted and 404s in the router rather than reaching a digest
# lookup.
get 'reporter/s/:token', to: 'reporter_dashboards/shares#show', as: 'reporter_share', constraints: { token: /[A-Za-z0-9_-]+/ }
# The same document without the token in its address: the token URL redeems the token and
# redirects here, so no page is ever rendered at an address that carries it. Without an id,
# or for a link this browser has not redeemed, it refuses as for an unknown token.
get 'reporter/shared(/:id)', to: 'reporter_dashboards/shares#show', as: 'reporter_shared', constraints: { id: /\d+/ }

# T-28 increment 3 — the OWNER'S side of a share link: see what you have shared, and take
# it back. Nested under the template because a link is always about one report, and every
# action here is project-scoped and permission-checked — unlike `reporter/s/:token` above,
# which is the public endpoint and is guarded by the token itself.
#
# `revoke` is POST and `revoke_all` is DELETE, and neither is a GET: both change what the
# outside world can reach, so neither may be fireable by following a link, by a prefetching
# proxy or by an <img src>. They differ in verb because they differ in scope — one link
# versus every link this actor may revoke — and a reader of an access log should be able to
# tell those apart without opening the parameters.
get 'projects/:project_id/reporter/templates/:template_id/shares', to: 'reporter_dashboards/share_links#index', as: 'project_reporter_template_share_links'
get 'projects/:project_id/reporter/templates/:template_id/shares/new', to: 'reporter_dashboards/share_links#new', as: 'new_project_reporter_template_share_link'
post 'projects/:project_id/reporter/templates/:template_id/shares', to: 'reporter_dashboards/share_links#create'
post 'projects/:project_id/reporter/templates/:template_id/shares/:id/revoke', to: 'reporter_dashboards/share_links#revoke', as: 'revoke_project_reporter_template_share_link'
delete 'projects/:project_id/reporter/templates/:template_id/shares', to: 'reporter_dashboards/share_links#revoke_all', as: 'revoke_all_project_reporter_template_share_links'

# UX decision 2c — Redmine's own Noto Sans for the sandboxed report frame. Public, GET only,
# a fixed list of four files (`ReporterDashboards::FontsController::FILES`), never a
# redirect. The frame's CSP names this directory and nothing else in `font-src`
# (`RedmineReporterDashboards::ReportFrame::FONT_PATH` is the same string; a test holds the
# two together). `format: false` so `.woff2` stays part of the file name instead of being
# read as a response format; the constraint lets the dot through and stops at a slash.
get 'reporter_dashboards/fonts/:file', to: 'reporter_dashboards/fonts#show', as: 'reporter_dashboards_font', format: false, constraints: { file: /[^\/]+/ }

# Jan, 2026-12-21: the settings form of a report block on My page, fetched on click (XHR, JS),
# as `report_settings` above does for a project dashboard. Core's My page has no route for it,
# and there is no project to hang it under. The user is the session's; no parameter names one.
get 'reporter_dashboards/my_page/report_settings', to: 'reporter_dashboards/my_page#report_settings', as: 'reporter_dashboards_my_page_report_settings'

# Build H1 (Jan, 2026-12-14) — per-user state of one report block, JSON, for the PARENT page
# to call on a report frame's behalf (`{ rrdState: … }` in `redmine_reporter_dashboards.js`).
#
# OUTSIDE A PROJECT because a my-page block has none; a project block names its tab, and the
# controller derives the project from the tab (`UserStateScope`). The block and the tab are
# query parameters, never a scope string: the server decides the scope.
#
# `format: false` ON EVERY LINE keeps a `.json` suffix out of the path. It is NOT what keeps
# API keys out: `?format=json` still sets the format. That is the controller's missing
# `accept_api_auth` (see `UserStatesController`). The key is a parameter, not a path
# segment, because a key may contain a dot.
get 'reporter_dashboards/user_state', to: 'reporter_dashboards/user_states#index', as: 'reporter_dashboards_user_state', format: false
delete 'reporter_dashboards/user_state', to: 'reporter_dashboards/user_states#reset', format: false
get 'reporter_dashboards/user_state/value', to: 'reporter_dashboards/user_states#show', as: 'reporter_dashboards_user_state_value', format: false
put 'reporter_dashboards/user_state/value', to: 'reporter_dashboards/user_states#update', format: false
delete 'reporter_dashboards/user_state/value', to: 'reporter_dashboards/user_states#destroy', format: false
