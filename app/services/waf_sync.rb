# frozen_string_literal: true

# WafSync — takes the rules of an org to one server, and knows where they are.
#
# The server answers only after its router accepted the rules, so "applied" is a
# fact. What this side remembers is in TrafficSetting#status["waf"]:
#
#   sent      {"version", "digest", "at"} of the last document the server
#             accepted, and since when it runs there without a break
#   tried     the highest version ever sent, accepted or not
#   error     why the last try failed, with `failed` (its digest), `attempts`
#             and `retry_at`
#
# ## Versions
#
# A server refuses a version older than its own, so a slow request can never
# undo a newer one. Each document goes with the version after the server's.
#
# ## Two consoles
#
# A version higher than any this console ever sent means that somebody else is
# writing there. Sending ours would start a tug of war with a router reload per
# minute, so it waits (`foreign`) until somebody changes a rule here or asks.
class WafSync
  MAX_WAIT = TrafficSetting::MAX_WAIT

  def initialize(setting, now: Time.current)
    @setting = setting
    @server = setting.server
    @now = now
  end

  # One word for the screen.
  def state
    return "none" if document.blank? && sent.empty?
    return "failed" if note["error"] && note["failed"] == digest
    return "foreign" if foreign?
    return "sending" unless synced?
    return "turned_off" if reported["turned_off"]

    "applied"
  end

  def error = note["error"]

  # Rules that the server does not run, with the reason:
  # {"rule id" => "no country database on this server"}.
  def inactive
    reported = Array(@setting.report.dig("router", "inactive_rules")).to_h { |entry| entry.values_at("id", "reason") }

    # A server that never answered is not known to be old.
    @setting.report["router"] ? reported.merge(document.held) : reported
  end

  # The router dropped every rule because its own config stopped loading.
  def degraded = @setting.report.dig("router", "degraded").presence

  # Since when these very rules run there, or nil when they do not.
  def running_since = (Time.iso8601(sent["at"]) if state == "applied" && !degraded && sent["at"])

  def run(client)
    restart_clock if sent["at"] && (reported["turned_off"] || degraded)
    return unless due?

    push(client)
  rescue Voodu::Client::Error => e
    failed!(e.message)
  end

  # "Try again", and "Send ours" when another console wrote there.
  def retry! = @setting.waf_note!(note.except("error", "failed", "attempts", "retry_at", "sent"))

  private

  def document = @document ||= WafDocument.new(@server, setting: @setting, now: @now)

  def digest = @digest ||= document.digest

  def note = @setting.status["waf"] || {}

  def sent = note["sent"] || {}

  def reported = @setting.report["waf"] || {}

  def due?
    return false if state.in?(%w[none foreign]) && !turn_on?
    return true if turn_on?
    return false if synced?

    note["failed"] != digest || note["retry_at"].blank? || Time.iso8601(note["retry_at"]) <= @now
  end

  def synced? = sent["digest"] == digest && sent["version"] == reported["version"].to_i

  def foreign? = sent["digest"] == digest && reported["version"].to_i > note["tried"].to_i

  def turn_on? = @setting.payload["waf_turn_on"] == true

  # The version is written down before the request: the server may apply it and
  # the answer still get lost, and that must not look like another console.
  def push(client)
    version = reported["version"].to_i + 1
    @setting.waf_note!(note.merge("tried" => [version, note["tried"].to_i].max))

    answer = client.put_waf(document.to_h.merge("version" => version), turn_on: turn_on?)

    @setting.waf_applied!(answer, note.slice("tried").merge("sent" => {"version" => version, "digest" => digest, "at" => @now.utc.iso8601}))
  end

  # Nothing was checked while the rules were off, so what was not seen in that
  # time proves nothing.
  def restart_clock = @setting.waf_note!(note.merge("sent" => sent.merge("at" => @now.utc.iso8601)))

  # Waits longer after each refusal of the same rules. Other rules are another
  # question, and go at once.
  def failed!(message)
    attempts = (note["failed"] == digest) ? note["attempts"].to_i + 1 : 1
    wait = [2**attempts, MAX_WAIT].min.minutes

    @setting.waf_note!(note.merge(
      "error" => message.to_s.truncate(300), "failed" => digest, "attempts" => attempts,
      "retry_at" => (@now + wait).utc.iso8601
    ))
  end
end
