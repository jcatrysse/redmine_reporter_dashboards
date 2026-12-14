# frozen_string_literal: true

# Synthetic data for build H3's evidence (Redmine's issue context menu on a right-click in a
# report). Run AFTER .codex/start_server.sh and docs/ux-review-2026-11/mockup/seed.rb:
#
#   (cd redmine && RAILS_ENV=production bundle exec rails runner \
#      ../docs/template-support-2026-12/h3-context-menu/seed-context-menu.rb)
#
# Adds one template ("Context menu demo": a list of issues, selectable rows, a right-click that
# posts `rrdContextMenu`, and its own fallback menu for when the page answers `shown: false`),
# a dashboard tab "Context menu" on e2e-project, and a my-page block for `manager` and `viewer`.
# Found by name first, so a second run adds nothing. All data is the UX review's synthetic data.
Template = RedmineReporterDashboards::Template

manager = User.find_by!(login: 'manager')
viewer  = User.find_by!(login: 'viewer')
project = Project.find_by!(identifier: 'e2e-project')
User.current = User.find_by!(login: 'admin')

open_q = IssueQuery.find_by!(project_id: project.id, name: 'UX open issues')

body = <<~'LIQUID'
  <style>
    .demo-list { width: 100%; border-collapse: collapse; }
    .demo-list th, .demo-list td { text-align: left; padding: 4px 8px; border-bottom: 1px solid #ddd; }
    .demo-list tr[data-issue-id] { cursor: default; user-select: none; }
    .demo-list tr.selected { background: #d9e8fb; }
    #demo-note { margin: 8px 0 0; color: #555; font-size: 12px; }
    #demo-fallback { display: none; position: fixed; background: #fff; border: 1px solid #aaa;
      box-shadow: 0 2px 8px rgba(0,0,0,.25); padding: 6px 0; font-size: 13px; z-index: 5; }
    #demo-fallback div { padding: 4px 16px; }
  </style>
  <h2>Open work</h2>
  <table class="demo-list" id="demo-list" style="width:100%">
    <thead><tr><th>#</th><th>Subject</th><th>Status</th><th>Assignee</th></tr></thead>
    <tbody>
    {% for issue in issues limit: 12 %}
      <tr data-issue-id="{{ issue.id }}">
        <td>{{ issue.id }}</td><td>{{ issue.subject }}</td><td>{{ issue.status }}</td>
        <td>{{ issue.assignee }}</td>
      </tr>
    {% endfor %}
    </tbody>
  </table>
  <p id="demo-note">Click a row to select it, Ctrl-click to add one, right-click for Redmine's own menu.</p>
  <div id="demo-fallback"><div>Report menu: copy ids</div><div>Report menu: open in Redmine</div></div>
  <script>
    (function () {
      var rows = Array.prototype.slice.call(document.querySelectorAll('tr[data-issue-id]'));
      var fallback = document.getElementById('demo-fallback');
      var note = document.getElementById('demo-note');
      var pending = null;

      function selectedIds() {
        return rows.filter(function (r) { return r.classList.contains('selected'); })
                   .map(function (r) { return Number(r.getAttribute('data-issue-id')); });
      }
      function hideFallback() { fallback.style.display = 'none'; }

      document.addEventListener('click', function (event) {
        window.parent.postMessage({ rrdContextMenuHide: true }, '*');
        hideFallback();
        var row = event.target.closest('tr[data-issue-id]');
        if (!row) { return; }
        if (!(event.ctrlKey || event.metaKey)) {
          rows.forEach(function (r) { r.classList.remove('selected'); });
        }
        row.classList.toggle('selected');
      });

      document.addEventListener('contextmenu', function (event) {
        var row = event.target.closest('tr[data-issue-id]');
        if (!row) { return; }
        event.preventDefault();
        if (!row.classList.contains('selected')) {
          rows.forEach(function (r) { r.classList.remove('selected'); });
          row.classList.add('selected');
        }
        pending = { x: event.clientX, y: event.clientY };
        window.parent.postMessage({ rrdContextMenu: { ids: selectedIds(), x: event.clientX, y: event.clientY } }, '*');
        // No answer (the page has no menu to show, or an older page): fall back after a moment.
        window.setTimeout(function () { if (pending) { showFallback(); } }, 1500);
      });

      function showFallback() {
        if (!pending) { return; }
        fallback.style.left = pending.x + 'px';
        fallback.style.top = pending.y + 'px';
        fallback.style.display = 'block';
        note.textContent = 'Redmine\'s menu is not available here: this is the report\'s own menu.';
        pending = null;
      }

      window.addEventListener('message', function (event) {
        var result = event.data && event.data.rrdContextMenuResult;
        if (!result) { return; }
        var wasPending = pending;
        pending = null;
        if (result.shown === false && wasPending) {
          pending = wasPending;
          showFallback();
        }
      });
    }());
  </script>
LIQUID

template = Template.find_by(name: 'Context menu demo') ||
           Template.create!(name: 'Context menu demo', project: project, author: manager, content: body,
                            description: 'A selectable issue list that asks the page for Redmine\'s own context menu',
                            source: 'issues', output: 'combined',
                            visibility: Template::VISIBILITY_PUBLIC)
template.update!(content: body) unless template.content == body

tab = ReporterProjectTab.find_by(project_id: project.id, title: 'Context menu')
unless tab
  tab = ReporterProjectTab.new(project: project, title: 'Context menu')
  tab.layout = [%w[report_by_issues]]
  tab.settings = { 'report_by_issues' => { report_template_id: template.id, query_id: open_q.id } }
  tab.save!
end

# Status transitions for the manager's role, so core's menu offers "Status" (a fresh Redmine
# has none for a custom role). The viewer keeps none: that is the reduced menu of shot 4.
role = Role.find_by!(name: 'E2E full')
statuses = IssueStatus.sorted.to_a
Tracker.all.each do |tracker|
  statuses.each do |from|
    statuses.each do |to|
      next if from == to
      WorkflowTransition.find_or_create_by!(role_id: role.id, tracker_id: tracker.id,
                                            old_status_id: from.id, new_status_id: to.id)
    end
  end
end

[manager, viewer].each do |user|
  pref = user.pref
  pref.my_page_layout = { 'top' => [], 'left' => ['report_by_issues'], 'right' => [] }
  pref.my_page_settings = { 'report_by_issues' => { 'report_template_id' => template.id.to_s,
                                                    'query_id' => open_q.id.to_s } }
  pref.save!
end

puts "H3 seed: template #{template.id}, tab #{tab.id}, query #{open_q.id}"
