# frozen_string_literal: true

module ReporterDashboards
  # T-28 — THE ONE ENDPOINT A SHARE TOKEN REACHES. FR-51/52/53/62, `technical-spec.md`
  # §7b.1 and §7b.6.
  #
  # --- WHY THIS CONTROLLER HAS NO PERMISSION CHECK, AND WHY THAT IS NOT A HOLE ---
  #
  # Every other controller in this plugin runs `before_action :authorize` and a second,
  # explicit guard naming the permission it really needs. This one runs neither, and the
  # difference is the whole design rather than an omission:
  #
  #   a permission answers  "may THIS PERSON do this thing"
  #   a share link answers  "may WHOEVER HOLDS THIS TOKEN have THESE BYTES"
  #
  # The second question has no user in it. The bytes were computed once, by a named
  # identity, inside that identity's own visible scope, and frozen (`Reporting::Snapshot`).
  # Serving them makes no query, resolves no permission and reads no issue — so there is no
  # visibility decision here to get wrong, which is FR-52 in one sentence and the exact
  # defect §7b.1 indicts the base plugin for: *"the token BYPASSES the visibility check
  # entirely rather than authorising a specific thing."* This token authorises a specific
  # thing.
  #
  # What guards the action instead is `find_link`, and it is listed with that reason in
  # `Permissions::NON_PERMISSION_GUARDS`, which is checked mechanically against this file.
  #
  # --- THE TWO KINDS OF LINK, AND WHY LOGIN IS STILL REQUIRED FOR ONE OF THEM ---
  #
  # T-28's `Accept:` asks for TWO grants and not one, *"because 'anyone holding this URL'
  # and 'anyone on the internet' are different decisions"*. That distinction has to mean
  # something at serving time or it is only a label on a form:
  #
  #   public_link = false   anyone holding the URL, WHO IS LOGGED IN. The token is the
  #                         authorisation; being an account-holder is what keeps the link
  #                         inside the organisation, so a forwarded mail does not become a
  #                         public URL by being forwarded once more
  #   public_link = true    anyone at all. This is what `publish_…_reports` grants, off by
  #                         default per FR-62, and it is served here without a session
  #
  # A public link is served even on an installation with `login_required` on. That is
  # deliberate and is recorded as a finding rather than assumed: the setting closes the
  # instance to anonymous BROWSING, and a public report link is an administrator granting
  # one role the right to publish one frozen document to a URL. If the setting silently won
  # instead, the capability would be dead on those installations with nothing anywhere
  # saying why.
  #
  # --- WHY EVERY OUTCOME IS LOGGED BEFORE IT IS ANSWERED ---
  #
  # FR-53: *"every share-link access is recorded"*. A refusal is the row most worth having
  # (see `ShareLinkAccess`), so the log write happens on every branch that had a link to
  # write it against — and it is NOT in a rescue, because failing to audit is a reason not
  # to serve rather than a detail to swallow.
  class SharesController < ApplicationController
    ShareLink = RedmineReporterDashboards::ShareLink
    ShareLinkAccess = RedmineReporterDashboards::ShareLinkAccess
    Snapshot = RedmineReporterDashboards::Reporting::Snapshot

    # THE ONE SKIP IN THIS PLUGIN, AND IT IS THE FEATURE. Redmine's
    # `check_if_login_required` sends an anonymous visitor to the login page when the
    # instance is closed; a public report link that did that would be a public link nobody
    # outside the organisation could open, which is the capability FR-62 names.
    #
    # It is NOT `skip_before_action :authorize` — this controller never declares one, so
    # there is nothing here that could be hollowed out by an `only:`/`except:` the way the
    # review of T-40 hollowed out a per-controller check.
    skip_before_action :check_if_login_required

    # THE TOKEN URL ONLY REDEEMS, AND FIRST. Prepended so it answers before core's own
    # filters: `session_expiration` redirects a browser with a lapsed session to the sign-in
    # page with this URL, token included, as `back_url`. Redeeming needs neither the user nor
    # the session, so nothing is lost by running ahead of them.
    prepend_before_action :redeem_token, if: -> { request.path_parameters.key?(:token) }

    # THE GUARD. On the address without the token it finds the link this browser redeemed
    # and refuses on its own when there is none, which is why `#show` can read `@link`
    # without a nil check.
    before_action :find_link

    # The links this browser has redeemed, by id. A cookie rather than the session because
    # Redmine resets the session on sign-in, and a holder of a link that is not public signs
    # in on the way to it. Encrypted, so the ids can be neither read nor forged, and it holds
    # ids only, never a token. JSON rather than `cookies.encrypted`, whose serializer on
    # Redmine 7.0 is Marshal: this value comes from anybody on the internet.
    GRANTS_COOKIE = 'rrd_share_links'
    GRANTS_SALT = 'redmine_reporter_dashboards share link grants'
    GRANTS_CIPHER = 'aes-256-gcm'
    MAX_GRANTS = 20

    def show
      return unless holder_permitted?
      # A KIND THIS VERSION CANNOT SERVE IS REFUSED RATHER THAN GUESSED AT. Only snapshot
      # links can be minted today; `query` and `issue_ids` are §7b.1's other two and are
      # opt-in per template, which is a decision no UI has yet offered anybody. Falling back
      # to rendering here would be the one thing FR-52 forbids — a visibility decision at
      # request time — so it answers with a sentence instead.
      return refuse(:unsupported) unless @link.snapshot?
      # A template trusted after the link was made is an interface now, not a report, so its
      # stored copy is not handed out either. Revoking the trust makes the link work again.
      return refuse(:interface) if @link.template&.interface?

      document = @link.rendered_document
      # THE DOCUMENT'S OWN TTL IS CONSULTED HERE, and it was not before. An independent
      # review measured a link outliving its snapshot by 300 days and serving it with a
      # `200` — `expires_at` on a document was read by a validation and by nothing else,
      # which made the mandatory TTL decorative. `servable?` answers expired, purged and
      # file-missing as one fact, which is what a reader needs; the three stay distinct on
      # the model for the purge task and for diagnostics.
      return refuse(:unavailable) unless document&.servable?

      # A `HEAD` MUST NOT SPEND SOMEBODY'S LINK. Rails routes `HEAD` to the `GET` action and
      # Rack discards the body afterwards, so before this branch a mail scanner, a chat
      # unfurler or a link-preview fetcher consumed a `max_uses` slot and received nothing —
      # measured by an independent review: `head_status=200 body_bytesize=0 use_count=1`, and
      # the human's own click then got `410`.
      #
      # This is the SAME argument the `unavailable` branch above makes, one case wider: a use
      # is spent when bytes reach somebody, and nothing reaches anybody here. It writes no
      # audit row either — recording `served` for a request that served nothing is the row
      # that would make the log lie.
      if request.head?
        reason = @link.refusal
        return head(reason ? STATUSES.fetch(reason) : :ok)
      end

      bytes = document.bytes
      # RESOLVED BEFORE THE USE IS CLAIMED, and the order is the whole of the reasoning: a
      # single-use link whose snapshot has gone would otherwise burn its one use on a request
      # that served nothing, and the holder could never try again.
      return refuse(:unavailable) if bytes.nil?

      # THE CLAIM. `use!` is one conditional UPDATE whose WHERE clause carries the whole
      # rule — see `ShareLink` — so two requests arriving together cannot both serve a
      # single-use link. It answers the refusal reason, or nil when this request won it.
      reason = @link.use!
      return refuse(reason) if reason

      serve(bytes)
    end

    private

    # THE TOKEN NEVER REACHES A PAGE (2026-12-21). The URL with the token only redeems it and
    # answers 303 to an address without it, where everything below runs on every request:
    # revocation, expiry, use limits and sign-in are checked there, not when the token was
    # redeemed. Anything that prints the page address into a page (another plugin's
    # head hook, a theme) or keeps it (history, a bookmark) then holds no credential.
    #
    # An address with an id this browser did not redeem (another browser, a bookmark, a
    # closed browser) says so; one without an id is where an unknown token lands.
    def find_link
      @link = granted_link
      return if @link

      refuse(request.path_parameters.key?(:id) ? :not_granted : :not_found, log: false)
    end

    # A token matching nothing is sent to the address without a link. A dead link is still
    # recorded here (FR-53), for a client that never follows the redirect; the refusal the
    # browser then meets on the address without the token falls inside the cooldown.
    def redeem_token
      link = ShareLink.find_by_token(params[:token].to_s)
      if link
        reason = link.refusal
        if reason && !request.head?
          link.record_refusal!(outcome: reason, ip_address: request.remote_ip,
                               user_agent: request.user_agent)
        end
        grant(link)
        return redirect_to(reporter_shared_path(id: link.id), status: :see_other)
      end

      # NO ROW, SO NO AUDIT ROW EITHER — `share_link_id` is NOT NULL and this endpoint is
      # reachable without an account, so a nullable column here would let anybody on the
      # internet write to that table by presenting gibberish. `ShareLinkAccess`' comment
      # carries the argument. The fact is still recorded, in the place an operator already
      # rotates.
      #
      # THIS LINE DOES NOT ADD THE TOKEN TO THE LOG — and the comment that used to stand here
      # claimed something much stronger and false. It said "THE TOKEN IS NOT LOGGED", which
      # an independent review refuted in one measurement: Rails' own request logger has
      # already written `Started GET "/reporter/s/<token>"` before this method runs, and
      # `config.filter_parameters` cannot reach a path segment. §Findings **S-27** carries the
      # full argument — the exposure is inherent to handing somebody a URL, and what bounds
      # it is the mandatory expiry rather than anything a log line here could do.
      #
      # So the rule this line follows is the narrow, true one: DO NOT MAKE IT WORSE. The
      # token is not repeated into a second line, where it would survive a different log
      # level, a different rotation and a different retention policy from the request line.
      logger.info("[reporter_dashboards] share token not found (#{request.remote_ip})")
      redirect_to reporter_shared_path, status: :see_other
    end

    def granted_link
      id = request.path_parameters[:id].to_s
      return nil unless id.match?(/\A\d+\z/) && grants.include?(id.to_i)

      ShareLink.find_by(id: id)
    end

    def grants
      raw = cookies[GRANTS_COOKIE]
      return [] if raw.blank?

      Array(grants_encryptor.decrypt_and_verify(raw)).grep(Integer)
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      []
    end

    # The path covers both addresses, `/reporter/s/` and `/reporter/shared/`, so redeeming a
    # second link adds to the first instead of replacing it.
    def grant(link)
      cookies[GRANTS_COOKIE] = {
        value: grants_encryptor.encrypt_and_sign(((grants - [link.id]) << link.id).last(MAX_GRANTS)),
        path: "#{request.script_name}/reporter", httponly: true, same_site: :lax, secure: request.ssl?
      }
    end

    def grants_encryptor
      key = Rails.application.key_generator.generate_key(GRANTS_SALT, ActiveSupport::MessageEncryptor.key_len(GRANTS_CIPHER))
      ActiveSupport::MessageEncryptor.new(key, cipher: GRANTS_CIPHER, serializer: :json)
    end

    # A NON-PUBLIC LINK STILL NEEDS AN ACCOUNT. See the class comment for why the two grants
    # have to differ here rather than only on the form that creates them.
    #
    # CORE'S `require_login` RATHER THAN A 401 PAGE OF OUR OWN, because it does the useful
    # half: it redirects to the sign-in page with this URL as `back_url`, so the holder
    # signs in and lands on the report instead of on a page telling them to try again. It
    # answers false and has already rendered when the visitor is anonymous, which is why the
    # caller returns rather than refusing.
    #
    # NO AUDIT ROW, and that is the right call rather than an omission: nothing was served
    # and the link's state did not decide it. (A dead link was already recorded at the token
    # URL, before the sign-in, so a revoked link that is not public still leaves its row.) `ShareLinkAccess::OUTCOMES` is a closed set an
    # administrator groups by, and "somebody followed the link while logged out" is a fact
    # about a browser rather than about the grant.
    def holder_permitted?
      return true if @link.public_link?

      require_login
    end

    # ONE PAGE FOR EVERY REFUSAL, and its status code says the same thing to a machine.
    #
    # `not_found` deliberately reads differently from the other three: a token matching
    # nothing must not be distinguishable from one that never existed, or the endpoint
    # becomes an oracle for guessing. The other three DO name their reason — the holder
    # already has the token, so telling them "this expired on the 3rd" discloses nothing to
    # anyone who did not already have it, and "this did not work" is the message this whole
    # task exists to stop shipping.
    STATUSES = {
      not_found: :not_found,
      not_granted: :not_found,
      revoked: :gone,
      expired: :gone,
      exhausted: :gone,
      unavailable: :gone,
      unsupported: :unprocessable_entity,
      interface: :unprocessable_entity
    }.freeze

    def refuse(reason, log: true)
      code = reason.to_sym
      @reason = code
      @message = l(:"text_reporter_share_#{code}")
      record(code) if log

      render template: 'reporter_dashboards/shares/refused',
             layout: 'base',
             status: STATUSES.fetch(code, :not_found)
    end

    # ONLY THE FOUR OUTCOMES THE SCHEMA HAS. `unavailable` and `unsupported` are answers
    # about THIS REQUEST rather than about the link's state, and
    # `ShareLinkAccess::OUTCOMES` is a closed set a reader groups by — adding a category
    # for every future refusal shape would make that grouping mean less each time. They
    # reach the log instead, with the link id, so nothing is silent.
    def record(code)
      return if @link.nil?

      if ShareLinkAccess::OUTCOMES.include?(code.to_s)
        # `record_refusal!`, NOT `record_access!` — an identical refusal within a minute is
        # collapsed, because a revoked link is an unauthenticated write endpoint that
        # revocation does not close. The model carries the argument and the asymmetry: a
        # SERVED row is never collapsed.
        @link.record_refusal!(outcome: code, ip_address: request.remote_ip,
                              user_agent: request.user_agent)
      else
        logger.info("[reporter_dashboards] share link #{@link.id} refused: #{code}")
      end
    end

    def serve(bytes)
      @link.record_access!(outcome: ShareLinkAccess::OUTCOME_SERVED,
                           ip_address: request.remote_ip,
                           user_agent: request.user_agent)

      # `inline`, NOT `attachment`, AND IT IS CORE'S OWN RULE RATHER THAN A PREFERENCE:
      # `AttachmentsController#disposition` is `attachment.is_pdf? ? 'inline' : 'attachment'`
      # (`app/controllers/attachments_controller.rb:307-313`). A shared report is something
      # somebody was sent a link to and wants to look at, and a Redmine user who downloads a
      # PDF from an issue already gets it in the viewer.
      send_data bytes,
                filename: filename,
                type: Snapshot::CONTENT_TYPE,
                disposition: 'inline'
    end

    # THE FILENAME IS THE STORED ONE where there is one, so the file a recipient saves is
    # named the same thing every time they open the link.
    def filename
      @link.rendered_document&.attachment&.filename.presence || 'report.pdf'
    end
  end
end
