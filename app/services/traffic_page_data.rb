# frozen_string_literal: true

# TrafficPageData — everything Traffic Analytics draws, from the warehouse only.
#
# The screen never asks a server anything: a server that is down still has a
# week of history here, and `notices` says since when it is quiet.
#
# Every number is computed when it is asked for and only once: each block of the
# page is a request of its own (see TrafficController) and pays only for what it
# draws.
#
# ## Ranges
#
#   24h  24 bars of one hour        7d  28 bars of six hours        30d  30 days
#
# A range longer than the servers keep requests for reads the hourly totals,
# which know host, country and response only. A filter on anything else cannot
# be answered there, so it is set aside and SHOWN as set aside
# (`inactive_filters`), never dropped without a word.
#
# ## What a filter does to its own list
#
# Filtering by Brazil narrows everything except the list of countries: that one
# keeps its other rows, dimmed, because the next click is usually one of them.
class TrafficPageData
  include ActiveSupport::NumberHelper

  Range = Data.define(:key, :label, :bars, :bucket, :days)

  RANGES = [
    Range.new(key: "24h", label: "last 24 hours", bars: 24, bucket: 1.hour.to_i, days: 1),
    Range.new(key: "7d", label: "last 7 days", bars: 28, bucket: 6.hours.to_i, days: 7),
    Range.new(key: "30d", label: "last 30 days", bars: 30, bucket: 1.day.to_i, days: 30)
  ].index_by(&:key).freeze

  DEFAULT_RANGE = "24h"

  # Free keeps three days of telemetry and shows one here: the shortest window
  # that is complete on every plan.
  FREE_RANGE = "24h"

  FILTER_LABELS = {
    host: "Host", country: "Country", response: "Response", path: "Path", ip: "IP",
    browser: "Browser", os: "OS", device: "Device"
  }.freeze

  # [label, color]. 4xx is amber here and rose on the ingress charts: stacked on
  # top of each other, rose and red read as one block.
  RESPONSES = {
    "2xx" => ["Success", "var(--voodu-green)"],
    "3xx" => ["Redirect", "var(--voodu-sky)"],
    "4xx" => ["Client error", "var(--voodu-amber)"],
    "5xx" => ["Server error", "var(--voodu-red)"],
    TrafficRecord::OTHER_RESPONSE => ["Other", "var(--voodu-muted-2)"]
  }.freeze

  DEVICES = {
    "desktop" => "Desktop", "mobile" => "Mobile", "tablet" => "Tablet", "bot" => "Bot", "other" => "Unknown"
  }.freeze

  LISTS = {path: "Paths", ip: "Client IPs", browser: "Browsers", os: "Operating systems", device: "Devices"}.freeze

  HOST_ROWS = 12
  MAX_VALUE_LENGTH = 500

  # From the share of the busiest country to a step of the map's ramp.
  LEVELS = [[0.6, 5], [0.3, 4], [0.12, 3], [0.05, 2], [0, 1]].freeze

  Row = Data.define(:value, :label, :count, :share, :width, :selected, :dimmed)

  attr_reader :servers, :now

  # show_ips — whether this person may see addresses (`read_traffic_ips`). It is
  # asked here and not in the view: an address that never leaves the database
  # cannot leak from a filter, a chip or a URL.
  def initialize(servers, params = {}, show_ips: false, retention_days: 90, now: Time.current)
    @servers = servers
    @params = params.to_h.symbolize_keys
    @show_ips = show_ips
    @retention_days = retention_days
    @now = now
  end

  def show_ips? = @show_ips

  # ── Window ──

  def range = @range ||= allowed_range(RANGES.fetch(@params[:range].to_s, RANGES[DEFAULT_RANGE]))

  def range_allowed?(candidate) = candidate.key == FREE_RANGE || candidate.days <= @retention_days

  # Whether this range is answered by the totals: always for 30 days, and for 7
  # too on a server told to keep its requests for less.
  def hourly?
    return @hourly if defined?(@hourly)

    @hourly = range.days > request_days
  end

  def starts = @starts ||= Array.new(range.bars) { |index| from + index * range.bucket }

  # The first moment of the first bar. Whole hours always, and whole days (or
  # quarters of one) in the org's own time zone, so "Monday" is their Monday.
  def from
    @from ||= begin
      last = case range.key
      when "24h" then Time.at(now.to_i - now.to_i % 3600)
      when "7d" then local_now.beginning_of_day + (local_now.hour / 6) * 6.hours
      else local_now.beginning_of_day
      end

      last.to_time - (range.bars - 1) * range.bucket
    end
  end

  # ── Filters ──

  def filters = @filters ||= requested_filters.except(*inactive_filters.keys)

  # Asked for, and impossible to answer in this range.
  def inactive_filters
    @inactive_filters ||= hourly? ? requested_filters.except(*TrafficWarehouse::HOURLY_DIMENSIONS) : {}
  end

  def filtered? = requested_filters.any?

  # The query string with one filter changed; the same value again removes it.
  # Give it to a route as `params:`: `host` alone is an option of url_for, which
  # takes it out of the query without a word.
  def toggle(dimension, value)
    current = requested_filters[dimension] == value

    query(requested_filters.merge(dimension => current ? nil : value))
  end

  def query(filters = requested_filters, range_key: range.key)
    {range: (range_key == DEFAULT_RANGE) ? nil : range_key, **filters}.compact_blank
  end

  def label_for(dimension, value)
    case dimension
    when :country then Country.name_of(value)
    when :device then DEVICES.fetch(value, value)
    when :response then response_name(value)
    else (value == TrafficWarehouse::UNKNOWN) ? "Unknown" : value
    end
  end

  def host_options = hosts.map { |row| row[:host] }.push(filters[:host]).compact.uniq.sort

  def country_options
    countries.map(&:value).push(filters[:country]).compact.uniq
      .map { |code| [code, Country.name_of(code)] }.sort_by(&:last)
  end

  def response_options = TrafficRecord::RESPONSES.map { |family| [family, response_name(family)] }

  # ── Numbers ──

  def total = @total ||= shown_series.sum { |_, _, count, _| count }

  def empty? = total.zero?

  def kpis = [requests_kpi, visitors_kpi, bytes_kpi, rate_kpi("4xx"), rate_kpi("5xx")]

  # One entry per bar: when it starts, its total, and the height of each part.
  def bars
    @bars ||= starts.each_with_index.map do |start, index|
      parts = RESPONSES.keys.filter_map { |family|
        count = shown_grid.dig(index, family).to_i
        {family: family, count: count, height: ratio(count, axis_top) * 100, color: color_of(family)} if count.positive?
      }

      {start: start, total: parts.sum { |part| part[:count] }, parts: parts, title: bar_title(start, parts)}
    end
  end

  # The top of the scale: a round number at or above the tallest bar.
  def axis_top
    @axis_top ||= begin
      peak = starts.each_index.map { |index| shown_grid.fetch(index, {}).values.sum }.max.to_i
      magnitude = 10**Math.log10([peak, 1].max).floor

      [1, 1.5, 2, 3, 4, 5, 6, 8, 10].map { |step| (step * magnitude).ceil }.find { |value| value >= peak }
    end
  end

  # [position in percent, label] along the time axis.
  def ticks
    every, format = {"24h" => [6, "%H:%M"], "7d" => [4, "%a %-d"], "30d" => [7, "%b %-d"]}.fetch(range.key)

    starts.each_with_index.select { |_, index| (index % every).zero? }
      .map { |start, index| [index * 100.0 / range.bars, WebTime.strftime(start, format)] }
  end

  # The response toggles. They ignore the response filter, or picking one would
  # turn the others into zeros and leave nothing to compare with.
  def responses
    counts = series.group_by { |_, family, _, _| family }.transform_values { |rows| rows.sum { |row| row[2] } }
    all = counts.values.sum
    families = TrafficRecord::RESPONSES + (counts.key?(TrafficRecord::OTHER_RESPONSE) ? [TrafficRecord::OTHER_RESPONSE] : [])

    families.map { |family| row(:response, family, counts[family].to_i, all, all) }
  end

  def countries
    @countries ||= rows_for(:country, limit: 300)
  end

  # What the map paints: only countries with a shape and at least one request.
  def map_countries
    visitors = visitors_by_country

    countries.select { |entry| Country.mapped?(entry.value) }.map do |entry|
      {
        code: entry.value, name: entry.label, level: level_of(entry.width), selected: entry.selected,
        requests: count_label(entry.count, "request"),
        visitors: count_label(visitors[entry.value].to_i, "visitor")
      }
    end
  end

  def hosts
    @hosts ||= begin
      source = warehouse.without(:host)
      visitors = source.visitors_by_host
      tops = source.top_countries

      source.hosts(limit: 200).map do |entry|
        key = entry.values_at(:server_id, :host)

        entry.merge(
          server: server_names[entry[:server_id]], visitors: visitors[key].to_i,
          country: Country.name_of(tops[key]), error_rate: ratio(entry[:errors], entry[:requests])
        )
      end
    end
  end

  # The lists this person gets: no addresses for who may not read them.
  def list_dimensions = LISTS.keys - (show_ips? ? [] : [:ip])

  # The top values of one dimension. Empty where only totals are left (they know
  # none of these), and for addresses asked for by who may not see them.
  def list(dimension)
    return [] if hourly? || list_dimensions.exclude?(dimension)

    rows_for(dimension)
  end

  # ── State of the servers ──

  def settings = @settings ||= TrafficSetting.index_for(servers)

  # One entry per server that needs a word, most useful first.
  def notices
    servers.filter_map { |server|
      setting = settings.fetch(server.id)
      kind = setting.state
      kind = "silent" if kind != "waiting" && setting.silent?(now: now)
      next if kind == "collecting"

      {server: server, kind: kind, since: setting.heard_at, message: setting.status["message"]}
    }
  end

  # Whether anything was ever recorded: "no traffic in this range" and "Traffic
  # is not on yet" are two very different empty screens.
  def ever_recorded?
    return @ever_recorded if defined?(@ever_recorded)

    @ever_recorded = TrafficHour.for_servers(servers).exists?
  end

  def request_days = settings.values.map { |setting| setting.options["request_days"].to_i }.min || 7

  # Nothing to delete where no server stores one.
  def stores_ips? = settings.values.any? { |setting| setting.options["ip_mode"] != "off" }

  def ip_hours = settings.values.map { |setting| setting.options["ip_hours"].to_i }.max || 24

  # ── Formats, shared by the components ──

  def count_label(count, noun) = "#{number(count)} #{noun.pluralize(count)}"

  def number(count) = number_to_delimited(count.to_i)

  def compact(count) = number_to_human(count, precision: 3, units: {unit: "", thousand: "k", million: "M", billion: "B"}, format: "%n%u")

  def size(bytes) = bytes.to_i.zero? ? "0 B" : number_to_human_size(bytes, precision: 3)

  def percent(share) = MetricFormat.percent(share * 100.0)

  private

  def allowed_range(candidate) = range_allowed?(candidate) ? candidate : RANGES[FREE_RANGE]

  def local_now = @local_now ||= WebTime.in_zone(now)

  # Every value is bound by the query, so the checks here are for meaning: a
  # response that does not exist, or an address asked for by who may not.
  def requested_filters
    @requested_filters ||= FILTER_LABELS.keys.filter_map { |dimension|
      value = @params[dimension]
      next unless value.is_a?(String) && value.present? && value.length <= MAX_VALUE_LENGTH
      next if dimension == :ip && !show_ips?
      next if dimension == :response && !RESPONSES.key?(value)

      [dimension, value]
    }.to_h
  end

  def warehouse
    @warehouse ||= TrafficWarehouse.new(
      server_ids: servers.map(&:id), from: from, to: now, filters: filters, hourly: hourly?
    )
  end

  # The same length of time, right before this one. Seven days ago is only in
  # the totals, so a filter the totals do not know leaves nothing to compare.
  # nil too when the history does not reach that far back.
  def previous
    return @previous if defined?(@previous)

    span = range.bars * range.bucket
    hourly = hourly? || range.key != "24h"
    comparable = !hourly || (filters.keys - TrafficWarehouse::HOURLY_DIMENSIONS).empty?
    before = warehouse.with(from: from - span, to: now - span, hourly: hourly) if comparable

    @previous = before if before&.reaches?(from - span)
  end

  def series = @series ||= warehouse.without(:response).series(bucket: range.bucket)

  def shown_series
    filters[:response] ? series.select { |_, family, _, _| family == filters[:response] } : series
  end

  # {bar => {family => requests}}
  def grid = @grid ||= grid_of(series)

  def shown_grid = @shown_grid ||= grid_of(shown_series)

  def grid_of(rows)
    rows.each_with_object({}) do |(index, family, count, _), result|
      slot = (result[index] ||= Hash.new(0))
      slot[family] += count
    end
  end

  def previous_series = @previous_series ||= previous&.without(:response)&.series(bucket: 1.year.to_i)

  # ── KPI cards ──

  def requests_kpi
    before = previous_series&.sum { |_, family, count, _| shown_family?(family) ? count : 0 }

    {
      label: "Requests", value: compact(total), title: number(total), delta: change(total, before),
      color: "var(--voodu-orange)", points: points(bars.map { |bar| bar[:total] }) { |count| count_label(count, "request") }
    }
  end

  # No comparison past 24 hours: over days this is a sum of daily uniques, and
  # today is not over yet.
  def visitors_kpi
    count = warehouse.visitors

    {
      label: "Visitors", value: compact(count), title: number(count),
      delta: ((range.key == "24h") ? change(count, previous&.visitors) : {text: "Sum of each day's unique visitors"}),
      color: "var(--voodu-slate)", points: visitor_points
    }
  end

  # The totals keep uniques per day, so bars shorter than a day have no line.
  def visitor_points
    return [] if hourly? && range.bucket < TrafficRollup::DAY

    per_bar = warehouse.visitors_series(bucket: range.bucket)

    points(starts.each_index.map { |index| per_bar[index].to_i }) { |value| count_label(value, "visitor") }
  end

  def bytes_kpi
    sent = shown_series.sum { |_, _, _, bytes| bytes }
    before = previous_series&.sum { |_, family, _, bytes| shown_family?(family) ? bytes : 0 }
    per_bar = shown_series.each_with_object(Hash.new(0)) { |(index, _, _, bytes), sums| sums[index] += bytes }

    {
      label: "Data out", value: size(sent), title: size(sent), delta: change(sent, before),
      color: "var(--voodu-pink)", points: points(starts.each_index.map { |index| per_bar[index] }) { |bytes| size(bytes) }
    }
  end

  # A share of ALL responses, also when the page is filtered by one of them:
  # "100% of the 4xx were 4xx" is not something anybody needs to read.
  def rate_kpi(family)
    share = share_of(family, series)
    before = previous_series && share_of(family, previous_series)
    values = starts.each_index.map { |index|
      slot = grid.fetch(index, {})
      ratio(slot[family].to_i, slot.values.sum)
    }

    # The rate of no requests is not zero: there is nothing to have a rate.
    known = grid.values.any? { |slot| slot.values.sum.positive? }

    {
      label: "#{family} rate", value: known ? percent(share) : "–", title: known ? percent(share) : "No requests",
      delta: (rate_change(share, before) if known),
      color: color_of(family), points: points(values) { |value| percent(value) }
    }
  end

  def share_of(family, rows)
    ratio(rows.sum { |_, name, count, _| (name == family) ? count : 0 }, rows.sum { |_, _, count, _| count })
  end

  def shown_family?(family) = filters[:response].nil? || filters[:response] == family

  def points(values)
    starts.zip(values).map { |start, value| {ts: start.to_time.utc.iso8601, value: value.to_f, formatted: yield(value)} }
  end

  def change(current, before)
    return nil if before.nil? || before.zero?

    delta = (current - before) * 100.0 / before
    return {text: "Same as before"} if delta.abs < 0.05

    {text: "#{delta.positive? ? "↑" : "↓"} #{MetricFormat.percent(delta.abs)}", hint: "Compared with the period before"}
  end

  # A rate moves in points: from 1% to 2% is one point up, not "100% worse".
  def rate_change(current, before)
    return nil if before.nil?

    points = (current - before) * 100
    return {text: "Same as before"} if points.abs < 0.05

    {
      text: "#{points.positive? ? "↑" : "↓"} #{format("%.1f", points.abs)} points", bad: points.positive?,
      hint: "Compared with the period before"
    }
  end

  # ── Lists ──

  def rows_for(dimension, limit: 8)
    source = warehouse.without(dimension)
    entries = source.top(dimension, limit: limit)
    all = source_total(dimension) unless dimension == :ip
    max = entries.first&.last

    entries.map { |value, count| row(dimension, value, count, all, max) }
  end

  # Addresses get no share: they cover the last day, and the total may cover a
  # week.
  #
  # The total the shares of a list are out of. Without a filter of its own it is
  # the number on the page already.
  def source_total(dimension)
    filters.key?(dimension) ? warehouse.without(dimension).requests_total : total
  end

  def row(dimension, value, count, all, max)
    chosen = filters[dimension]

    Row.new(
      value: value, label: label_for(dimension, value), count: count, share: (ratio(count, all) if all),
      width: ratio(count, max), selected: chosen == value, dimmed: chosen.present? && chosen != value
    )
  end

  def visitors_by_country = @visitors_by_country ||= warehouse.without(:country).visitors_by(:country)

  def level_of(width) = LEVELS.find { |floor, _| width > floor }&.last || 1

  def server_names = @server_names ||= servers.to_h { |server| [server.id, server.name] }

  def bar_title(start, parts)
    at = WebTime.strftime(start, (range.key == "30d") ? "%b %-d" : "%b %-d, %H:%M")
    bad = parts.select { |part| part[:family].in?(%w[4xx 5xx]) }.map { |part| "#{number(part[:count])} #{part[:family]}" }

    [at, count_label(parts.sum { |part| part[:count] }, "request"), *bad].join(" · ")
  end

  def response_name(family)
    name = RESPONSES.fetch(family).first

    (family == TrafficRecord::OTHER_RESPONSE) ? name : "#{family} #{name}"
  end

  def color_of(family) = RESPONSES.fetch(family).last

  # 0 for an empty total, so no screen ever prints NaN.
  def ratio(part, whole) = whole.to_f.zero? ? 0.0 : part.to_f / whole
end
