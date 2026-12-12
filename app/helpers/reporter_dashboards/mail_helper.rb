# frozen_string_literal: true

module ReporterDashboards
  # The sent-reports audit's vocabulary.
  module MailHelper
    # The status as a word a reader uses ("Sent", "Failed") rather than the stored token.
    # `default:` so a value from a newer plugin version prints itself instead of raising a
    # translation-missing span in the middle of an audit.
    def reporter_mail_status_label(send)
      l(:"label_reporter_adhoc_mail_status_#{send.status}", default: send.status.to_s)
    end
  end
end
