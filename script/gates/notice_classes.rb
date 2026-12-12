# frozen_string_literal: true

# The reader behind `notice_classes.sh`. Exit 0 = clean, 1 = findings, 2 = the reader could not
# do its job (the wrapper reports 2 as a failure, never as "no findings").
#
# THE RULE (curator decision 2026-12-12, one rule plugin-wide, the same as core's):
#
#   p.nodata    only for `l(:label_no_data)`: "there is nothing to show".
#   p.warning   for what the reader must know or act on, and nothing else.
#   em.info     everything else (grey). Help, scope lines, "not set up yet", hints.
#
# The yellow box is loud on Redmine 7 (`--oc-yellow-1` background), so using it for an
# explanation teaches readers to ignore it, and then the one warning that matters is read as
# decoration. Core uses it sparingly; this plugin used it for explanations and for "nothing
# found".
#
# WHAT IT READS. Every `app/**/*.erb` and `app/**/*.rb`, minus comments, for a `class` attribute
# or keyword argument whose value has the token `nodata` or `warning` (`icon-warning` is a
# different token and is not matched). ERB comments (`<%# ... %>`, which may span lines) and
# full-line Ruby comments are removed first: this repository explains itself at length, and
# prose naming `class="nodata"` is far more common than the thing itself.
#
#   nodata   is fine when `label_no_data` appears on its line or the next two. Otherwise it
#            needs an allowlist entry, which says why.
#   warning  always needs an allowlist entry: a real warning is a decision, written down with
#            its reason, and the COUNT is exact so a second warning in the same file is a
#            second decision.
#
# THE ALLOWLIST: `kind path count reason`, kind in {warning, nodata, pending}.
#
#   `pending` is TRANSITIONAL and exists for one reason: the notice rule landed in three
#   parallel builds, and a file owned by another build may still hold the old pattern for a
#   few commits. A pending entry tolerates up to `count` violations in that file (total, both
#   kinds), so the file may only get cleaner. It is
#   forbidden once `NOTICE_CLASSES_PENDING=forbid` (the final check), and the allowlist must
#   end with none. A pending entry whose file is clean is stale and fails.
#
# A stale entry (the file no longer has that many, or any) fails too: an allowlist line that
# permits nothing today is what silently permits something tomorrow.

# AN UNCAUGHT EXCEPTION IS NOT A VERDICT. Ruby exits 1 for one, which is the code for "findings",
# so a crashing reader would read as a failing tree. Only reaching the end sets this; anything
# else, an exception included, leaves at_exit to turn the status into 2.
$verdict_reached = false
at_exit { exit 2 unless $verdict_reached }

root, *paths = ARGV
abort 'usage: notice_classes.rb ROOT PATH...' if root.nil? || paths.empty?
Dir.chdir(root)

allowlist = ENV.fetch('NOTICE_CLASSES_ALLOWLIST', 'script/gates/notice_classes.allowlist')
pending_mode = ENV.fetch('NOTICE_CLASSES_PENDING', 'allow')
unless %w[allow forbid].include?(pending_mode)
  warn "notice_classes: NOTICE_CLASSES_PENDING must be allow or forbid, got #{pending_mode.inspect}"
  exit 2
end

paths.each do |p|
  next if Dir.exist?(p)

  warn "notice_classes: FAIL: search path '#{p}' does not exist, so this gate would certify the rule having read nothing."
  exit 2
end

files = paths.flat_map { |p| Dir.glob(File.join(p, '**', '*.{erb,rb}')) }.sort
if files.length < 50
  warn "notice_classes: FAIL: only #{files.length} file(s) scanned under #{paths.join(' ')}; a set this small means the search is broken."
  exit 2
end

# Every spelling of "this element has these classes" that a view or helper uses: `class="x"`,
# `class: 'x'`, `:class => 'x'`, `'class' => 'x'`, and `class: %w[a b]`. A class handed in from a
# variable cannot be read statically and is not matched; none exists in the tree today.
CLASS_ATTR = /(?:\bclass|['"]class['"])\s*(?:=>|=|:)\s*(?:"([^"]*)"|'([^']*)'|%w\[([^\]]*)\])/

def strip_comments(text)
  # ERB comments, keeping their newlines so line numbers stay true.
  text = text.gsub(/<%#.*?%>/m) { |m| "\n" * m.count("\n") }
  # `#{` at the start of a line is interpolation (a heredoc or string body), not a comment.
  text.lines.map { |l| l =~ /\A\s*#(?!\{)/ ? "\n" : l }.join
end

found = Hash.new { |h, k| h[k] = { 'nodata' => [], 'warning' => [] } }
files.each do |file|
  lines = strip_comments(File.read(file, encoding: 'UTF-8')).lines
  lines.each_with_index do |line, i|
    line.scan(CLASS_ATTR) do |double, single, words|
      tokens = (double || single || words).split(/\s+/)
      %w[nodata warning].each do |kind|
        next unless tokens.include?(kind)

        # The element's OWN body: from its opening to the first closing tag, at most four lines.
        # A `label_no_data` further down the file does not make a p.nodata about something else.
        if kind == 'nodata'
          body = lines[i, 4].join
          body = body[0...body.index('</')] if body.include?('</')
          next if body.include?('label_no_data')
        end

        found[file][kind] << i + 1
      end
    end
  end
end

entries = []
if File.exist?(allowlist)
  File.readlines(allowlist, chomp: true).each_with_index do |raw, n|
    line = raw.sub(/#.*\z/, '').strip
    next if line.empty?

    kind, path, count, reason = line.split(/\s+/, 4)
    unless %w[warning nodata pending].include?(kind) && path && count =~ /\A\d+\z/ && reason && !reason.strip.empty?
      warn "notice_classes: FAIL: #{allowlist}:#{n + 1} is not `kind path count reason` with a reason"
      exit 2
    end
    entries << { kind: kind, path: path, count: count.to_i, line: n + 1 }
  end
end

status = 0
by_file = entries.group_by { |e| e[:path] }

found.each do |file, kinds|
  pending = by_file.fetch(file, []).find { |e| e[:kind] == 'pending' }
  if pending
    total = kinds.values.sum(&:length)
    if pending_mode == 'forbid'
      warn "FAIL: #{file} is on the allowlist as `pending` (#{allowlist}:#{pending[:line]}), which is not allowed now. Convert it to the notice rule."
      status = 1
    elsif total > pending[:count]
      warn "FAIL: #{file} has #{total} old-pattern notice(s) but its `pending` entry (#{allowlist}:#{pending[:line]}) tolerates #{pending[:count]}. A pending file may only get cleaner."
      status = 1
    end
    next
  end

  kinds.each do |kind, lns|
    next if lns.empty?

    entry = by_file.fetch(file, []).find { |e| e[:kind] == kind }
    if entry.nil?
      warn "FAIL: #{file}:#{lns.join(',')} uses class \"#{kind}\" outside the notice rule."
      warn(kind == 'nodata' ? '      p.nodata is only for l(:label_no_data); use <em class="info"> for anything else.' :
                              '      p.warning is for what the reader must know or act on; use <em class="info"> for help and explanations. A real warning goes on the allowlist, with its reason.')
      status = 1
    elsif entry[:count] != lns.length
      warn "FAIL: #{file} has #{lns.length} \"#{kind}\" notice(s) (lines #{lns.join(',')}) but the allowlist (line #{entry[:line]}) says #{entry[:count]}. Each one is a decision: justify it or convert it."
      status = 1
    end
  end
end

entries.each do |e|
  seen = found.key?(e[:path]) ? found[e[:path]] : nil
  count = e[:kind] == 'pending' ? (seen ? seen.values.sum(&:length) : 0) : (seen ? seen[e[:kind]].length : 0)
  if count.zero?
    warn "FAIL: #{allowlist}:#{e[:line]} (#{e[:kind]} #{e[:path]}) permits nothing: the file has no such notice. Delete the entry."
    status = 1
  end
  unless File.exist?(e[:path])
    warn "FAIL: #{allowlist}:#{e[:line]} names #{e[:path]}, which does not exist."
    status = 1
  end
end

if status.zero?
  pend = entries.count { |e| e[:kind] == 'pending' }
  puts "notice_classes: PASS: #{files.length} files scanned; #{entries.length - pend} allowlisted notice group(s), #{pend} pending."
end
$verdict_reached = true
exit status
