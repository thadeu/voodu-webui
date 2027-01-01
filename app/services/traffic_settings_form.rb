# frozen_string_literal: true

# TrafficSettingsForm — the options of Traffic Configurations, for one server or
# for all of them at once.
#
# ## Only what was touched is saved
#
# Every field is submitted with the value it had when the page was drawn
# (`was`). A field that still has it was not touched, and saving leaves each
# server as it is. That is what makes "All servers" safe when they differ: the
# field shows "Mixed", and mixed it stays until somebody picks a value.
class TrafficSettingsForm
  MIXED = Object.new.freeze

  # The longest list a server is asked to check on every request.
  MAX_ADDRESSES = 200

  Choice = Data.define(:options) do
    def read(text) = options.map(&:first).find { |value| value.to_s == text }

    def write(value) = value.to_s

    def error = "is not one of the options"
  end

  Toggle = Data.define do
    def read(text) = {"1" => true, "0" => false}[text]

    def write(value) = value ? "1" : "0"

    def error = "must be on or off"
  end

  Addresses = Data.define do
    # The server reads these with Go's netip, which knows no 10.0.0.0/255.0.0.0.
    def read(text)
      list = text.split(/[\s,]+/).compact_blank.uniq
      return nil if list.size > MAX_ADDRESSES

      list if list.all? { |address| address.match?(%r{\A[\h.:]+(/\d{1,3})?\z}) && address?(address) }
    end

    def write(value) = Array(value).join("\n")

    def error = "has something that is not an IP address or a range"

    private

    def address?(text)
      IPAddr.new(text).present?
    rescue IPAddr::Error
      false
    end
  end

  FIELDS = {
    "enabled" => Toggle.new,
    "ip_mode" => Choice.new([["full", "Full address"], ["short", "Shortened address"], ["off", "Do not store"]]),
    "ip_hours" => Choice.new([[1, "1 hour"], [24, "24 hours"], [168, "7 days"]]),
    "group_paths" => Toggle.new,
    "ignore_assets" => Toggle.new,
    "ignore_health_checks" => Toggle.new,
    "ignore_console" => Toggle.new,
    "ignore_ips" => Addresses.new,
    "request_days" => Choice.new([[1, "1 day"], [3, "3 days"], [7, "7 days"], [14, "14 days"]]),
    "hourly_days" => Choice.new([[30, "30 days"], [90, "90 days"]]),
    "disk_limit_mb" => Choice.new([[250, "250 MB"], [500, "500 MB"], [1024, "1 GB"], [5120, "5 GB"]]),
    "trust_cloudflare" => Toggle.new,
    "trusted_proxies" => Addresses.new,
    "https_redirect" => Toggle.new,
    **TrafficAlertSwitches::ALL.transform_values { Toggle.new }
  }.freeze

  LABELS = {
    "enabled" => "Collect traffic", "ip_mode" => "Client IP", "ip_hours" => "Delete IPs after",
    "group_paths" => "Group IDs in paths", "ignore_assets" => "Skip static files",
    "ignore_health_checks" => "Skip health checks",
    "ignore_console" => "Skip this console", "ignore_ips" => "Skip these IPs",
    "request_days" => "Each request", "hourly_days" => "Hourly totals", "disk_limit_mb" => "Disk limit",
    "trust_cloudflare" => "Trust Cloudflare", "trusted_proxies" => "Other trusted proxies",
    "https_redirect" => "Send HTTP to HTTPS",
    "alert_5xx" => "5xx above 5% for 5 minutes", "alert_spike" => "Traffic 5 times above normal",
    "alert_waf" => "WAF blocked more than 500 in 10 minutes"
  }.freeze

  attr_reader :all_servers, :servers, :settings, :errors

  # server_key — one of the org's servers; anything else means all of them.
  def initialize(all_servers, server_key: nil)
    @all_servers = all_servers
    @servers = all_servers.select { |server| server.key == server_key }.presence || all_servers
    @settings = TrafficSetting.index_for(@servers)
    @errors = {}
    @typed = {}
  end

  def server_key = one_server? ? servers.first.key : nil

  def one_server? = servers.one? && all_servers.many?

  # The value all the chosen servers share, or MIXED.
  def value(name)
    values = servers.map { |server| alert?(name) ? TrafficAlertSwitches.on?(server, name) : settings.fetch(server.id).options[name] }.uniq

    (values.size == 1) ? values.first : MIXED
  end

  def mixed?(name) = value(name).equal?(MIXED)

  # The value as the form carries it. What somebody typed and was refused stays.
  def text(name) = @typed.fetch(name) { original(name) }

  def original(name) = mixed?(name) ? "" : FIELDS.fetch(name).write(value(name))

  # A value set on the server by hand may be none of ours. It is shown as it is.
  def options(name)
    options = FIELDS.fetch(name).options.map { |value, label| [value.to_s, label] }
    return [["", "Mixed"], *options] if mixed?(name)

    current = original(name)
    (options.any? { |value, _| value == current }) ? options : [[current, "#{current} (set on the server)"], *options]
  end

  # Returns the servers that have something to send, or nil when nothing was
  # saved because a field is wrong.
  def save(fields, was)
    changes = @changes = read(fields, was)
    return nil if errors.any?
    return [] if changes.empty?

    alerts, options = changes.partition { |name, _| alert?(name) }.map(&:to_h)

    servers.each do |server|
      alerts.each { |name, on| TrafficAlertSwitches.set(server, name, on) }
      TrafficSetting.for_update(server).change!(options) if options.any?
    end
  end

  # Alerts live in this console: a save about them has nothing to send.
  def alert?(name) = TrafficAlertSwitches::ALL.key?(name)

  def only_alerts? = @changes.to_h.any? && @changes.keys.all? { |name| alert?(name) }

  private

  def read(fields, was)
    FIELDS.each_with_object({}) do |(name, field), changes|
      text = normalize(fields[name])
      next if text.nil? || text == normalize(was[name]).to_s

      @typed[name] = text
      value = field.read(text)

      value.nil? ? errors[name] = "#{LABELS.fetch(name)} #{field.error}." : changes[name] = value
    end
  end

  # Browsers send a textarea with CRLF, and drew it from LF.
  def normalize(value) = value.is_a?(String) ? value.gsub("\r\n", "\n").strip : nil
end
