# frozen_string_literal: true

# The asset-policy walk's own data, on top of seed.rb (run that first). Development only, like
# seed.rb: it resets the plugin's asset settings.
#
#   bundle exec rails runner plugins/redmine_reporter_dashboards/test/walkthrough/asset_policy_seed.rb -e development
#
# - the asset policy back to Bundled with an empty allowlist, so the walk sets it through the
#   plugin settings page as an administrator does;
# - this Redmine's own origin from WALK_ORIGIN (Jan, 2026-12-18: Redmine mode fetches it without a
#   list line): `https` (default) and `http` set the protocol on WALK_HOST (127.0.0.1:3000);
#   `unknown` leaves the host name empty. The images keep the https URLs of WALK_HOST then;
# - an issue in Harbour with a PNG attached, and the template "Asset policy images" with four
#   images: the attachment (a file of this Redmine), its thumbnail (a URL of this Redmine that is
#   not a file), one from cdn.jsdelivr.net (a listed host) and one pinned URL there.
abort 'asset_policy_seed.rb runs in the development environment only.' unless Rails.env.development?

T = RedmineReporterDashboards::Template
harbour = Project.find_by!(identifier: 'harbour')
manager = User.find_by!(login: 'manager')
User.find_by!(login: 'admin').update!(language: 'en') if ENV['WALK_KEEP_LANGUAGE'].to_s.empty?

# A 24x16 PNG, drawn here: blue with a white stripe.
def asset_walk_png(width, height)
  rows = (0...height).map do |y|
    "\x00".b + (0...width).map { |_x| (6..9).cover?(y) ? "\xFF\xFF\xFF".b : "\x1F\x5F\xA8".b }.join
  end
  chunk = ->(type, data) { [data.bytesize].pack('N') + type + data + [Zlib.crc32(type + data)].pack('N') }
  "\x89PNG\r\n\x1A\n".b + chunk.call('IHDR', [width, height, 8, 2, 0, 0, 0].pack('NNCCCCC')) +
    chunk.call('IDAT', Zlib::Deflate.deflate(rows.join)) + chunk.call('IEND', '')
end

issue = Issue.find_by(project: harbour, subject: 'Asset policy photo') ||
        Issue.create!(project: harbour, tracker: harbour.trackers.first, author: manager,
                      subject: 'Asset policy photo', status: IssueStatus.first,
                      priority: IssuePriority.default || IssuePriority.first, start_date: Date.new(2026, 3, 2))
issue.attachments.destroy_all
photo = Attachment.new(file: asset_walk_png(24, 16), author: manager, container: issue, description: 'Quay')
photo.filename = 'asset_walk.png'
photo.content_type = 'image/png'
photo.save!

origin = ENV.fetch('WALK_ORIGIN', 'https')
host = ENV.fetch('WALK_HOST', '127.0.0.1:3000')
Setting.protocol = origin == 'http' ? 'http' : 'https'
Setting.host_name = origin == 'unknown' ? '' : host
base = "#{Setting.protocol}://#{host}"
twemoji = 'https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/72x72'
content = <<~HTML
  <h1>Asset policy images</h1>
  <p>A, a file of this Redmine: <img alt="A" src="#{base}/attachments/download/#{photo.id}/asset_walk.png"></p>
  <p>B, a URL of this Redmine that is not a file: <img alt="B" src="#{base}/attachments/thumbnail/#{photo.id}/100"></p>
  <p>C, a listed host: <img alt="C" src="#{twemoji}/1f600.png"></p>
  <p>D, a pinned URL: <img alt="D" src="#{twemoji}/1f601.png"></p>
HTML
template = T.find_by(name: 'Asset policy images') || T.new(name: 'Asset policy images')
template.assign_attributes(project: harbour, author: manager, source: 'issues', output: 'combined',
                           visibility: T::VISIBILITY_PUBLIC, description: 'Four images, one per kind of source',
                           content: content)
template.save!

settings = (Setting.plugin_redmine_reporter_dashboards || {}).to_h.stringify_keys
Setting.plugin_redmine_reporter_dashboards = settings.merge('asset_policy' => 'bundled', 'asset_allowlist' => '')

puts "asset policy seeded: #{template.name} (#{template.id}), attachment #{photo.id}, " \
     "origin #{Setting.protocol}://#{Setting.host_name}"
