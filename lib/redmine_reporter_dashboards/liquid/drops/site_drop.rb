# frozen_string_literal: true

require_relative 'absolute_url'
require_relative '../render_context'

module RedmineReporterDashboards
  module Liquid
    module Drops
      # BUILD A (2026-12-12) — `site`, THIS REDMINE, FOR BUILDING A LINK.
      #
      # `site.url` is the root every URL a drop prints starts with, so a template that
      # builds its own link (`{{ site.url }}/projects/{{ project.identifier }}/issues?...`)
      # writes it against the same root as `issue.url`, `.base_url` and the drill URLs.
      #
      # THE ROOT IS `Setting.protocol` + `://` + `Setting.host_name`, AND NOT `+
      # relative_url_root` AS THE BUILD BRIEF SPELLED IT. Redmine's "Host name and path"
      # setting already carries the sub-URI (`example.net/redmine`): `Mailer.default_url_options`
      # parses it as `host[:port][/prefix]` and uses the prefix as the script name
      # (`app/models/mailer.rb:65`, 7.0-stable). Appending the request's root again would
      # print `/redmine/redmine` on exactly the installs the sub-URI matters for, and every
      # other URL this plugin prints (`AbsoluteUrl`, `DrillThrough#host`) uses the same two
      # settings. Reported in the build's message to the coordinator rather than absorbed.
      #
      # Both values are installation settings an author may already read in any mail the
      # installation sends; nothing here depends on the actor, and the actor is still
      # required (INV-1: a drop is always built inside a render).
      class SiteDrop < ::Liquid::Drop
        def initialize(context:)
          unless context.is_a?(RenderContext)
            raise ArgumentError,
                  'a drop needs a RenderContext (INV-1: the actor is explicit, never ' \
                  "ambient User.current). Got #{context.class}"
          end

          @render_context = context
          super()
        end

        # `http(s)://host[:port][/path]`, without a trailing slash.
        def url
          AbsoluteUrl.base_url.chomp('/')
        end

        # The application title, as Redmine shows it in its header.
        def name
          ::Setting.app_title.to_s
        end

        def to_s
          url
        end

        def inspect
          '#<SiteDrop>'
        end
      end
    end
  end
end
