# frozen_string_literal: true

# TrafficAlert — the numbers behind the Traffic alerts of one server, and what
# to tell about them.
#
#   traffic_5xx_rate  % of the requests of a site that failed in the window
#   traffic_spike     requests of a site in the window, against the same hour of
#                     the last 7 days
#   waf_blocked       requests the WAF refused in the window
#
# A rule about a whole server looks at each site on its own and takes the worst
# one: a small site that is down would disappear in the total of a busy one. It
# is one episode per rule, so a second site that breaks meanwhile only shows
# after the first one is well again. A rule per site tells them apart.
#
# ## Never an address
#
# The details leave for an e-mail or a webhook, outside of what this console can
# delete later. They say which site, path, rule and country, and an address that
# somebody wrote in the name of a rule is taken out.
class TrafficAlert
  # Below this many requests a rate is an accident: 1 failure in 3 is 33%.
  MIN_REQUESTS = 20

  # Days of history a "normal" needs.
  MIN_DAYS = 3
  DAYS = 7

  # The evaluator wants the last readings clean before it closes an episode.
  READINGS = [120, 60, 0].freeze

  ADDRESS = /\b\d{1,3}(\.\d{1,3}){3}(\/\d{1,2}\b)?|\b\h{0,4}(:\h{0,4}){2,7}(\/\d{1,3}\b)?/

  Reading = Data.define(:value, :host, :requests)
  NOTHING = Reading.new(value: 0.0, host: nil, requests: 0)

  def initialize(rule, server, now: Time.current)
    @rule = rule
    @server = server
    @now = now
  end

  # [{epoch:, value:}], oldest first. Empty when nobody is recording: a site
  # with no news is not a site that is well.
  def series
    return [] unless recording?

    READINGS.map { |ago| {epoch: @now.to_i - ago, value: reading(ago).value} }
  end

  def details
    now = reading(0)
    return waf_details(now) if @rule.metric_kind == "waf_blocked"

    {"host" => now.host, "path" => top_path(now.host), "requests" => now.requests}.compact
  end

  private

  def recording?
    setting = TrafficSetting.of(@server)

    setting.state == "collecting" && !setting.silent?(now: @now)
  end

  def reading(ago)
    @readings ||= {}
    @readings[ago] ||= case @rule.metric_kind
    when "traffic_5xx_rate" then failures(ago)
    when "traffic_spike" then spike(ago)
    else refused(ago)
    end
  end

  def failures(ago)
    failed = requests(ago).where(status: 500..599).group(:host).count

    worst(ago) { |host, total| failed.fetch(host, 0) * 100.0 / total }
  end

  def spike(ago)
    return NOTHING if normal.nil?

    worst(ago) { |host, total| total / [normal.fetch(host, 0.0), MIN_REQUESTS].max.to_f }
  end

  def refused(ago)
    count = requests(ago).where(waf: "block").count

    Reading.new(value: count.to_f, host: @rule.site, requests: count)
  end

  def worst(ago)
    requests(ago).group(:host).count
      .filter_map { |host, total| Reading.new(value: yield(host, total), host: host, requests: total) if total >= MIN_REQUESTS }
      .max_by(&:value) || NOTHING
  end

  # {host => requests a window of this length usually has at this hour}, or nil
  # while there is too little history to call anything normal.
  def normal
    return @normal if defined?(@normal)

    hour = @now.to_i - @now.to_i % 3600
    hours = (1..DAYS).map { |day| hour - day * 86_400 }
    history = TrafficHour.for_servers([@server]).where(ts_epoch: hours)
    days = history.distinct.count(:ts_epoch)

    @normal = (history.group(:host).sum(:requests).transform_values { |sum| sum * window / (days * 3600.0) } if days >= MIN_DAYS)
  end

  def window = @rule.duration_seconds

  def requests(ago = 0)
    rows = TrafficRequest.for_servers([@server]).between(@now - ago - window, @now - ago + 1)

    @rule.site ? rows.where(host: @rule.site) : rows
  end

  # For failures, the path that fails the most.
  def top_path(host)
    rows = requests.where(host: host)
    rows = rows.where(status: 500..599) if @rule.metric_kind == "traffic_5xx_rate"

    clean(most(rows, :path))
  end

  def waf_details(now)
    rows = requests.where(waf: "block")
    rule = WafRule.find_by(id: most(rows, :waf_rule), org_id: @server.org_id)

    {"host" => @rule.site, "rule" => clean(rule&.name), "country" => Country.name_of(most(rows, :country)), "requests" => now.requests}.compact
  end

  def most(rows, column) = rows.group(column).order(Arel.sql("COUNT(*) DESC")).limit(1).count.keys.first

  def clean(text) = text&.gsub(ADDRESS, "an address")
end
