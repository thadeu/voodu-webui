# frozen_string_literal: true

# TrafficSetting — the traffic plane of one server, as this console knows it.
#
#   payload  what the operator chose HERE. Empty until somebody saves the
#            Configurations screen, and an empty payload is never sent: a
#            console that was just connected must not overwrite a server.
#   status   what the server last answered, and when. The screen reads this and
#            not the server, so it opens with the server down.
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

  # Options that live only on this side: the server keeps no hourly totals.
  LOCAL_DEFAULTS = {"hourly_days" => 30}.freeze

  # How long a server may go unheard before the screen says so.
  SILENT_AFTER = 5.minutes

  def self.of(server) = find_by(server_id: server.id) || new(server: server)

  # Settings by server id, one query for a whole page.
  def self.index_for(servers)
    known = where(server_id: servers.map(&:id)).index_by(&:server_id)

    servers.to_h { |server| [server.id, known[server.id] || new(server: server)] }
  end

  # What is in force: the operator's choice, else what the server reported,
  # else the default.
  def options
    LOCAL_DEFAULTS.merge(DEFAULTS).merge(reported_settings).merge(payload || {})
  end

  def ip_window = options["ip_hours"].to_i.hours

  def request_window = options["request_days"].to_i.days

  def hourly_window = options["hourly_days"].to_i.days

  def report = status["report"] || {}

  def reported_settings = (report["settings"] || {}).slice(*DEFAULTS.keys)

  # state — one word for the screen. Order matters: a server that cannot be
  # asked has nothing true to say about collection.
  def state
    return "waiting" if status.blank?
    return status["state"] unless status["state"] == "ok"
    return "off" unless reported_settings["enabled"]
    return "router_outdated" if report["router_error"].present?

    "collecting"
  end

  def heard_at = parse_time(status["ok_at"])

  def silent?(now: Time.current)
    return false if heard_at.nil?

    heard_at < now - SILENT_AFTER
  end

  def answered!(report, now: Time.current)
    update!(status: {
      "state" => "ok", "checked_at" => now.utc.iso8601, "ok_at" => now.utc.iso8601, "report" => report
    })
  end

  # A failed check keeps the last good report: "off since the server went down"
  # would be a guess.
  def unanswered!(state, message, now: Time.current)
    update!(status: (status || {}).merge(
      "state" => state, "message" => message.to_s.truncate(300), "checked_at" => now.utc.iso8601
    ))
  end

  private

  def parse_time(value) = value.present? ? Time.iso8601(value) : nil
end
