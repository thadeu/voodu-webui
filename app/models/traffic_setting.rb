# frozen_string_literal: true

# TrafficSetting — the traffic plane of one server, as this console knows it.
#
#   payload  what the operator asked for HERE:
#              wanted       options the server has not accepted yet
#              hourly_days  how long this console keeps the totals
#              ignore_console  leave out the use of this console itself
#              erasures     deletions still to be confirmed (TrafficErasure)
#              waf_turn_on  somebody asked to undo `vd waf off` (WafSync)
#   status   what the server last answered, and when. The screen reads this and
#            not the server, so it opens with the server down.
#
# ## Only what was touched
#
# `wanted` holds the options somebody changed and nothing else. It is laid over
# what the server reports at the moment of sending, so a console that never
# heard from a server cannot reset the options nobody asked it to change, and
# `vd traffic enable` on the box is not undone from here.
class TrafficSetting < ApplicationRecord
  belongs_to :server

  # The controller's own defaults, for a server that has not answered yet.
  DEFAULTS = {
    "enabled" => false,
    "ip_mode" => "full",
    "ip_hours" => 24,
    "group_paths" => true,
    "ignore_assets" => false,
    "ignore_health_checks" => true,
    "ignore_ips" => [],
    "request_days" => 7,
    "disk_limit_mb" => 1024,
    "trust_cloudflare" => true,
    "trusted_proxies" => [],
    "https_redirect" => false
  }.freeze

  # Options that live only on this side: the server keeps no hourly totals, and
  # does not know which requests are this console (TrafficConsoleVisit).
  LOCAL_DEFAULTS = {"hourly_days" => 30, "ignore_console" => true}.freeze

  # How long a server may go unheard before the screen says so.
  SILENT_AFTER = 5.minutes

  # The longest wait between two tries of a change the server refused.
  MAX_WAIT = 60

  def self.of(server) = find_by(server_id: server.id) || new(server: server)

  # Settings by server id, one query for a whole page.
  def self.index_for(servers)
    known = where(server_id: servers.map(&:id)).index_by(&:server_id)

    servers.to_h { |server| [server.id, known[server.id] || new(server: server)] }
  end

  # The row, created if this is the first write. Two requests may ask at once.
  def self.for_update(server) = create_or_find_by!(server_id: server.id)

  # What is in force, with what is on its way already counted: a shorter window
  # starts here when it is saved, and not when the server answers.
  def options
    LOCAL_DEFAULTS.merge(DEFAULTS, reported_settings, payload.slice(*LOCAL_DEFAULTS.keys), wanted)
  end

  # Zero with "Do not store", so an address that still arrives is dropped too.
  def ip_window = (options["ip_mode"] == "off") ? 0.hours : options["ip_hours"].to_i.hours

  def request_window = options["request_days"].to_i.days

  def hourly_window = options["hourly_days"].to_i.days

  def report = status["report"] || {}

  def reported_settings = (report["settings"] || {}).slice(*DEFAULTS.keys)

  # state — one word for the screen. Order matters: a server that cannot be
  # asked has nothing true to say about collection.
  def state
    return "waiting" if status["state"].blank?
    return status["state"] unless status["state"] == "ok"
    return "off" unless reported_settings["enabled"]
    return "router_outdated" if report["router_error"].present?

    "collecting"
  end

  def answers? = status["state"] == "ok"

  def heard_at = parse_time(status["ok_at"])

  def silent?(now: Time.current)
    return false if heard_at.nil?

    heard_at < now - SILENT_AFTER
  end

  def answered!(report, now: Time.current)
    write_status(
      "state" => "ok", "message" => nil, "checked_at" => now.utc.iso8601, "ok_at" => now.utc.iso8601, "report" => report
    )
  end

  # A failed check keeps the last good report: "off since the server went down"
  # would be a guess.
  def unanswered!(state, message, now: Time.current)
    write_status("state" => state, "message" => message.to_s.truncate(300), "checked_at" => now.utc.iso8601)
  end

  # ── Changes on their way ──

  def wanted = payload["wanted"] || {}

  # Saves what somebody changed on the screen. A new choice is a new try, so an
  # earlier refusal is forgotten.
  def change!(changes)
    local, remote = changes.stringify_keys.partition { |name, _| LOCAL_DEFAULTS.key?(name) }.map(&:to_h)

    with_lock do
      update!(
        payload: payload.merge(local, "wanted" => wanted.merge(remote)),
        status: status.except("push")
      )
    end
  end

  # The whole document to send: what the server has, with the changes on top and
  # a version it will accept.
  def desired
    settings = report["settings"] || {}

    DEFAULTS.merge(settings, wanted, "version" => settings["version"].to_i + 1)
  end

  def push_error = status.dig("push", "error")

  def push_due?(now: Time.current)
    wait_until = parse_time(status.dig("push", "retry_at"))

    wanted.any? && (wait_until.nil? || wait_until <= now)
  end

  # `sent` and not everything wanted: somebody may have changed their mind while
  # the request was on its way.
  def accepted!(settings, sent:)
    with_lock do
      update!(
        payload: payload.merge("wanted" => wanted.reject { |name, value| sent[name] == value }),
        status: status.except("push").merge("report" => report.merge("settings" => settings))
      )
    end
  end

  # Each try waits twice as long as the one before: a router that is refusing
  # settings does not need to be asked every minute.
  def refused!(message, now: Time.current)
    attempts = status.dig("push", "attempts").to_i + 1
    wait = [2**attempts, MAX_WAIT].min.minutes

    write_status("push" => {
      "error" => message.to_s.truncate(300), "attempts" => attempts, "retry_at" => (now + wait).utc.iso8601
    })
  end

  def retry!
    with_lock { update!(status: status.except("push")) }
  end

  # ── The WAF of this server (see WafSync) ──

  # The newest rules its Caddy plugin reads. The first plugins do not say.
  def waf_schema = report.dig("router", "waf_schema") || 1

  def waf_note!(note) = write_status("waf" => note)

  def waf_applied!(answer, note)
    with_lock do
      update!(
        payload: payload.except("waf_turn_on"),
        status: status.merge("waf" => note, "report" => report.merge("waf" => answer))
      )
    end
  end

  # Somebody typed `vd waf off` there. Undoing it takes a person, so the wish is
  # written down for the next sync.
  def turn_waf_on! = with_lock { update!(payload: payload.merge("waf_turn_on" => true)) }

  private

  def write_status(changes)
    return update!(status: status.merge(changes).compact) if new_record?

    with_lock { update!(status: status.merge(changes).compact) }
  end

  def parse_time(value) = value.present? ? Time.iso8601(value) : nil
end
